import SwiftUI
import DistortionWavesKit

/// 只把按下前的整帧照片送进着色器。波圈经过的地方变透明，直接露出同一窗口里的实时导航。
struct StartTransitionView: View {
    let presentation: StartTransitionPresentation
    let cancel: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.animation) { clock in
            if let capture = presentation.capture, let source = capture.source,
               presentation.transition.usesWave {
                wave(capture: capture, source: source, at: presentation.frozenAt ?? clock.date)
            } else {
                fade(at: presentation.frozenAt ?? clock.date)
            }
        }
        .overlay(alignment: .bottom) {
            if !presentation.didMountNavigation { cancelButton }
        }
    }

    private var cancelButton: some View {
        Button(action: cancel) {
            Text("取消")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(minWidth: 120, minHeight: 44)
                .background(.background, in: .capsule)
                .overlay { Capsule().strokeBorder(.primary.opacity(0.15)) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 6)
        .accessibilityHint("回到运动设置")
    }

    private func fade(at now: Date) -> some View {
        let elapsed = now.timeIntervalSince(presentation.transition.startedAt)
        let progress = min(1, max(0, elapsed / StartTransition.fadeSeconds))
        return ZStack {
            Color(uiColor: .systemBackground).opacity(0.88).ignoresSafeArea()
            Text("正在为你规划").font(.title3.weight(.semibold))
        }
        .opacity(progress)
    }

    private func wave(capture: StartTransitionCapture, source: CGRect, at now: Date) -> some View {
        let style = Self.waveStyle(dark: colorScheme == .dark)
        let transition = presentation.transition
        let elapsed = transition.waveElapsed(at: now)
        // 任何一帧若导航还没挂好，保留蓄力终点，不让照片提前开洞。
        let readyElapsed = presentation.didMountNavigation ? elapsed : min(elapsed, style.anticipation)
        let progress = min(1, readyElapsed / style.duration)
        return DistortionWave(isRevealed: false, source: source, style: style, appearance: .light, scrub: progress) {
            Image(uiImage: capture.image)
                .resizable()
                .frame(width: capture.windowBounds.width, height: capture.windowBounds.height)
        } revealed: {
            Color.clear
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private static func waveStyle(dark: Bool) -> DistortionWaveStyle {
        var style = DistortionWaveStyle(type: .center)
        style.anticipation = StartTransition.waveAnticipationSeconds
        style.travel = StartTransition.waveTravelSeconds
        style.linger = 0
        style.rimFade = style.travel  // scrub 的时钟要覆盖完整行程，即使关闭边缘余光
        style.hairlineFade = 0
        style.hairlineLinger = 0
        style.particleLife = 0
        style.particleCount = 0
        style.cornerRadius = 0
        style.pull = 52
        style.gatherGlow = 0
        style.gatherDots = 0
        style.rimStrength = 0
        style.hairlineWidth = 0
        style.hairlineOpacity = 0
        style.amplitude = 12
        style.swell = 0
        // 波前必须在库关闭遮罩之前越过最远角；否则会短暂露出整张旧照片。
        style.easing = DistortionWaveEasing(0.22, 0.84, 0.36, 1)
        style.aberration = 0
        style.lensWidth = 44
        style.blur = 5
        style.blurAhead = 18
        style.blurBehind = 20
        style.lead = 28
        style.tail = 29
        style.strength = dark ? 1.0 : 1.45
        // 两种外观都走库的纯彩色路径，不让暗色版叠加近白色光芯。
        style.palette = dark ? DistortionWavePalette(
            colors: [.init(101, 100, 247), .init(62, 126, 255), .init(32, 218, 240),
                     .init(72, 130, 253), .init(224, 83, 170), .init(149, 87, 247)],
            ahead: .init(231, 108, 190), behind: .init(48, 158, 237)
        ) : DistortionWavePalette(
            colors: [.init(79, 49, 215), .init(34, 70, 225), .init(0, 152, 183),
                     .init(41, 97, 225), .init(187, 27, 132), .init(110, 47, 224)],
            ahead: .init(185, 40, 139), behind: .init(20, 124, 202)
        )
        return style
    }
}

/// 两个 SwiftUI 根共享同一轮过场；算路完成只更新时间，不替换着色器或截图。
@MainActor @Observable final class StartTransitionPresentation {
    var transition: StartTransition
    var didMountNavigation = false
    var frozenAt: Date?
    let capture: StartTransitionCapture?
    let initialDepartureCount: Int

    init(transition: StartTransition, capture: StartTransitionCapture?, initialDepartureCount: Int) {
        self.transition = transition
        self.capture = capture
        self.initialDepartureCount = initialDepartureCount
    }
}
