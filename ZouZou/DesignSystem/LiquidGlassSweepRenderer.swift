import Metal
import MetalKit
import SwiftUI
import UIKit

/// Metal renderer for the colorful gather + center wave: pull/inhale/gather dots during the
/// 1.5s gather, then progressive blur and colorful twinkling particles.
@MainActor
final class LiquidGlassSweepMetalRenderer: NSObject, MTKViewDelegate {
    private struct SweepCopyUniforms {
        var lod: Float
    }

    private struct SweepBlurUniforms {
        var stepUV: SIMD2<Float>
        var sigma: Float
        var pad: Float = 0
    }

    private struct SweepGatherUniforms {
        var resPt: SIMD2<Float>
        var originPt: SIMD2<Float>
        var dpr: Float
        var span: Float
        var reach: Float
        var scale: Float
        var gather: Float
        var haze: Float
        var pull: Float
        var falloff: Float
        var hazePx: Float
        var pad0: Float = 0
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

    private struct ScreenTextures {
        let sharp: MTLTexture
        let near: MTLTexture
        let far: MTLTexture
        let widthPx: Int
        let heightPx: Int
    }

    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let copyPipeline: MTLRenderPipelineState
    private let blurPipeline: MTLRenderPipelineState
    private let gatherPipeline: MTLRenderPipelineState
    private let wavePipeline: MTLRenderPipelineState
    private let dotPipeline: MTLRenderPipelineState
    private let blankTexture: MTLTexture

    private var contentScreen: ScreenTextures?
    private var revealedScreen: ScreenTextures?

    private var viewportSizePt: CGSize = .zero
    private var displayScale: CGFloat = 3.0
    private var buttonRectPt: CGRect = .zero
    private var screenCornerRadiusPt: Double = 0
    private var holdSourceClearOfWave: Bool = true
    private var isLight = false
    private var nearBlurPt: Double = LiquidGlassWaveModel.nearBlurPt
    private var waveStyle = LiquidGlassWaveModel.Style()
    private var waveScaleK: Double = 1.0
    private var particles: [LiquidGlassWaveModel.Particle] = []
    private var dotFloats: [Float] = []

    /// Driven by `StartTransitionView` on every frame.
    var frameProvider: (() -> StartTransition.FrameState)?

    init?(metalDevice: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device = metalDevice,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let quadVert = library.makeFunction(name: "sweepQuadVertex"),
              let copyFrag = library.makeFunction(name: "sweepCopyFragment"),
              let blurFrag = library.makeFunction(name: "sweepBlurFragment"),
              let gatherFrag = library.makeFunction(name: "sweepGatherFragment"),
              let waveFrag = library.makeFunction(name: "sweepWaveMainFragment"),
              let dotVert = library.makeFunction(name: "sweepDotVertex"),
              let dotFrag = library.makeFunction(name: "sweepDotFragment") else {
            return nil
        }
        self.device = device
        self.commandQueue = queue

        func makeQuadPipeline(fragment: MTLFunction, pixelFormat: MTLPixelFormat, premultipliedBlend: Bool) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = quadVert
            desc.fragmentFunction = fragment
            desc.colorAttachments[0].pixelFormat = pixelFormat
            if premultipliedBlend {
                desc.colorAttachments[0].isBlendingEnabled = true
                desc.colorAttachments[0].rgbBlendOperation = .add
                desc.colorAttachments[0].alphaBlendOperation = .add
                desc.colorAttachments[0].sourceRGBBlendFactor = .one
                desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                desc.colorAttachments[0].sourceAlphaBlendFactor = .one
                desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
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

        let blankDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        blankDesc.usage = [.shaderRead]

        do {
            self.copyPipeline = try makeQuadPipeline(fragment: copyFrag, pixelFormat: .rgba8Unorm, premultipliedBlend: false)
            self.blurPipeline = try makeQuadPipeline(fragment: blurFrag, pixelFormat: .rgba8Unorm, premultipliedBlend: false)
            self.gatherPipeline = try makeQuadPipeline(fragment: gatherFrag, pixelFormat: .bgra8Unorm, premultipliedBlend: false)
            self.wavePipeline = try makeQuadPipeline(fragment: waveFrag, pixelFormat: .bgra8Unorm, premultipliedBlend: false)
            self.dotPipeline = try device.makeRenderPipelineState(descriptor: dotDesc)
            guard let blank = device.makeTexture(descriptor: blankDesc) else { return nil }
            var zero: UInt32 = 0
            blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 4)
            self.blankTexture = blank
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
        self.displayScale = max(scale, 1.0)
        self.buttonRectPt = buttonRect
        self.screenCornerRadiusPt = screenCornerRadius
        self.holdSourceClearOfWave = holdSourceClearOfWave
        self.isLight = isLight

        var configured = LiquidGlassWaveModel.Style.colorfulCenter(
            viewportSize: viewportSize,
            screenCornerRadiusPt: screenCornerRadius,
            isLight: isLight
        )
        #if DEBUG
        SweepGatherDebugTuner.shared.apply(to: &configured.style)
        #endif
        self.waveStyle = configured.style
        self.waveScaleK = configured.scaleK
        self.nearBlurPt = min(LiquidGlassWaveModel.nearBlurPt, configured.style.blur * 0.5)
        self.particles = LiquidGlassWaveModel.makeParticles(style: configured.style)
        self.dotFloats = Array(repeating: 0, count: configured.style.particleCount * 3)

        self.contentScreen = buildScreenTextures(
            from: oldImage,
            erasingButtonRect: erasesSourceFromSnapshot ? buttonRect : nil,
            viewportSizePt: viewportSize,
            farBlurPt: configured.style.blur * configured.scaleK
        )
    }

    var hasRevealedScreen: Bool { revealedScreen != nil }

    func setRevealedImage(_ image: UIImage) {
        self.revealedScreen = buildScreenTextures(
            from: image,
            erasingButtonRect: nil,
            viewportSizePt: viewportSizePt,
            farBlurPt: waveStyle.blur * waveScaleK
        )
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let frame = frameProvider?(),
              let content = contentScreen,
              let drawable = view.currentDrawable,
              let passDesc = view.currentRenderPassDescriptor,
              let cmd = commandQueue.makeCommandBuffer() else {
            return
        }

        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        passDesc.colorAttachments[0].storeAction = .store

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: passDesc) else { return }

        let wPt = max(Double(viewportSizePt.width), 1.0)
        let hPt = max(Double(viewportSizePt.height), 1.0)

        switch frame.mode {
        case .reducedFade:
            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
            return

        case .gather:
            let k = waveScaleK
            let vw = wPt / k
            let vh = hPt / k
            let srcScaled = CGRect(
                x: Double(buttonRectPt.minX) / k,
                y: Double(buttonRectPt.minY) / k,
                width: Double(buttonRectPt.width) / k,
                height: Double(buttonRectPt.height) / k
            )
            let progress = min(1.0, max(0.0, frame.gather / StartTransition.holdStrength))
            var front = LiquidGlassWaveModel.gatherFront(
                progress: progress,
                source: srcScaled,
                width: vw,
                height: vh,
                style: waveStyle,
                holdSourceClear: holdSourceClearOfWave
            )
            // 等待算路时聚拢进度停在满强度，但粒子/光晕时间继续走，保证持续有粒子被吸入。
            front.time = frame.elapsed
            let revealed = revealedScreen ?? content
            drawWave(
                in: enc,
                view: view,
                wPt: wPt,
                hPt: hPt,
                front: front,
                source: srcScaled,
                content: content,
                revealed: revealed,
                isSame: revealedScreen == nil
            )

        case .wave:
            let k = waveScaleK
            let vw = wPt / k
            let vh = hPt / k
            let srcScaled = CGRect(
                x: Double(buttonRectPt.minX) / k,
                y: Double(buttonRectPt.minY) / k,
                width: Double(buttonRectPt.width) / k,
                height: Double(buttonRectPt.height) / k
            )
            var front = LiquidGlassWaveModel.waveFront(
                progress: frame.waveProgress,
                source: srcScaled,
                width: vw,
                height: vh,
                style: waveStyle,
                holdSourceClear: holdSourceClearOfWave,
                timeOffset: waveStyle.gatherDuration
            )
            // 与聚拢阶段使用同一连续时间轴，避免慢算路等待后起波时相位跳变。
            front.time = frame.elapsed
            let revealed = revealedScreen ?? content
            drawWave(
                in: enc,
                view: view,
                wPt: wPt,
                hPt: hPt,
                front: front,
                source: srcScaled,
                content: content,
                revealed: revealed,
                isSame: revealedScreen == nil
            )
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    private func drawWave(
        in enc: MTLRenderCommandEncoder,
        view: MTKView,
        wPt: Double,
        hPt: Double,
        front: LiquidGlassWaveModel.Front,
        source: CGRect,
        content: ScreenTextures,
        revealed: ScreenTextures,
        isSame: Bool
    ) {
        let k = waveScaleK
        let vw = wPt / k
        let vh = hPt / k
        let style = waveStyle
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
        let drawableSize = view.drawableSize

        var waveU = SweepWaveUniforms(
            size: SIMD2(Float(vw), Float(vh)),
            px: SIMD2(Float(max(drawableSize.width, 1)), Float(max(drawableSize.height, 1))),
            f0: SIMD4(Float(front.ox), Float(front.oy), Float(front.spine), Float(front.radius)),
            f1: SIMD4(Float(front.squash), Float(front.time), Float(front.energy), Float(front.swell)),
            f2: SIMD4(Float(front.width), Float(front.height), Float(front.gravity), Float(front.glow)),
            f3: SIMD4(Float(front.clearRadius), Float(front.rim), Float(front.tilt), front.ring ? 1 : 0),
            f4: SIMD4(Float(front.hold), front.launched ? 1 : 0, Float(front.hairClearRadius), 0),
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
            blur: Float(acting ? max(style.blur, nearBlurPt) : 0),
            blurAhead: Float(style.blurAhead),
            blurBehind: Float(style.blurBehind),
            nearBlur: Float(nearBlurPt),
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
            light: isLight ? 1 : 0,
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

        var activeDots = 0
        for particle in particles {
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
                ink: isLight ? 0.05 : 1.0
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

    // MARK: - Texture Upload & Separable Downsampled Gaussian Blur (WaveRenderer.blurred)

    private func buildScreenTextures(
        from image: UIImage,
        erasingButtonRect buttonRect: CGRect?,
        viewportSizePt: CGSize,
        farBlurPt: Double
    ) -> ScreenTextures? {
        guard let cgImage = image.cgImage else { return nil }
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

        // Erase the static pre-tap Start button (including any +6pt press swell & soft drop shadow)
        // from `oldScreen` using a feathered capsule SDF filled with the flat center sheet surface
        // sampled 10pt above the button. Using a rounded capsule SDF instead of an axis-aligned
        // rectangle keeps floating iOS 26 sheet bottom corners untouched and leaves a clean sheet
        // backdrop when the live button sucks inward during gather / snap.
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
        let nearSigmaPt = nearBlurPt * waveScaleK
        let farSigmaPt = max(farBlurPt, nearSigmaPt)

        guard let nearTex = encodeDownsampledGaussianBlur(
            cmd: cmd,
            sharp: sharp,
            widthPx: widthPx,
            heightPx: heightPx,
            sigmaPx: nearSigmaPt * pxPerPt
        ), let farTex = encodeDownsampledGaussianBlur(
            cmd: cmd,
            sharp: sharp,
            widthPx: widthPx,
            heightPx: heightPx,
            sigmaPx: farSigmaPt * pxPerPt
        ) else {
            return nil
        }

        cmd.commit()
        return ScreenTextures(sharp: sharp, near: nearTex, far: farTex, widthPx: widthPx, heightPx: heightPx)
    }

    private func encodeDownsampledGaussianBlur(
        cmd: MTLCommandBuffer,
        sharp: MTLTexture,
        widthPx: Int,
        heightPx: Int,
        sigmaPx: Double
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

/// SwiftUI wrapper around `MTKView` driving `LiquidGlassSweepMetalRenderer` at display refresh rate (60/120Hz).
struct LiquidGlassSweepMetalView: UIViewRepresentable {
    let renderer: LiquidGlassSweepMetalRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.isUserInteractionEnabled = false
        if let metalLayer = view.layer as? CAMetalLayer {
            metalLayer.isOpaque = false
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        }
        view.delegate = renderer
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        uiView.delegate = renderer
    }

    static func dismantleUIView(_ uiView: MTKView, coordinator: ()) {
        uiView.isPaused = true
        uiView.delegate = nil
    }
}
