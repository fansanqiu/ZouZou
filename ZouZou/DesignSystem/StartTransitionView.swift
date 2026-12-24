import Observation
import SwiftUI
import UIKit

/// 共享一轮液态聚拢与彩色粒子折射波浪过场的状态、Metal 渲染器与可选顶层保留按钮。
@MainActor
@Observable
final class StartTransitionPresentation {
    var transition: StartTransition
    var didMountNavigation = false
    var didTriggerButtonPulse = false
    var frozenAt: Date?

    let capture: StartTransitionCapture?
    let renderer: LiquidGlassSweepMetalRenderer?
    let buttonDriver: LiquidGlassButtonDriver?
    let customKeptOverlay: (@MainActor () -> AnyView)?
    let onWavePulse: (@MainActor (Date) -> Void)?
    let reducedMotionTitle: String?

    init(
        transition: StartTransition,
        capture: StartTransitionCapture?,
        renderer: LiquidGlassSweepMetalRenderer?,
        buttonDriver: LiquidGlassButtonDriver? = nil,
        customKeptOverlay: (@MainActor () -> AnyView)? = nil,
        onWavePulse: (@MainActor (Date) -> Void)? = nil,
        reducedMotionTitle: String? = nil
    ) {
        self.transition = transition
        self.capture = capture
        self.renderer = renderer
        self.buttonDriver = buttonDriver
        self.customKeptOverlay = customKeptOverlay
        self.onWavePulse = onWavePulse
        self.reducedMotionTitle = reducedMotionTitle

        renderer?.frameProvider = { [weak self] in
            guard let self else {
                return StartTransition.FrameState(
                    mode: .reducedFade,
                    gather: 0,
                    haze: 0,
                    waveProgress: 0,
                    fadeOpacity: 0,
                    triggersButtonPulse: false
                )
            }
            let now = self.frozenAt ?? .now
            return self.transition.frame(at: now)
        }
    }

    func triggerWavePulseIfNeeded(at now: Date) {
        guard !didTriggerButtonPulse else { return }
        let frame = transition.frame(at: now)
        if frame.triggersButtonPulse {
            didTriggerButtonPulse = true
            buttonDriver?.triggerPulse(at: now)
            onWavePulse?(now)
        }
    }
}

/// 独立覆盖窗口中的过场视图：底层为 120Hz Metal 全屏聚拢与彩色粒子折射波浪，上层为保持清晰的液态玻璃按钮与返回取消热区。
struct StartTransitionView: View {
    @Environment(\.appLanguage) private var language
    let presentation: StartTransitionPresentation
    let cancel: () -> Void

    static func planningTitle(in language: AppLanguage) -> String {
        language.string("sport.transition.planning", defaultValue: "规划中", table: "Planning")
    }

    private var cancelLabel: String {
        language.string("sport.transition.back", defaultValue: "返回运动设置", table: "Planning")
    }

    private var cancelHint: String {
        language.string("sport.transition.cancel_hint", defaultValue: "取消路线规划", table: "Planning")
    }

    var body: some View {
        GeometryReader { _ in
            if let capture = presentation.capture,
               let source = capture.source,
               let renderer = presentation.renderer,
               presentation.transition.usesSweep {
                sweepLayers(capture: capture, source: source, renderer: renderer)
            } else {
                reducedMotionLayers
            }
        }
        .ignoresSafeArea()
    }

    private static let buttonPadX: CGFloat = 28
    private static let buttonPadTop: CGFloat = 22
    private static let buttonPadBottom: CGFloat = 50

    private func sweepLayers(
        capture: StartTransitionCapture,
        source: CGRect,
        renderer: LiquidGlassSweepMetalRenderer
    ) -> some View {
        let winSize = capture.windowBounds.size
        let span = max(120.0, Double(min(winSize.width, winSize.height)))
        let reach = span * 1.15
        let hostW = source.width + Self.buttonPadX * 2
        let hostH = source.height + Self.buttonPadTop + Self.buttonPadBottom
        let centerLocal = CGPoint(
            x: Self.buttonPadX + source.width * 0.5,
            y: Self.buttonPadTop + source.height * 0.5
        )
        let hostMidY = source.minY - Self.buttonPadTop + hostH * 0.5

        return ZStack(alignment: .topLeading) {
            // Absorb non-cancel touches while modal; OverlayWindow switches to pass-through once wave runs.
            Color.clear
                .contentShape(Rectangle())

            LiquidGlassSweepMetalView(renderer: renderer)
                .frame(width: winSize.width, height: winSize.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if presentation.buttonDriver != nil || presentation.customKeptOverlay != nil {
                TimelineView(.animation) { clock in
                    let now = presentation.frozenAt ?? clock.date
                    let frame = presentation.transition.frame(at: now)
                    let opacity = keptButtonOpacity(for: frame, source: source, viewportSize: winSize)
                    let gatherShader = ShaderLibrary.liquidGlassButtonGather(
                        .float2(Float(centerLocal.x), Float(centerLocal.y)),
                        .float4(
                            Float(frame.gather),
                            Float(span),
                            Float(reach),
                            Float(StartTransition.buttonSinkStrength)
                        )
                    )
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .frame(width: hostW, height: hostH)
                        if let driver = presentation.buttonDriver {
                            LiquidGlassActionButton(
                                driver: driver,
                                isEnabled: true,
                                interactive: false,
                                action: {}
                            )
                            .frame(width: source.width, height: source.height)
                            .offset(x: Self.buttonPadX, y: Self.buttonPadTop)
                        } else if let overlay = presentation.customKeptOverlay {
                            overlay()
                                .frame(width: source.width, height: source.height)
                                .offset(x: Self.buttonPadX, y: Self.buttonPadTop)
                        }
                    }
                    .frame(width: hostW, height: hostH)
                    .distortionEffect(
                        gatherShader,
                        maxSampleOffset: CGSize(width: 68, height: 32),
                        isEnabled: frame.gather > 0.0005
                    )
                    .opacity(opacity)
                    .position(x: source.midX, y: hostMidY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }

            // 「规划中」聚拢期间仅保留运动设置左上角「<」可点以取消并平滑回弹（保持节点常驻，避免结构增删引起图层抖动）。
            if let back = capture.backButton {
                TimelineView(.periodic(from: .now, by: 0.05)) { clock in
                    let now = presentation.frozenAt ?? clock.date
                    let isWaiting = presentation.transition.phase(at: now) == .waiting
                    Button(action: cancel) {
                        Color.clear
                            .frame(width: back.width + 24, height: back.height + 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: back.midX, y: back.midY)
                    .allowsHitTesting(isWaiting)
                    .accessibilityHidden(!isWaiting)
                    .accessibilityLabel(cancelLabel)
                    .accessibilityHint(cancelHint)
                }
            }
        }
        .frame(width: winSize.width, height: winSize.height)
    }

    private func keptButtonOpacity(
        for frame: StartTransition.FrameState,
        source: CGRect,
        viewportSize: CGSize
    ) -> Double {
        guard frame.mode == .wave else { return 1.0 }
        let (style, k) = LiquidGlassWaveModel.Style.colorfulCenter(viewportSize: viewportSize)
        let srcScaled = CGRect(
            x: Double(source.minX) / k,
            y: Double(source.minY) / k,
            width: Double(source.width) / k,
            height: Double(source.height) / k
        )
        let front = LiquidGlassWaveModel.waveFront(
            progress: frame.waveProgress,
            source: srcScaled,
            width: Double(viewportSize.width) / k,
            height: Double(viewportSize.height) / k,
            style: style
        )
        return StartTransition.keptButtonOpacity(
            frontRadiusPt: front.radius * k,
            buttonRect: source,
            viewportHeight: Double(viewportSize.height)
        )
    }

    private var reducedMotionLayers: some View {
        TimelineView(.animation) { clock in
            let now = presentation.frozenAt ?? clock.date
            let frame = presentation.transition.frame(at: now)
            ZStack(alignment: .topLeading) {
                Color(uiColor: .systemBackground)
                    .opacity(0.88 * frame.fadeOpacity)
                    .ignoresSafeArea()
                Text(presentation.reducedMotionTitle ?? Self.planningTitle(in: language))
                    .font(.title3.weight(.semibold))
                    .opacity(frame.fadeOpacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if presentation.transition.phase(at: now) == .waiting {
                    Button(action: cancel) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .background(Color(.tertiarySystemFill), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 20)
                    .padding(.top, 60)
                    .accessibilityLabel(cancelLabel)
                    .accessibilityHint(cancelHint)
                }
            }
        }
    }
}
