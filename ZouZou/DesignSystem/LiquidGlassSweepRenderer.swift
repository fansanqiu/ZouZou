import Metal
import os
import QuartzCore
import SwiftUI
import UIKit

/// Metal renderer for the colorful gather + center wave: pull/inhale/gather dots during the
/// 1.5s gather, then progressive blur and colorful twinkling particles.
///
/// 渲染循环运行在独立的 `.userInteractive` 后台 `CADisplayLink` 线程上（直接驱动 `CAMetalLayer`），
/// 彻底与主线程 UIKit/SwiftUI 面板退场、导航挂载和窗口截屏解耦，保证 2→3 切换期间吸入动效与粒子零掉帧。
@MainActor
final class LiquidGlassSweepMetalRenderer: NSObject {
    private struct SweepCopyUniforms {
        var lod: Float
    }

    private struct SweepBlurUniforms {
        var stepUV: SIMD2<Float>
        var sigma: Float
        var pad: Float = 0
    }

    private struct SweepWaveUniforms {
        var size: SIMD2<Float>
        var px: SIMD2<Float>
        var f0: SIMD4<Float>
        var f1: SIMD4<Float>
        var f2: SIMD4<Float>
        var f3: SIMD4<Float>
        var f4: SIMD4<Float>

        var contentFlag: Int32
        var revealedFlag: Int32
        var lensFlag: Int32
        var sameFlag: Int32
        var roundFlag: Int32
        var palCount: Int32
        var floorOwn: Float
        var releaseDist: Float

        var amplitude: Float
        var lensWidth: Float
        var blur: Float
        var blurAhead: Float
        var blurBehind: Float
        var nearBlur: Float
        var lead: Float

        var tail: Float
        var strength: Float
        var rimWidth: Float
        var rimSoftness: Float
        var corner: Float
        var uneven: Float
        var pulse: Float
        var hairW: Float

        var hairO: Float
        var hairWhite: Float
        var light: Float
        var letGoGather: Float
        var letGoHaze: Float
        var letGoOrigin: SIMD2<Float>
        var letGoSpan: Float
        var letGoReach: Float

        var aheadLab: SIMD4<Float>
        var behindLab: SIMD4<Float>
        var palLab: (
            SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
            SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
            SIMD4<Float>, SIMD4<Float>, SIMD4<Float>
        )
        var lumps: (
            SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
            SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
            SIMD4<Float>
        )
        var pullProfile: SIMD4<Float>
        var buttonRect: SIMD4<Float>
    }

    private struct SweepDotUniforms {
        var size: SIMD2<Float>
        var pointSizePx: Float
        var scalePxPerUnit: Float
        var ink: Float
    }

    private struct ScreenTextures: @unchecked Sendable {
        let sharp: MTLTexture
        let near: MTLTexture
        let far: MTLTexture
        let widthPx: Int
        let heightPx: Int
    }

    private struct OffMainBuildContext: @unchecked Sendable {
        let cgImage: CGImage
        let viewportSizePt: CGSize
        let nearSigmaPt: Double
        let farSigmaPt: Double
        let device: MTLDevice
        let commandQueue: MTLCommandQueue
        let copyPipeline: MTLRenderPipelineState
        let blurPipeline: MTLRenderPipelineState
    }

    private struct OffMainBuildResult: @unchecked Sendable {
        let textures: ScreenTextures
        let commandBuffer: MTLCommandBuffer
    }

    private struct RenderState: Sendable {
        var transition: StartTransition?
        var frozenAt: Date?
        var contentScreen: ScreenTextures?
        var revealedScreen: ScreenTextures?
        var viewportSizePt: CGSize = .zero
        var buttonRectPt: CGRect = .zero
        var holdSourceClearOfWave: Bool = true
        var isLight: Bool = false
        var nearBlurPt: Double = LiquidGlassWaveModel.nearBlurPt
        var waveStyle: LiquidGlassWaveModel.Style = LiquidGlassWaveModel.Style()
        var waveScaleK: Double = 1.0
        var particles: [LiquidGlassWaveModel.Particle] = []
    }

    /// 线程安全的后台渲染核心：仅读取锁内不可变快照与 Metal 资源，不触碰 UIKit / SwiftUI 主线程。
    private final class RenderCore: @unchecked Sendable {
        let commandQueue: MTLCommandQueue
        let wavePipeline: MTLRenderPipelineState
        let dotPipeline: MTLRenderPipelineState
        let stateLock = OSAllocatedUnfairLock(initialState: RenderState())

        // 仅在独立渲染线程内读写，避免每帧堆分配。
        private var dotFloats: [Float] = []

        init(
            commandQueue: MTLCommandQueue,
            wavePipeline: MTLRenderPipelineState,
            dotPipeline: MTLRenderPipelineState
        ) {
            self.commandQueue = commandQueue
            self.wavePipeline = wavePipeline
            self.dotPipeline = dotPipeline
        }

        func drawFrame(in metalLayer: CAMetalLayer) {
            let state = stateLock.withLock { $0 }
            guard let transition = state.transition,
                  let content = state.contentScreen else {
                return
            }

            let drawableSize = metalLayer.drawableSize
            guard drawableSize.width >= 1, drawableSize.height >= 1 else { return }

            let now = state.frozenAt ?? .now
            let frame = transition.frame(at: now)

            guard let drawable = metalLayer.nextDrawable(),
                  let cmd = commandQueue.makeCommandBuffer() else {
                return
            }

            let passDesc = MTLRenderPassDescriptor()
            passDesc.colorAttachments[0].texture = drawable.texture
            passDesc.colorAttachments[0].loadAction = .clear
            passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            passDesc.colorAttachments[0].storeAction = .store

            guard let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else { return }

            let wPt = max(Double(state.viewportSizePt.width), 1.0)
            let hPt = max(Double(state.viewportSizePt.height), 1.0)

            switch frame.mode {
            case .reducedFade:
                enc.endEncoding()
                cmd.present(drawable)
                cmd.commit()
                return

            case .gather:
                let k = state.waveScaleK
                let vw = wPt / k
                let vh = hPt / k
                let style = state.waveStyle
                let srcScaled = CGRect(
                    x: Double(state.buttonRectPt.minX) / k,
                    y: Double(state.buttonRectPt.minY) / k,
                    width: Double(state.buttonRectPt.width) / k,
                    height: Double(state.buttonRectPt.height) / k
                )
                let progress = min(1.0, max(0.0, frame.gather / StartTransition.holdStrength))
                var front = LiquidGlassWaveModel.gatherFront(
                    progress: progress,
                    source: srcScaled,
                    width: vw,
                    height: vh,
                    style: style,
                    holdSourceClear: state.holdSourceClearOfWave
                )
                // 等待算路或遮罩下切页超过 1.5s 时，叠加柔和有界的持续缓进与微幅呼吸，
                // 避免 1.5s 到点后吸入形变与棱镜色散突然定死，保持持续蓄力直到算路完成起波。
                if progress >= 0.999, frame.elapsed > style.gatherDuration {
                    let over = frame.elapsed - style.gatherDuration
                    let ramp = min(1.0, over / 0.35)
                    let creep = 0.08 * (1.0 - exp(-over / 1.8))
                    let breath = 0.025 * sin(over * 3.2) * ramp
                    front.gravity *= (1.0 + creep + breath)
                }
                front.time = frame.elapsed
                let revealed = state.revealedScreen ?? content
                drawWave(
                    in: enc,
                    drawableSize: drawableSize,
                    wPt: wPt,
                    hPt: hPt,
                    front: front,
                    state: state,
                    source: srcScaled,
                    content: content,
                    revealed: revealed,
                    isSame: state.revealedScreen == nil
                )

            case .wave:
                let k = state.waveScaleK
                let vw = wPt / k
                let vh = hPt / k
                let style = state.waveStyle
                let srcScaled = CGRect(
                    x: Double(state.buttonRectPt.minX) / k,
                    y: Double(state.buttonRectPt.minY) / k,
                    width: Double(state.buttonRectPt.width) / k,
                    height: Double(state.buttonRectPt.height) / k
                )
                var front = LiquidGlassWaveModel.waveFront(
                    progress: frame.waveProgress,
                    source: srcScaled,
                    width: vw,
                    height: vh,
                    style: style,
                    holdSourceClear: state.holdSourceClearOfWave,
                    timeOffset: style.gatherDuration
                )
                // 与聚拢阶段使用同一连续时间轴，避免慢算路等待后起波时相位跳变。
                front.time = frame.elapsed
                let revealed = state.revealedScreen ?? content
                drawWave(
                    in: enc,
                    drawableSize: drawableSize,
                    wPt: wPt,
                    hPt: hPt,
                    front: front,
                    state: state,
                    source: srcScaled,
                    content: content,
                    revealed: revealed,
                    isSame: state.revealedScreen == nil
                )
            }

            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }

        private func drawWave(
            in enc: MTLRenderCommandEncoder,
            drawableSize: CGSize,
            wPt: Double,
            hPt: Double,
            front: LiquidGlassWaveModel.Front,
            state: RenderState,
            source: CGRect,
            content: ScreenTextures,
            revealed: ScreenTextures,
            isSame: Bool
        ) {
            let k = state.waveScaleK
            let style = state.waveStyle
            let vw = wPt / k
            let vh = hPt / k
            let lumps = LiquidGlassWaveModel.rimLumps(
                time: front.time,
                width: vw,
                height: vh,
                cornerRadius: style.cornerRadius,
                pulse: style.rimPulse
            )
            let acting = front.energy > 0
            let releaseDist = LiquidGlassWaveModel.coverZone + style.swell + 12.0

            let palColors = style.palette.colors.map(LiquidGlassWaveModel.oklab(srgb255:))
            func palAt(_ idx: Int) -> SIMD4<Float> {
                idx < palColors.count ? palColors[idx] : .zero
            }
            func lumpAt(_ idx: Int) -> SIMD4<Float> {
                idx < lumps.count ? lumps[idx] : .zero
            }

            // 色散走强 Ease-In 幂曲线（前长轻、后短重），超过 1.5s 持续等待时同步跟随微幅缓进呼吸。
            let rawNorm = style.pull > 1e-4 ? max(0.0, front.gravity / style.pull) : 0.0
            let baseNorm = min(1.0, rawNorm)
            let overBoost = max(0.0, rawNorm - 1.0)
            let chromaGravity = style.pull * (pow(baseNorm, 3.5) + overBoost)

            var waveU = SweepWaveUniforms(
                size: SIMD2(Float(vw), Float(vh)),
                px: SIMD2(Float(max(drawableSize.width, 1)), Float(max(drawableSize.height, 1))),
                f0: SIMD4(Float(front.ox), Float(front.oy), Float(front.spine), Float(front.radius)),
                f1: SIMD4(Float(front.squash), Float(front.time), Float(front.energy), Float(front.swell)),
                f2: SIMD4(Float(front.width), Float(front.height), Float(front.gravity), Float(front.glow)),
                f3: SIMD4(Float(front.clearRadius), Float(front.rim), Float(front.tilt), front.ring ? 1 : 0),
                f4: SIMD4(Float(front.hold), front.launched ? 1 : 0, Float(front.hairClearRadius), Float(chromaGravity)),
                contentFlag: front.hasCleared ? 0 : 1,
                revealedFlag: front.launched ? 1 : 0,
                lensFlag: (acting || front.gravity > 0) ? 1 : 0,
                sameFlag: isSame ? 1 : 0,
                roundFlag: 0,
                palCount: Int32(min(palColors.count, 9)),
                floorOwn: 0,
                releaseDist: Float(isSame ? 0 : releaseDist),
                amplitude: Float(style.amplitude),
                lensWidth: Float(style.lensWidth),
                blur: Float(acting ? max(style.blur, state.nearBlurPt) : 0),
                blurAhead: Float(style.blurAhead),
                blurBehind: Float(style.blurBehind),
                nearBlur: Float(state.nearBlurPt),
                lead: Float(style.lead),
                tail: Float(style.tail),
                strength: Float(style.strength),
                rimWidth: Float(style.rimWidth),
                rimSoftness: Float(style.rimSoftness),
                corner: Float(style.cornerRadius),
                uneven: Float(style.rimUnevenness),
                pulse: Float(style.rimPulse),
                hairW: Float(style.hairlineWidth),
                hairO: Float(style.hairlineOpacity),
                hairWhite: Float(style.hairlineWhite),
                light: state.isLight ? 1 : 0,
                letGoGather: 0,
                letGoHaze: 0,
                letGoOrigin: .zero,
                letGoSpan: 1,
                letGoReach: 1,
                aheadLab: LiquidGlassWaveModel.oklab(srgb255: style.palette.ahead),
                behindLab: LiquidGlassWaveModel.oklab(srgb255: style.palette.behind),
                palLab: (palAt(0), palAt(1), palAt(2), palAt(3), palAt(4), palAt(5), palAt(6), palAt(7), palAt(8)),
                lumps: (lumpAt(0), lumpAt(1), lumpAt(2), lumpAt(3), lumpAt(4), lumpAt(5), lumpAt(6)),
                pullProfile: SIMD4(
                    Float(style.pullNearScale),
                    Float(style.pullFarScale),
                    Float(style.pullFalloff),
                    Float(min(source.width, source.height) * 0.5)
                ),
                buttonRect: SIMD4(
                    Float(source.midX),
                    Float(source.midY),
                    Float(source.width * 0.5),
                    Float(source.height * 0.5)
                )
            )

            enc.setRenderPipelineState(wavePipeline)
            enc.setFragmentTexture(content.sharp, index: 0)
            enc.setFragmentTexture(content.near, index: 1)
            enc.setFragmentTexture(content.far, index: 2)
            enc.setFragmentTexture(revealed.sharp, index: 3)
            enc.setFragmentTexture(revealed.near, index: 4)
            enc.setFragmentTexture(revealed.far, index: 5)
            enc.setFragmentBytes(&waveU, length: MemoryLayout<SweepWaveUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            let requiredFloats = state.particles.count * 3
            if dotFloats.count < requiredFloats {
                dotFloats = Array(repeating: 0, count: requiredFloats)
            }

            var activeDots = 0
            for particle in state.particles {
                let spot = LiquidGlassWaveModel.particleAt(particle, front: front, source: source, style: style)
                guard spot.a > 0.002 else { continue }
                let packed = floor(particle.size * 10.0) + min(spot.a, 0.999)
                let base = activeDots * 3
                if base + 2 < dotFloats.count {
                    dotFloats[base] = Float(spot.x)
                    dotFloats[base + 1] = Float(spot.y)
                    dotFloats[base + 2] = Float(packed)
                    activeDots += 1
                }
            }

            if activeDots > 0 {
                let scalePxPerUnit = Double(drawableSize.width) / max(vw, 1.0)
                let pointPx = ceil((style.particleSize + 1.0) * scalePxPerUnit) + 2.0
                var dotU = SweepDotUniforms(
                    size: SIMD2(Float(vw), Float(vh)),
                    pointSizePx: Float(pointPx),
                    scalePxPerUnit: Float(scalePxPerUnit),
                    ink: state.isLight ? 0.05 : 1.0
                )
                enc.setRenderPipelineState(dotPipeline)
                dotFloats.withUnsafeBytes { rawBuffer in
                    if let baseAddress = rawBuffer.baseAddress {
                        enc.setVertexBytes(baseAddress, length: activeDots * 3 * MemoryLayout<Float>.stride, index: 0)
                    }
                }
                enc.setVertexBytes(&dotU, length: MemoryLayout<SweepDotUniforms>.stride, index: 1)
                enc.setFragmentBytes(&dotU, length: MemoryLayout<SweepDotUniforms>.stride, index: 1)
                enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: activeDots)
            }
        }
    }

    private final class DisplayLinkTarget: NSObject {
        private let onTick: () -> Void
        init(onTick: @escaping () -> Void) {
            self.onTick = onTick
        }
        @objc func tick(_ link: CADisplayLink) {
            autoreleasepool {
                onTick()
            }
        }
    }

    private final class RenderThread: Thread, @unchecked Sendable {
        private struct UncheckedRunLoop: @unchecked Sendable {
            let raw: CFRunLoop
        }

        private struct Lifecycle: Sendable {
            var stopped = false
            var runLoop: UncheckedRunLoop?
        }

        private weak var metalLayer: CAMetalLayer?
        private let core: RenderCore
        private let lifecycleLock = OSAllocatedUnfairLock(initialState: Lifecycle())

        init(metalLayer: CAMetalLayer, core: RenderCore) {
            self.metalLayer = metalLayer
            self.core = core
            super.init()
            self.name = "com.zouzou.sweep-metal-render"
            self.qualityOfService = .userInteractive
        }

        override func main() {
            let wrappedLoop = CFRunLoopGetCurrent().map(UncheckedRunLoop.init(raw:))
            let alreadyStopped: Bool = lifecycleLock.withLock { state in
                if state.stopped { return true }
                state.runLoop = wrappedLoop
                return false
            }
            guard !alreadyStopped else { return }

            let target = DisplayLinkTarget { [weak self] in
                guard let self, let layer = self.metalLayer else { return }
                self.core.drawFrame(in: layer)
            }
            let displayLink = CADisplayLink(target: target, selector: #selector(DisplayLinkTarget.tick(_:)))
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            displayLink.add(to: .current, forMode: .common)

            // 首帧立即绘制，避免等待第一个 vsync 周期。
            autoreleasepool {
                if let layer = metalLayer {
                    core.drawFrame(in: layer)
                }
            }

            while !lifecycleLock.withLock({ $0.stopped }) {
                autoreleasepool {
                    _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
                }
            }

            displayLink.invalidate()
            lifecycleLock.withLock { $0.runLoop = nil }
        }

        func stop() {
            let wrapped: UncheckedRunLoop? = lifecycleLock.withLock { state in
                state.stopped = true
                return state.runLoop
            }
            if let rl = wrapped?.raw {
                CFRunLoopStop(rl)
                CFRunLoopWakeUp(rl)
            }
        }
    }

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let copyPipeline: MTLRenderPipelineState
    private let blurPipeline: MTLRenderPipelineState
    private let core: RenderCore

    private var viewportSizePt: CGSize = .zero
    private var nearBlurPt: Double = LiquidGlassWaveModel.nearBlurPt
    private var waveStyle = LiquidGlassWaveModel.Style()
    private var waveScaleK: Double = 1.0
    private var hasRevealed = false

    private weak var attachedLayer: CAMetalLayer?
    private var renderThread: RenderThread?

    init?(metalDevice: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device = metalDevice,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let quadVert = library.makeFunction(name: "sweepQuadVertex"),
              let copyFrag = library.makeFunction(name: "sweepCopyFragment"),
              let blurFrag = library.makeFunction(name: "sweepBlurFragment"),
              let waveFrag = library.makeFunction(name: "sweepWaveMainFragment"),
              let dotVert = library.makeFunction(name: "sweepDotVertex"),
              let dotFrag = library.makeFunction(name: "sweepDotFragment") else {
            return nil
        }
        self.device = device
        self.commandQueue = queue

        func makeQuadPipeline(fragment: MTLFunction, pixelFormat: MTLPixelFormat) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = quadVert
            desc.fragmentFunction = fragment
            desc.colorAttachments[0].pixelFormat = pixelFormat
            return try device.makeRenderPipelineState(descriptor: desc)
        }

        let dotDesc = MTLRenderPipelineDescriptor()
        dotDesc.vertexFunction = dotVert
        dotDesc.fragmentFunction = dotFrag
        dotDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        dotDesc.colorAttachments[0].isBlendingEnabled = true
        dotDesc.colorAttachments[0].rgbBlendOperation = .add
        dotDesc.colorAttachments[0].alphaBlendOperation = .add
        dotDesc.colorAttachments[0].sourceRGBBlendFactor = .one
        dotDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        dotDesc.colorAttachments[0].sourceAlphaBlendFactor = .one
        dotDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

        do {
            self.copyPipeline = try makeQuadPipeline(fragment: copyFrag, pixelFormat: .rgba8Unorm)
            self.blurPipeline = try makeQuadPipeline(fragment: blurFrag, pixelFormat: .rgba8Unorm)
            let wavePipeline = try makeQuadPipeline(fragment: waveFrag, pixelFormat: .bgra8Unorm)
            let dotPipeline = try device.makeRenderPipelineState(descriptor: dotDesc)
            self.core = RenderCore(
                commandQueue: queue,
                wavePipeline: wavePipeline,
                dotPipeline: dotPipeline
            )
        } catch {
            return nil
        }

        super.init()
    }

    func configure(
        viewportSize: CGSize,
        scale: CGFloat,
        buttonRect: CGRect,
        screenCornerRadius: Double,
        oldImage: UIImage,
        erasesSourceFromSnapshot: Bool = true,
        holdSourceClearOfWave: Bool = true,
        isLight: Bool = false
    ) {
        self.viewportSizePt = viewportSize

        let configured = LiquidGlassWaveModel.Style.colorfulCenter(
            viewportSize: viewportSize,
            screenCornerRadiusPt: screenCornerRadius,
            isLight: isLight
        )
        self.waveStyle = configured.style
        self.waveScaleK = configured.scaleK
        self.nearBlurPt = min(LiquidGlassWaveModel.nearBlurPt, configured.style.blur * 0.5)
        let particles = LiquidGlassWaveModel.makeParticles(style: configured.style)

        let contentScreen = buildScreenTextures(
            from: oldImage,
            erasingButtonRect: erasesSourceFromSnapshot ? buttonRect : nil,
            viewportSizePt: viewportSize,
            farBlurPt: configured.style.blur * configured.scaleK
        )

        let nearBlur = self.nearBlurPt
        core.stateLock.withLock { state in
            state.viewportSizePt = viewportSize
            state.buttonRectPt = buttonRect
            state.holdSourceClearOfWave = holdSourceClearOfWave
            state.isLight = isLight
            state.nearBlurPt = nearBlur
            state.waveStyle = configured.style
            state.waveScaleK = configured.scaleK
            state.particles = particles
            state.contentScreen = contentScreen
        }
    }

    func syncTransition(_ transition: StartTransition, frozenAt: Date?) {
        core.stateLock.withLock { state in
            state.transition = transition
            state.frozenAt = frozenAt
        }
    }

    var hasRevealedScreen: Bool { hasRevealed }

    func setRevealedImage(_ image: UIImage) {
        let built = buildScreenTextures(
            from: image,
            erasingButtonRect: nil,
            viewportSizePt: viewportSizePt,
            farBlurPt: waveStyle.blur * waveScaleK
        )
        hasRevealed = built != nil
        core.stateLock.withLock { state in
            state.revealedScreen = built
        }
    }

    /// 在后台线程完成新画面像素解码、纹理上传与双档模糊生成，并等待 GPU 模糊提交完成后再发布，
    /// 避免在吸入结束起波瞬间阻塞主线程或让波浪首帧在 GPU 队列里卡顿。
    func setRevealedImageAsync(_ image: UIImage) async {
        guard let cgImage = image.cgImage else { return }
        let nearSigmaPt = nearBlurPt * waveScaleK
        let farSigmaPt = max(waveStyle.blur * waveScaleK, nearSigmaPt)
        let context = OffMainBuildContext(
            cgImage: cgImage,
            viewportSizePt: viewportSizePt,
            nearSigmaPt: nearSigmaPt,
            farSigmaPt: farSigmaPt,
            device: device,
            commandQueue: commandQueue,
            copyPipeline: copyPipeline,
            blurPipeline: blurPipeline
        )

        let result = await Task.detached(priority: .userInitiated) {
            Self.buildScreenTexturesOffMain(context: context, erasingButtonRect: nil)
        }.value

        guard !Task.isCancelled, let result else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            result.commandBuffer.addCompletedHandler { _ in
                continuation.resume()
            }
            result.commandBuffer.commit()
        }
        guard !Task.isCancelled else { return }
        hasRevealed = true
        core.stateLock.withLock { state in
            state.revealedScreen = result.textures
        }
    }

    func attach(metalLayer: CAMetalLayer) {
        if attachedLayer === metalLayer, renderThread != nil {
            return
        }
        stopRendering()
        attachedLayer = metalLayer
        let thread = RenderThread(metalLayer: metalLayer, core: core)
        renderThread = thread
        thread.start()
    }

    func detach(metalLayer: CAMetalLayer) {
        guard attachedLayer === metalLayer else { return }
        stopRendering()
    }

    func stopRendering() {
        renderThread?.stop()
        renderThread = nil
        attachedLayer = nil
    }

    // MARK: - Texture Upload & Separable Downsampled Gaussian Blur (WaveRenderer.blurred)

    private func buildScreenTextures(
        from image: UIImage,
        erasingButtonRect buttonRect: CGRect?,
        viewportSizePt: CGSize,
        farBlurPt: Double
    ) -> ScreenTextures? {
        guard let cgImage = image.cgImage else { return nil }
        let nearSigmaPt = nearBlurPt * waveScaleK
        let farSigmaPt = max(farBlurPt, nearSigmaPt)
        let context = OffMainBuildContext(
            cgImage: cgImage,
            viewportSizePt: viewportSizePt,
            nearSigmaPt: nearSigmaPt,
            farSigmaPt: farSigmaPt,
            device: device,
            commandQueue: commandQueue,
            copyPipeline: copyPipeline,
            blurPipeline: blurPipeline
        )
        guard let built = Self.buildScreenTexturesOffMain(context: context, erasingButtonRect: buttonRect) else { return nil }
        built.commandBuffer.commit()
        return built.textures
    }

    nonisolated private static func buildScreenTexturesOffMain(
        context: OffMainBuildContext,
        erasingButtonRect buttonRect: CGRect?
    ) -> OffMainBuildResult? {
        let cgImage = context.cgImage
        let viewportSizePt = context.viewportSizePt
        let device = context.device
        let commandQueue = context.commandQueue
        let widthPx = cgImage.width
        let heightPx = cgImage.height
        guard widthPx > 2, heightPx > 2 else { return nil }

        let bytesPerRow = widthPx * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * heightPx)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: widthPx,
                  height: heightPx,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: widthPx, height: heightPx))

        if let buttonRect, viewportSizePt.width > 1, viewportSizePt.height > 1 {
            let sx = Double(widthPx) / Double(viewportSizePt.width)
            let sy = Double(heightPx) / Double(viewportSizePt.height)
            let cxPt = Double(buttonRect.midX)
            let cyPt = Double(buttonRect.midY) + 2.0
            let halfWPt = Double(buttonRect.width) * 0.5 + 8.5
            let halfHPt = Double(buttonRect.height) * 0.5 + 9.5
            let radiusPt = min(halfWPt, halfHPt)

            let sampleY = max(0, min(heightPx - 1, Int(((Double(buttonRect.minY) - 10.0) * sy).rounded())))
            let sX0 = max(0, Int(((cxPt - 40.0) * sx).rounded(.down)))
            let sX1 = min(widthPx - 1, Int(((cxPt + 40.0) * sx).rounded(.up)))
            var sumR = 0, sumG = 0, sumB = 0, count = 0
            if sX1 >= sX0 {
                let sRow = sampleY * bytesPerRow
                for sxIdx in sX0...sX1 {
                    let p = sRow + sxIdx * 4
                    sumR += Int(pixels[p])
                    sumG += Int(pixels[p + 1])
                    sumB += Int(pixels[p + 2])
                    count += 1
                }
            }
            let fillR = count > 0 ? Double(sumR) / Double(count) : 255.0
            let fillG = count > 0 ? Double(sumG) / Double(count) : 255.0
            let fillB = count > 0 ? Double(sumB) / Double(count) : 255.0

            let x0 = max(0, Int(((cxPt - halfWPt - 1.0) * sx).rounded(.down)))
            let x1 = min(widthPx - 1, Int(((cxPt + halfWPt + 1.0) * sx).rounded(.up)))
            let y0 = max(0, Int(((cyPt - halfHPt - 1.0) * sy).rounded(.down)))
            let y1 = min(heightPx - 1, Int(((cyPt + halfHPt + 1.0) * sy).rounded(.up)))
            if x1 >= x0, y1 >= y0 {
                let innerW = halfWPt - radiusPt
                let innerH = halfHPt - radiusPt
                for y in y0...y1 {
                    let pyPt = (Double(y) + 0.5) / sy
                    let qy = abs(pyPt - cyPt) - innerH
                    let dstRowOffset = y * bytesPerRow
                    for x in x0...x1 {
                        let pxPt = (Double(x) + 0.5) / sx
                        let qx = abs(pxPt - cxPt) - innerW
                        let sdfPt = hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - radiusPt
                        guard sdfPt < 0.0 else { continue }
                        let t = min(1.0, max(0.0, -sdfPt / 3.5))
                        let alpha = t * t * (3.0 - 2.0 * t)
                        let dIdx = dstRowOffset + x * 4
                        if alpha >= 0.999 {
                            pixels[dIdx] = UInt8(fillR.rounded())
                            pixels[dIdx + 1] = UInt8(fillG.rounded())
                            pixels[dIdx + 2] = UInt8(fillB.rounded())
                            pixels[dIdx + 3] = 255
                        } else {
                            let inv = 1.0 - alpha
                            pixels[dIdx] = UInt8(min(255.0, max(0.0, (Double(pixels[dIdx]) * inv + fillR * alpha).rounded())))
                            pixels[dIdx + 1] = UInt8(min(255.0, max(0.0, (Double(pixels[dIdx + 1]) * inv + fillG * alpha).rounded())))
                            pixels[dIdx + 2] = UInt8(min(255.0, max(0.0, (Double(pixels[dIdx + 2]) * inv + fillB * alpha).rounded())))
                            pixels[dIdx + 3] = 255
                        }
                    }
                }
            }
        }

        let mipLevels = Int(floor(log2(Double(max(widthPx, heightPx))))) + 1
        let sharpDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: widthPx,
            height: heightPx,
            mipmapped: true
        )
        sharpDesc.mipmapLevelCount = max(1, mipLevels)
        sharpDesc.usage = [.shaderRead]
        guard let sharp = device.makeTexture(descriptor: sharpDesc) else { return nil }
        sharp.replace(
            region: MTLRegionMake2D(0, 0, widthPx, heightPx),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: bytesPerRow
        )

        guard let cmd = commandQueue.makeCommandBuffer() else { return nil }
        if sharp.mipmapLevelCount > 1, let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: sharp)
            blit.endEncoding()
        }

        let pxPerPt = Double(widthPx) / max(Double(viewportSizePt.width), 1.0)

        guard let nearTex = encodeDownsampledGaussianBlur(
            cmd: cmd,
            sharp: sharp,
            widthPx: widthPx,
            heightPx: heightPx,
            sigmaPx: context.nearSigmaPt * pxPerPt,
            device: device,
            copyPipeline: context.copyPipeline,
            blurPipeline: context.blurPipeline
        ), let farTex = encodeDownsampledGaussianBlur(
            cmd: cmd,
            sharp: sharp,
            widthPx: widthPx,
            heightPx: heightPx,
            sigmaPx: context.farSigmaPt * pxPerPt,
            device: device,
            copyPipeline: context.copyPipeline,
            blurPipeline: context.blurPipeline
        ) else {
            return nil
        }

        let textures = ScreenTextures(sharp: sharp, near: nearTex, far: farTex, widthPx: widthPx, heightPx: heightPx)
        return OffMainBuildResult(textures: textures, commandBuffer: cmd)
    }

    nonisolated private static func encodeDownsampledGaussianBlur(
        cmd: MTLCommandBuffer,
        sharp: MTLTexture,
        widthPx: Int,
        heightPx: Int,
        sigmaPx: Double,
        device: MTLDevice,
        copyPipeline: MTLRenderPipelineState,
        blurPipeline: MTLRenderPipelineState
    ) -> MTLTexture? {
        let factor = max(1, Int((sigmaPx / 5.0).rounded()))
        let dw = max(1, Int((Double(widthPx) / Double(factor)).rounded()))
        let dh = max(1, Int((Double(heightPx) / Double(factor)).rounded()))

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: dw, height: dh, mipmapped: false)
        desc.usage = [.shaderRead, .renderTarget]
        guard let small = device.makeTexture(descriptor: desc),
              let scratch = device.makeTexture(descriptor: desc) else {
            return nil
        }

        func makePass(target: MTLTexture) -> MTLRenderPassDescriptor {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = target
            p.colorAttachments[0].loadAction = .dontCare
            p.colorAttachments[0].storeAction = .store
            return p
        }

        // 1. Mipmapped downsample copy
        if let enc = cmd.makeRenderCommandEncoder(descriptor: makePass(target: small)) {
            var u = SweepCopyUniforms(lod: Float(log2(Double(factor))))
            enc.setRenderPipelineState(copyPipeline)
            enc.setFragmentTexture(sharp, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<SweepCopyUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        let sigma = Float(max(sigmaPx / Double(factor), 0.01))

        // 2. Horizontal Gaussian pass
        if let enc = cmd.makeRenderCommandEncoder(descriptor: makePass(target: scratch)) {
            var u = SweepBlurUniforms(stepUV: SIMD2(1.0 / Float(dw), 0), sigma: sigma)
            enc.setRenderPipelineState(blurPipeline)
            enc.setFragmentTexture(small, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<SweepBlurUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        // 3. Vertical Gaussian pass
        if let enc = cmd.makeRenderCommandEncoder(descriptor: makePass(target: small)) {
            var u = SweepBlurUniforms(stepUV: SIMD2(0, 1.0 / Float(dh)), sigma: sigma)
            enc.setRenderPipelineState(blurPipeline)
            enc.setFragmentTexture(scratch, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<SweepBlurUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        return small
    }
}

/// 承载 `CAMetalLayer` 的轻量视图，供后台 120Hz `CADisplayLink` 渲染线程直接输出。
final class LiquidGlassSweepMetalHostView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncDrawableSize()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncDrawableSize()
    }

    func syncDrawableSize() {
        let rawScale = window?.screen.scale ?? traitCollection.displayScale
        let scale = rawScale > 0 ? rawScale : 3.0
        if metalLayer.contentsScale != scale {
            metalLayer.contentsScale = scale
        }
        let target = CGSize(
            width: max(1, (bounds.width * scale).rounded()),
            height: max(1, (bounds.height * scale).rounded())
        )
        if bounds.width > 0, bounds.height > 0, metalLayer.drawableSize != target {
            metalLayer.drawableSize = target
        }
    }
}

/// SwiftUI wrapper around `LiquidGlassSweepMetalHostView` driving `LiquidGlassSweepMetalRenderer`
/// on a dedicated background 120Hz render thread.
struct LiquidGlassSweepMetalView: UIViewRepresentable {
    let renderer: LiquidGlassSweepMetalRenderer

    final class Coordinator {
        weak var renderer: LiquidGlassSweepMetalRenderer?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> LiquidGlassSweepMetalHostView {
        let view = LiquidGlassSweepMetalHostView(frame: .zero)
        let layer = view.metalLayer
        layer.device = renderer.device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.presentsWithTransaction = false
        layer.maximumDrawableCount = 3
        context.coordinator.renderer = renderer
        renderer.attach(metalLayer: layer)
        return view
    }

    func updateUIView(_ uiView: LiquidGlassSweepMetalHostView, context: Context) {
        context.coordinator.renderer = renderer
        uiView.syncDrawableSize()
        renderer.attach(metalLayer: uiView.metalLayer)
    }

    static func dismantleUIView(_ uiView: LiquidGlassSweepMetalHostView, coordinator: Coordinator) {
        coordinator.renderer?.detach(metalLayer: uiView.metalLayer)
        coordinator.renderer = nil
    }
}
