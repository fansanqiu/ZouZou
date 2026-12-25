import Combine
import Observation
import SwiftUI

/// 首次启动单屏欢迎：只做情绪铺垫，不前置请求系统权限。
/// 视觉采用与「隐藏地图」「路线缩略图」同源的极简几何画布（无位图插画），
/// 用虚线直达与主色绕路两条路径呼应产品核心理念。
/// 定位权限在主界面需要当前位置时按需触发，通知权限在首次进入隐藏地图时按需说明并请求。
struct OnboardingView: View {
    /// 根视图持有的引导完成标记：点主按钮置位后，根视图切到主界面。
    let onboarding: OnboardingState

    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text(localized("onboarding.intro.label", "走走"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(.secondaryLabel))

                OnboardingDetourStage(height: dynamicTypeSize.isAccessibilitySize ? 164 : 232)
                    .frame(maxWidth: 340)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(localized("onboarding.intro.illustration", "街区的散步路线"))
                    .padding(.bottom, 8)

                VStack(spacing: 12) {
                    Text(localized("onboarding.intro.title", "出去走走吧。"))
                        .font(.largeTitle.bold())
                        .foregroundStyle(Color(.label))
                        .accessibilityAddTraits(.isHeader)

                    Text(localized(
                        "onboarding.intro.body",
                        "下班骑回家只要 15 分钟，可有时，我们还想在路上多待一会儿。午休想出去透口气，又怕来不及回来。——我们做了走走，想让忙碌的一天里，也能腾出一点时间，到外面转一圈。"
                    ))
                    .font(.body)
                    .foregroundStyle(Color(.secondaryLabel))
                    .lineSpacing(6)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onboarding.complete) {
                Text(localized("onboarding.intro.action", "打开地图"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("onboarding-primary")
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .background(Color(.systemBackground))
        }
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    private func localized(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        language.string(key, defaultValue: defaultValue, table: "Onboarding")
    }
}

/// 纯代码绘制的「直达 vs. 绕路」几何舞台：
/// - 承袭 `HiddenMap` 的淡灰圆角画布（32pt 连续圆角）与微弱点阵；
/// - 承袭 `RouteThumbnail` 的主色路线、空心起点圆与实心终点圆；
/// - 开启减弱动态效果或低电量模式时保持静态，不播放移动光点。
private struct OnboardingDetourStage: View {
    let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var animates: Bool { !reduceMotion && !lowPower }

    var body: some View {
        Group {
            if animates {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    canvas(at: timeline.date)
                }
            } else {
                canvas(at: nil)
            }
        }
        .frame(height: height)
        .background(stageFill, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .strokeBorder(stageBorder, lineWidth: 0.5)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private var stageFill: Color {
        Color(red: 120.0 / 255, green: 120.0 / 255, blue: 128.0 / 255)
            .opacity(colorScheme == .dark ? 0.14 : 0.06)
    }

    private var stageBorder: Color {
        Color(.separator).opacity(colorScheme == .dark ? 0.35 : 0.18)
    }

    private func canvas(at date: Date?) -> some View {
        Canvas { context, size in
            drawDotGrid(in: &context, size: size)

            let start = DetourGeometry.point(DetourGeometry.start, in: size)
            let end = DetourGeometry.point(DetourGeometry.end, in: size)

            // 1. 下层虚线：最短直达路线（对应「骑回家只要 15 分钟」）。
            var directPath = Path()
            directPath.move(to: start)
            directPath.addLine(to: end)
            context.stroke(
                directPath,
                with: .color(Color(uiColor: Theme.alternateRoute).opacity(colorScheme == .dark ? 0.55 : 0.45)),
                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, dash: [4, 6])
            )

            // 2. 上层主色实线：从容绕一圈的路线（C¹ 连续双段贝塞尔曲线）。
            let detourPath = DetourGeometry.detourPath(in: size)
            context.stroke(
                detourPath,
                with: .color(Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)),
                style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                detourPath,
                with: .color(Color.accentColor),
                style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
            )

            // 3. 沿绕路缓缓前行的光点（静态模式下不绘制）。
            if let date {
                let cycle = 7.2
                let raw = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle) / cycle
                let normalized = raw < 0 ? raw + 1 : raw
                // 前 82% 平滑走完全程，余下短暂淡出停顿，保持从容节奏。
                let travel = min(1, normalized / 0.82)
                let eased = travel * travel * (3 - 2 * travel)
                let fadeIn = min(1, travel / 0.10)
                let fadeOut = normalized > 0.82 ? max(0, 1 - (normalized - 0.82) / 0.14) : 1
                let opacity = fadeIn * fadeOut

                if opacity > 0.01 {
                    let dot = DetourGeometry.sampleDetour(at: eased, in: size)
                    let halo = CGRect(x: dot.x - 11, y: dot.y - 11, width: 22, height: 22)
                    context.fill(
                        Path(ellipseIn: halo),
                        with: .color(Color.accentColor.opacity((colorScheme == .dark ? 0.34 : 0.22) * opacity))
                    )
                    let core = CGRect(x: dot.x - 4.5, y: dot.y - 4.5, width: 9, height: 9)
                    context.fill(Path(ellipseIn: core), with: .color(.white.opacity(opacity)))
                    context.stroke(
                        Path(ellipseIn: core),
                        with: .color(Color.accentColor.opacity(opacity)),
                        style: StrokeStyle(lineWidth: 2.2)
                    )
                }
            }

            // 4. 起终点标记：与 `RouteThumbnail` 完全一致（空心起点、实心终点）。
            drawMarker(at: end, fill: Color.accentColor, stroke: .white, strokeWidth: 2.5, in: &context)
            drawMarker(at: start, fill: .white, stroke: Color.accentColor, strokeWidth: 3.5, in: &context)
        }
    }

    private func drawDotGrid(in context: inout GraphicsContext, size: CGSize) {
        let columns = 9
        let rows = 6
        let insetX = size.width * 0.10
        let insetY = size.height * 0.14
        let stepX = (size.width - insetX * 2) / CGFloat(columns - 1)
        let stepY = (size.height - insetY * 2) / CGFloat(rows - 1)
        let dotColor = Color(.secondaryLabel).opacity(colorScheme == .dark ? 0.20 : 0.14)

        for row in 0..<rows {
            for col in 0..<columns {
                let x = insetX + CGFloat(col) * stepX
                let y = insetY + CGFloat(row) * stepY
                let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                context.fill(Path(ellipseIn: rect), with: .color(dotColor))
            }
        }
    }

    private func drawMarker(
        at point: CGPoint,
        fill: Color,
        stroke: Color,
        strokeWidth: CGFloat,
        in context: inout GraphicsContext
    ) {
        let outer = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
        context.fill(Path(ellipseIn: outer), with: .color(fill))
        let ring = outer.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
        context.stroke(Path(ellipseIn: ring), with: .color(stroke), style: StrokeStyle(lineWidth: strokeWidth))
    }
}

/// 归一化坐标系（0…1）下的绕路曲线几何：两段在 `mid` 处保持 C¹ 切线连续。
private enum DetourGeometry {
    static let start = CGPoint(x: 0.16, y: 0.76)
    static let c1 = CGPoint(x: 0.12, y: 0.42)
    static let c2 = CGPoint(x: 0.28, y: 0.22)
    static let mid = CGPoint(x: 0.46, y: 0.30)
    static let c3 = CGPoint(x: 0.64, y: 0.38)
    static let c4 = CGPoint(x: 0.76, y: 0.44)
    static let end = CGPoint(x: 0.84, y: 0.26)

    static func point(_ normalized: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
    }

    static func detourPath(in size: CGSize) -> Path {
        var path = Path()
        path.move(to: point(start, in: size))
        path.addCurve(to: point(mid, in: size), control1: point(c1, in: size), control2: point(c2, in: size))
        path.addCurve(to: point(end, in: size), control1: point(c3, in: size), control2: point(c4, in: size))
        return path
    }

    static func sampleDetour(at t: Double, in size: CGSize) -> CGPoint {
        let clamped = max(0, min(1, t))
        let normalized: CGPoint
        if clamped <= 0.55 {
            let local = clamped / 0.55
            normalized = cubicBezier(p0: start, p1: c1, p2: c2, p3: mid, t: local)
        } else {
            let local = (clamped - 0.55) / 0.45
            normalized = cubicBezier(p0: mid, p1: c3, p2: c4, p3: end, t: local)
        }
        return point(normalized, in: size)
    }

    private static func cubicBezier(
        p0: CGPoint,
        p1: CGPoint,
        p2: CGPoint,
        p3: CGPoint,
        t: Double
    ) -> CGPoint {
        let u = 1 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t
        let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }
}

/// 引导完成标记：可观察、落盘，只用于下次启动跳过引导。
@MainActor
@Observable
final class OnboardingState {
    /// 沿用旧键，已看过引导的用户不重看。
    static let storageKey = "walking.hasSeenOnboarding"

    private(set) var isComplete: Bool
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isComplete = defaults.bool(forKey: Self.storageKey)
    }

    /// 点欢迎页主按钮即完成；不依赖任何系统权限结果。
    func complete() {
        isComplete = true
        defaults.set(true, forKey: Self.storageKey)
    }
}

#Preview("Light") {
    OnboardingView(onboarding: OnboardingState(defaults: UserDefaults(suiteName: "OnboardingPreview.Light") ?? .standard))
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    OnboardingView(onboarding: OnboardingState(defaults: UserDefaults(suiteName: "OnboardingPreview.Dark") ?? .standard))
        .preferredColorScheme(.dark)
}
