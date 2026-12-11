import SwiftUI
import DistortionWavesKit

/// 点「开始」到进导航之间盖在整屏上的过场。什么时候结束由 `StartTransition` 决定，这里只按经过的秒数画。
/// A 的开场是 DistortionWave（Metal 波浪，追加六）：从「开始」按钮向上卷过整屏，把「开始」那一刻的
/// 地图现场卷走、露出暗场；波浪约 0.67 秒盖满后，进入暗场等路线、路线生长。时序仍由 `StartTransition`
/// 的相位机驱动（盖屏 / 进导航 / 兜底 / 取消），波浪只负责视觉层。
struct StartTransitionView: View {
    let transition: StartTransition
    /// 「开始」按钮的屏幕坐标；取不到时从屏幕下方中央起波。
    let source: CGRect?
    let mapSnapshot: UIImage?
    /// 算好的推荐路线；还没回来时为空。
    let route: [Coordinate]
    let cancel: () -> Void

    /// 撤掉过场用的动画：A 暗场 0.35 秒退去，B 0.5 秒从模糊里凝出，减弱动态效果 0.2 秒淡出。
    static func exitAnimation(for transition: StartTransition) -> Animation {
        if transition.reduceMotion { return .easeInOut(duration: StartTransition.fadeSeconds) }
        return switch transition.style {
        case .ripple: .easeOut(duration: 0.35)
        case .liquid: .easeOut(duration: 0.5)
        }
    }

    var body: some View {
        TimelineView(.animation) { context in
            stage(elapsed: max(0, context.date.timeIntervalSince(transition.startedAt)))
        }
        // 过场期间地图不接手势。
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { cancelButton }
        .environment(\.colorScheme, isDark ? .dark : colorScheme)
    }

    @Environment(\.colorScheme) private var colorScheme

    /// A 是暗场：取消按钮和读屏都按深色处理。
    private var isDark: Bool { transition.style == .ripple && !transition.reduceMotion }

    /// 波浪已发出：视图一挂上就翻 true，DistortionWave 从 0 播到 1（它靠 `isRevealed` 的变化起播）。
    @State private var waveSent = false

    @ViewBuilder
    private func stage(elapsed t: Double) -> some View {
        if transition.reduceMotion {
            fadeStage(t)
        } else {
            switch transition.style {
            case .ripple: rippleStage(t)
            case .liquid: liquidStage(t)
            }
        }
    }

    private var cancelButton: some View {
        Button(action: cancel) {
            Text("取消")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(minWidth: 120, minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.bottom, 24)
        .accessibilityHint("回到运动设置")
    }

    // MARK: - 减弱动态效果：0.2 秒淡入淡出

    private func fadeStage(_ t: Double) -> some View {
        let opacity = min(1, t / StartTransition.fadeSeconds)
        return ZStack {
            Color.black.opacity(0.35 * opacity).ignoresSafeArea()
            planningText.opacity(opacity)
        }
    }

    private var planningText: some View {
        Text("正在为你规划")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
    }

    // MARK: - A｜DistortionWave 波浪与暗场路线

    nonisolated private static let dim = 0.62
    nonisolated private static let fringeRed = Color(red: 1, green: 0.38, blue: 0.48)
    nonisolated private static let fringeCyan = Color(red: 0.38, green: 0.78, blue: 1)

    /// 追加六：底部按钮向上卷（.vertical）、蓝青海洋色、全屏无圆角、深浅自动跟随（appearance 默认）。
    nonisolated private static var waveStyle: DistortionWaveStyle {
        var style = DistortionWaveStyle(type: .vertical)
        style.anticipation = StartTransition.waveAnticipationSeconds
        style.travel = StartTransition.waveTravelSeconds
        style.cornerRadius = 0
        style.palette = .ocean
        return style
    }

    /// 波浪的开场源：「开始」按钮的屏幕坐标；拿不到时取屏幕下方中央一段（过场可兜底）。
    private func waveSource(in size: CGSize) -> CGRect {
        source ?? CGRect(x: size.width / 2 - 90, y: size.height - 170, width: 180, height: 60)
    }

    /// 波浪的 lean 点：按钮中心。
    private var waveFocus: CGPoint? {
        guard let source else { return nil }
        return CGPoint(x: source.midX, y: source.midY)
    }

    // layerEffect 不能采样 UIKit 地图；快照不可用时留空，让底下的主地图透出来。
    private func waveMapContent(in size: CGSize) -> some View {
        Group {
            if let mapSnapshot {
                Image(uiImage: mapSnapshot)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.clear
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func rippleStage(_ t: Double) -> some View {
        ZStack {
            // 波浪层：content = 被卷走的旧屏（地图快照），revealed = 卷过后的暗场底。
            GeometryReader { proxy in
                DistortionWave(
                    isRevealed: waveSent,
                    source: waveSource(in: proxy.size),
                    focus: waveFocus,
                    style: Self.waveStyle
                ) {
                    waveMapContent(in: proxy.size)
                } revealed: {
                    Color.black.opacity(Self.dim).ignoresSafeArea()
                }
                // 快照留在着色器外作底，避免设置面板收起时暗场透出空白地图。
                .background { waveMapContent(in: proxy.size) }
            }
            .ignoresSafeArea()
            // 暗场内容（呼吸圈 / 生长中的路线）盖在波浪之上：波浪盖满后才开始画。
            postField(t)
        }
        .accessibilityElement()
        .accessibilityLabel("正在规划路线")
        .onAppear { waveSent = true }
    }

    /// 波浪盖满之后的暗场内容：路线从起点长到终点；路线还没回来时中央一圈轻轻呼吸，表示还在算。
    private func postField(_ t: Double) -> some View {
        let growStart = transition.growStart
        let route = route
        let accent = Color(uiColor: Theme.accent)
        return Canvas { context, size in
            let routeBox = CGRect(x: 40, y: size.height * 0.22, width: size.width - 80, height: size.height * 0.42)
            if let growStart, t >= growStart, route.count > 1 {
                let grow = Self.easeInOut((t - growStart) / StartTransition.growSeconds)
                Self.drawRoute(in: &context, route: route, box: routeBox, progress: grow, accent: accent)
            } else if t >= StartTransition.waveCoverSeconds {
                let breath = 0.5 + 0.5 * sin(t * 4)
                let radius = 10 + 6 * breath
                let center = CGPoint(x: routeBox.midX, y: routeBox.midY)
                context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                      width: radius * 2, height: radius * 2)),
                               with: .color(.white.opacity(0.15 + 0.2 * breath)), lineWidth: 1.5)
            }
        }
        .ignoresSafeArea()
    }

    /// 路线按形状缩放进框里，从起点长到 `progress`：底下一层绿色辉光，两侧各错开 1.5pt 的红青色散，再描主线。
    nonisolated private static func drawRoute(in context: inout GraphicsContext, route: [Coordinate], box: CGRect,
                                              progress: Double, accent: Color) {
        let full = routePath(route, in: box)
        let path = full.trimmedPath(from: 0, to: progress)
        let style = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
        var glow = context
        glow.addFilter(.blur(radius: 8))
        glow.stroke(path, with: .color(accent.opacity(0.7)), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
        var fringe = context
        // 色散边缘：红青两道各自糊开一点，路线本体才看得出彩边。
        fringe.addFilter(.blur(radius: 1.6))
        fringe.blendMode = .plusLighter
        fringe.stroke(path.offsetBy(dx: -1.5, dy: 0), with: .color(fringeRed.opacity(0.45)), style: style)
        fringe.stroke(path.offsetBy(dx: 1.5, dy: 0), with: .color(fringeCyan.opacity(0.45)), style: style)
        context.stroke(path, with: .color(accent), style: style)
        if let start = routeStart(route, in: box) {
            context.fill(Path(ellipseIn: CGRect(x: start.x - 5, y: start.y - 5, width: 10, height: 10)), with: .color(.white))
        }
        if let tip = path.currentPoint {
            var head = context
            head.addFilter(.blur(radius: 3))
            head.fill(Path(ellipseIn: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10)), with: .color(.white.opacity(0.9)))
        }
    }

    // 1.3 评审遗留：与 SummaryView 的折线缩略图各写了一套同样的投影数学，待提成共用函数。
    /// 经纬度等比缩放进框里并居中（经度按纬度余弦压缩），与结束卡片的折线缩略图同一种投影。
    nonisolated private static func projected(_ route: [Coordinate], in box: CGRect) -> [CGPoint] {
        guard route.count > 1 else { return [] }
        let midLatitude = route.map(\.latitude).reduce(0, +) / Double(route.count)
        let xScale = cos(midLatitude * .pi / 180)
        let xs = route.map { $0.longitude * xScale }
        let ys = route.map(\.latitude)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return [] }
        let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
        let scale = min(box.width / spanX, box.height / spanY)
        let offsetX = box.minX + (box.width - spanX * scale) / 2
        let offsetY = box.minY + (box.height - spanY * scale) / 2
        return zip(xs, ys).map { x, y in CGPoint(x: offsetX + (x - minX) * scale, y: offsetY + (maxY - y) * scale) }
    }

    nonisolated private static func routePath(_ route: [Coordinate], in box: CGRect) -> Path {
        var path = Path()
        path.addLines(projected(route, in: box))
        return path
    }

    nonisolated private static func routeStart(_ route: [Coordinate], in box: CGRect) -> CGPoint? {
        projected(route, in: box).first
    }

    // MARK: - B｜液态模糊

    private func liquidStage(_ t: Double) -> some View {
        let melt = Self.easeInOut(t / StartTransition.meltSeconds)
        // 文字在融化过半时浮出，0.4 秒从虚到实。
        let words = Self.easeOut((t - 0.35) / 0.4)
        // 路线跟着整屏一起融化，进导航前 0.35 秒从模糊里化开。
        let routeFade = transition.enterAt.map { min(1, max(0, ($0 - t) / 0.35)) } ?? 1
        let route = route
        return ZStack {
            Rectangle().fill(.regularMaterial)
            Canvas { context, size in
                // 路线要用没加色块那层 60pt 模糊的副本，否则整条线会被糊没。
                var routeContext = context
                Self.drawBlobs(in: &context, size: size, time: t)
                Self.drawMeltedRoute(in: &routeContext, size: size, route: route, opacity: melt * routeFade)
            }
            planningText
                .blur(radius: 10 * (1 - words))
                .scaleEffect(0.96 + 0.04 * words)
                .opacity(words)
        }
        .opacity(melt)
        .ignoresSafeArea()
    }

    /// B 里的路线：不描边、不画端点，只把整条路线糊成一道主色余影，与色块一起融化。
    /// 算回来才出现（`route` 为空时不画），进导航前随 `opacity` 淡出。
    nonisolated private static func drawMeltedRoute(in context: inout GraphicsContext, size: CGSize,
                                                    route: [Coordinate], opacity: Double) {
        guard route.count > 1, opacity > 0.01 else { return }
        let box = CGRect(x: 40, y: size.height * 0.22, width: size.width - 80, height: size.height * 0.42)
        let path = routePath(route, in: box)
        let accent = Color(uiColor: Theme.accent)
        var halo = context
        halo.addFilter(.blur(radius: 18))
        halo.opacity = opacity
        halo.stroke(path, with: .color(accent.opacity(0.4)),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
        var core = context
        core.addFilter(.blur(radius: 7))
        core.opacity = opacity
        core.stroke(path, with: .color(accent.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
    }

    /// 四团大而软的色块缓慢漂移：灰、起点蓝和一小团主色，都压得很淡，不做大面积彩色或绿色渐变。
    nonisolated private static func drawBlobs(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let blobs: [(Color, Double)] = [
            (Color(uiColor: .systemGray3).opacity(0.7), 0.55),
            (Color(uiColor: Theme.origin).opacity(0.28), 0.45),
            (Color(uiColor: .systemGray2).opacity(0.5), 0.5),
            (Color(uiColor: Theme.accent).opacity(0.16), 0.3),
        ]
        context.addFilter(.blur(radius: 60))
        for (index, blob) in blobs.enumerated() {
            let phase = Double(index) * 1.9
            let center = CGPoint(x: size.width * (0.5 + 0.28 * cos(t * 0.7 + phase)),
                                 y: size.height * (0.45 + 0.22 * sin(t * 0.55 + phase * 1.3)))
            let radius = size.width * blob.1
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2)), with: .color(blob.0))
        }
    }

    // MARK: - 曲线

    nonisolated private static func easeOut(_ x: Double) -> Double {
        let p = min(1, max(0, x))
        return 1 - pow(1 - p, 3)
    }

    nonisolated private static func easeInOut(_ x: Double) -> Double {
        let p = min(1, max(0, x))
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }
}
