import SwiftUI
import DistortionWavesKit

/// 只把按下前的整帧照片送进着色器。波圈经过的地方变透明，直接露出底下的实时导航。
struct StartTransitionView: View {
    let presentation: StartTransitionPresentation
    let cancel: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        // The full-window photo must not determine the interactive layer's size.
        // A ZStack reports the larger child's size, shifting Cancel below the safe area.
        Color.clear
            .background {
                TimelineView(.animation) { clock in
                    if let capture = presentation.capture, let source = capture.source,
                       presentation.transition.usesWave {
                        wave(capture: capture, source: source, at: presentation.frozenAt ?? clock.date)
                    } else {
                        fade(at: presentation.frozenAt ?? clock.date)
                    }
                }
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                if !presentation.didMountNavigation {
                    cancelButton
                }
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
        let frame = presentation.transition.waveFrame(at: now, navigationMounted: presentation.didMountNavigation)
        let size = capture.windowBounds.size
        // Capture guarantees zero-based app-window coordinates for both the photo and Start.
        let origin = CGPoint(x: source.midX, y: source.midY)
        let farthest = hypot(max(origin.x, size.width - origin.x), max(origin.y, size.height - origin.y))
        let style = colorScheme == .dark ? Self.darkRing : Self.lightRing
        let radius = (farthest + style.tail) * CGFloat(frame.travel)
        let halfPixel = 0.5 / max(displayScale, 1)
        let colors = style.palette.colors
        let shader = ShaderLibrary.startDeparture(
            .float2(size), .float2(origin), .float(frame.gather), .float(frame.travel),
            .float(radius), .float(farthest), .float(halfPixel),
            .float4(style.tail, style.lensWidth, style.amplitude, style.strength),
            Self.shaderColor(colors[0]), Self.shaderColor(colors[1]),
            Self.shaderColor(colors[2]), Self.shaderColor(colors[3]),
            .color(Color(uiColor: .systemBackground))
        )

        return Image(uiImage: capture.image)
            .resizable()
            .frame(width: size.width, height: size.height)
            // Gather ≤65 pt, ripple ≤10 pt, edge clamp ≤0.5 pt/axis; round up to 76 pt.
            .layerEffect(shader, maxSampleOffset: CGSize(width: 76, height: 76))
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }

    // Keep the pinned kit's center style and palette types. The app owns snapshot coverage:
    // the kit's transparent revealed layer previously crossfaded distant navigation details.
    private static let lightRing = ringStyle([0x6E26D1, 0x2142E8, 0x0096C2, 0xD9176D])
    private static let darkRing = ringStyle([0x994AFF, 0x386BFF, 0x08D6FA, 0xFF3891])

    private static func ringStyle(_ values: [UInt32]) -> DistortionWaveStyle {
        let colors = values.map(DistortionWaveColor.init(hex:))
        var style = DistortionWaveStyle(type: .center)
        style.lensWidth = 18
        style.tail = 34
        style.amplitude = 10
        style.strength = 0.87
        style.palette = DistortionWavePalette(colors: colors, ahead: colors[3], behind: colors[1])
        return style
    }

    private static func shaderColor(_ color: DistortionWaveColor) -> Shader.Argument {
        .color(Color(red: color.r / 255, green: color.g / 255, blue: color.b / 255))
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
