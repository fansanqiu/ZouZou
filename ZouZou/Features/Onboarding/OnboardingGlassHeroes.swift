import SwiftUI

/// 静态拟玻璃：半透明底色 + 顶部高光 + 细描边，替代实时玻璃/材质的每帧背景模糊采样。
/// 视觉与系统玻璃接近，但不驱动 backdrop blur（重复 float 动画下的主要卡顿源）。
extension View {
    @ViewBuilder
    func fauxGlass<S: InsettableShape>(_ shape: S, dark: Bool) -> some View {
        self
            .background {
                shape.fill(dark ? Color.white.opacity(0.10) : Color.white.opacity(0.58))
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(dark ? 0.26 : 0.72), .white.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
    }
}

/// 破框悬浮的玻璃胶囊徽章：单层拟玻璃，不再叠加第二层描边（静态着色，不做实时模糊）。
struct GlassChip: View {
    let icon: String
    var text: String?
    let colorScheme: ColorScheme
    var tint: Color = .accentColor

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            if let text {
                Text(text)
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, text == nil ? 10 : 12)
        .padding(.vertical, 8)
        .fauxGlass(Capsule(style: .continuous), dark: colorScheme == .dark)
    }
}

// MARK: - 微缩园区地图：Apple Park（Cupertino）
// 参照 Apple Park 的真实俯瞰布局：环形主楼与中央庭院、东南角 Steve Jobs Theater、
// 西北角游客中心、Apple Park Way 环形路，以及外围 N Tantau Ave / E Homestead Rd /
// Apple Park Way / N Wolfe Rd 与园内水塘、树林。

struct GlassCityMap: View {
    let variant: Int
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    var routeWidth: CGFloat = 3.8

    var body: some View {
        GeometryReader { proxy in
            let mapLayout = layout(for: proxy.size)
            let route = Self.route(in: mapLayout, variant: variant)
            ZStack {
                // 静态底图：园区道路、楼宇、绿地、水塘——只绘制一次，不进每帧时钟。
                Canvas { context, size in
                    var ctx = context
                    drawBase(in: &ctx, size: size)
                }

                // 动态路线层：路线几何在布局时算一次，动画交给 SwiftUI 形状插值。
                GlassCityRouteLayer(
                    path: route.path,
                    start: route.start,
                    end: route.end,
                    colorScheme: colorScheme,
                    reduceMotion: reduceMotion,
                    routeWidth: routeWidth
                )
            }
        }
    }

    private var dark: Bool { colorScheme == .dark }

    private struct Layout {
        let width: CGFloat
        let height: CGFloat
        let center: CGPoint
        let radius: CGFloat
        var loopRadius: CGFloat { radius * 1.36 }
    }

    private struct RouteGeometry {
        let path: Path
        let start: CGPoint
        let end: CGPoint
    }

    // MARK: 配色

    private var meadow: Color {
        dark ? Color(red: 0.07, green: 0.15, blue: 0.13) : Color(red: 0.87, green: 0.94, blue: 0.86)
    }

    private var lawn: Color {
        dark ? Color(red: 0.09, green: 0.20, blue: 0.16) : Color(red: 0.80, green: 0.91, blue: 0.78)
    }

    private var water: Color {
        dark ? Color(red: 0.08, green: 0.30, blue: 0.44) : Color(red: 0.62, green: 0.85, blue: 0.95)
    }

    private var roadFill: Color {
        dark ? Color.white.opacity(0.16) : Color.white.opacity(0.95)
    }

    private var roadLine: Color {
        dark ? Color.white.opacity(0.07) : Color.black.opacity(0.07)
    }

    private var roof: Color {
        dark ? Color(white: 0.33) : Color(red: 0.955, green: 0.965, blue: 0.98)
    }

    private var roofEdge: Color {
        dark ? Color.white.opacity(0.28) : Color(red: 0.62, green: 0.67, blue: 0.74)
    }

    private var roofShadow: Color {
        Color(red: 0.06, green: 0.20, blue: 0.12).opacity(dark ? 0.5 : 0.26)
    }

    private var treeFill: Color {
        dark ? Color(red: 0.16, green: 0.42, blue: 0.28) : Color(red: 0.42, green: 0.65, blue: 0.42)
    }

    private var treeHighlight: Color {
        dark ? Color(red: 0.24, green: 0.52, blue: 0.34) : Color(red: 0.56, green: 0.76, blue: 0.50)
    }

    private var labelColor: Color {
        dark ? Color.white.opacity(0.5) : Color(red: 0.24, green: 0.38, blue: 0.28).opacity(0.8)
    }

    private func layout(for size: CGSize) -> Layout {
        Layout(
            width: size.width,
            height: size.height,
            center: CGPoint(x: size.width * 0.50, y: size.height * 0.46),
            radius: min(size.width, size.height) * 0.295
        )
    }

    // MARK: 绘制

    /// 静态底图绘制：园区道路、楼宇、绿地、水塘、标注。不随时间变化，只在布局/外观变时重画。
    private func drawBase(in context: inout GraphicsContext, size: CGSize) {
        let l = layout(for: size)
        let w = l.width
        let h = l.height
        let cx = l.center.x
        let cy = l.center.y
        let r = l.radius

        // 园区草地：外圈浅绿，向内过渡到草坪
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(meadow))
        context.fill(
            Path(ellipseIn: CGRect(x: cx - r * 2.4, y: cy - r * 2.3, width: r * 4.8, height: r * 4.6)),
            with: .radialGradient(
                Gradient(colors: [lawn, meadow]),
                center: l.center,
                startRadius: r * 0.5,
                endRadius: max(w, h) * 0.72
            )
        )

        // 外围道路：N Tantau Ave（西）、E Homestead Rd（南）、Apple Park Way（北）、N Wolfe Rd（东）
        strokeRoad(&context, from: CGPoint(x: w * 0.07, y: -2), to: CGPoint(x: w * 0.07, y: h + 2), width: 6)
        strokeRoad(&context, from: CGPoint(x: -2, y: h * 0.90), to: CGPoint(x: w + 2, y: h * 0.895), width: 6)
        strokeRoad(&context, from: CGPoint(x: -2, y: h * 0.065), to: CGPoint(x: w + 2, y: h * 0.05), width: 6)
        strokeRoad(&context, from: CGPoint(x: w * 0.945, y: -2), to: CGPoint(x: w * 0.93, y: h + 2), width: 5)

        // Apple Park Way 环形园区路与四向接驳
        let loopRect = CGRect(
            x: cx - l.loopRadius,
            y: cy - l.loopRadius,
            width: l.loopRadius * 2,
            height: l.loopRadius * 2
        )
        let loopPath = Path(ellipseIn: loopRect)
        context.stroke(loopPath, with: .color(roadFill), style: StrokeStyle(lineWidth: 4.5))
        context.stroke(loopPath, with: .color(roadLine), style: StrokeStyle(lineWidth: 1, dash: [3, 6]))
        strokeRoad(&context, from: CGPoint(x: cx, y: h * 0.055), to: CGPoint(x: cx, y: cy - l.loopRadius), width: 4)
        strokeRoad(&context, from: CGPoint(x: cx, y: cy + l.loopRadius), to: CGPoint(x: cx, y: h * 0.897), width: 4)
        strokeRoad(&context, from: CGPoint(x: w * 0.07, y: cy), to: CGPoint(x: cx - l.loopRadius, y: cy), width: 4)
        strokeRoad(&context, from: CGPoint(x: cx + l.loopRadius, y: cy), to: CGPoint(x: w * 0.94, y: cy), width: 4)

        // 园内水塘（东南、东北）
        let southPond = CGPoint(x: cx + r * 0.42, y: cy + r * 1.66)
        drawPond(&context, center: southPond, size: CGSize(width: r * 0.64, height: r * 0.26))
        let eastPond = CGPoint(x: cx + r * 1.34, y: cy - r * 0.66)
        drawPond(&context, center: eastPond, size: CGSize(width: r * 0.4, height: r * 0.32))

        // 外围树林
        let treeAngles: [Double] = [
            -164, -146, -126, -104, -84, -64, -44, -26, -10, 8, 24, 40, 58, 74,
            98, 118, 136, 156, 176, 196, 214, 232, 250, 268, 286, 304, 322, 340,
        ]
        for (index, degree) in treeAngles.enumerated() {
            let radian = degree * .pi / 180
            let factor = 1.46 + CGFloat((index * 7) % 5) * 0.085
            let point = CGPoint(x: cx + cos(radian) * r * factor, y: cy + sin(radian) * r * factor)
            guard point.x > w * 0.105, point.x < w * 0.905, point.y > h * 0.095, point.y < h * 0.868 else { continue }
            guard distance(point, to: southPond) > r * 0.34, distance(point, to: eastPond) > r * 0.28 else { continue }
            drawTree(&context, at: point, radius: 2.6 + CGFloat(index % 3) * 0.5)
        }

        // Apple Park 环形主楼与中央庭院
        let outerRadius = r
        let innerRadius = r * 0.48
        let ring = ringPath(center: l.center, outer: outerRadius, inner: innerRadius)

        // 院落草坪
        let courtyardRect = CGRect(
            x: cx - innerRadius,
            y: cy - innerRadius,
            width: innerRadius * 2,
            height: innerRadius * 2
        )
        context.fill(Path(ellipseIn: courtyardRect), with: .color(lawn))

        // 主楼投影（本体绿色调阴影，不用纯黑）
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 2.5))
            layer.translateBy(x: 0, y: r * 0.07)
            layer.fill(ring, with: .color(roofShadow), style: FillStyle(eoFill: true))
        }

        // 环形屋面
        context.fill(ring, with: .color(roof), style: FillStyle(eoFill: true))
        let outerRect = CGRect(x: cx - outerRadius, y: cy - outerRadius, width: outerRadius * 2, height: outerRadius * 2)
        context.stroke(Path(ellipseIn: outerRect), with: .color(roofEdge), style: StrokeStyle(lineWidth: 1.2))
        let midRadius = (outerRadius + innerRadius) * 0.5
        let midRect = CGRect(x: cx - midRadius, y: cy - midRadius, width: midRadius * 2, height: midRadius * 2)
        context.stroke(Path(ellipseIn: midRect), with: .color(roofEdge.opacity(0.45)), style: StrokeStyle(lineWidth: 0.8))
        context.stroke(Path(ellipseIn: courtyardRect), with: .color(roofEdge), style: StrokeStyle(lineWidth: 1.2))

        // 院落水塘与树
        let courtyardPond = CGPoint(x: cx, y: cy + innerRadius * 0.2)
        let courtyardPondSize = CGSize(width: innerRadius * 0.98, height: innerRadius * 0.4)
        drawPond(&context, center: courtyardPond, size: courtyardPondSize)
        for degree in [200.0, 232, 264, 296, 328, 18, 46, 148, 174] {
            let radian = degree * .pi / 180
            let point = CGPoint(
                x: cx + cos(radian) * innerRadius * 0.72,
                y: cy + sin(radian) * innerRadius * 0.72
            )
            let pondDistance = hypot(
                (point.x - courtyardPond.x) / (courtyardPondSize.width * 0.62),
                (point.y - courtyardPond.y) / (courtyardPondSize.height * 0.62)
            )
            guard pondDistance > 1 else { continue }
            drawTree(&context, at: point, radius: 2.1)
        }

        // Steve Jobs Theater（东南角圆形剧场）
        let theaterAngle = 50.0 * .pi / 180
        let theaterCenter = CGPoint(
            x: cx + cos(theaterAngle) * r * 1.16,
            y: cy + sin(theaterAngle) * r * 1.16
        )
        let theaterRadius = r * 0.145
        let theaterRect = CGRect(
            x: theaterCenter.x - theaterRadius,
            y: theaterCenter.y - theaterRadius,
            width: theaterRadius * 2,
            height: theaterRadius * 2
        )
        context.fill(Path(ellipseIn: theaterRect), with: .color(roof))
        context.stroke(Path(ellipseIn: theaterRect), with: .color(roofEdge), style: StrokeStyle(lineWidth: 1))
        let theaterCore = theaterRect.insetBy(dx: theaterRadius * 0.45, dy: theaterRadius * 0.45)
        context.fill(Path(ellipseIn: theaterCore), with: .color(dark ? Color.white.opacity(0.16) : Color.accentColor.opacity(0.24)))

        // 游客中心（西北侧）
        let visitorRect = CGRect(
            x: cx - r * 1.3,
            y: cy - r * 0.95,
            width: r * 0.44,
            height: r * 0.28
        )
        let visitorPath = Path(roundedRect: visitorRect, cornerRadius: 3)
        context.fill(visitorPath, with: .color(roof))
        context.stroke(visitorPath, with: .color(roofEdge), style: StrokeStyle(lineWidth: 1))

        // 地名标注
        let resolvedLabel = context.resolve(
            Text("Apple Park")
                .font(.system(size: max(7, w * 0.043), weight: .semibold))
                .foregroundStyle(labelColor)
        )
        context.draw(resolvedLabel, at: CGPoint(x: cx, y: h * 0.955), anchor: .center)
    }

    // MARK: 绘制工具

    private func strokeRoad(_ context: inout GraphicsContext, from: CGPoint, to: CGPoint, width: CGFloat) {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        context.stroke(path, with: .color(roadFill), style: StrokeStyle(lineWidth: width, lineCap: .round))
        context.stroke(path, with: .color(roadLine), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [4, 6]))
    }

    private func drawPond(_ context: inout GraphicsContext, center: CGPoint, size: CGSize) {
        let rect = CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        context.fill(Path(ellipseIn: rect), with: .color(water))
        let inner = rect.insetBy(dx: size.width * 0.18, dy: size.height * 0.22)
        if inner.width > 2, inner.height > 2 {
            context.stroke(Path(ellipseIn: inner), with: .color(.white.opacity(dark ? 0.08 : 0.35)), style: StrokeStyle(lineWidth: 1))
        }
    }

    private func drawTree(_ context: inout GraphicsContext, at point: CGPoint, radius: CGFloat) {
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .color(treeFill))
        let inner = rect.insetBy(dx: radius * 0.44, dy: radius * 0.44)
        context.fill(Path(ellipseIn: inner), with: .color(treeHighlight))
    }

    private func distance(_ a: CGPoint, to b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private func ringPath(center: CGPoint, outer: CGFloat, inner: CGFloat) -> Path {
        var path = Path()
        path.addEllipse(in: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2, height: outer * 2))
        path.addEllipse(in: CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2))
        return path
    }

    // MARK: 路线

    private static func route(in layout: Layout, variant: Int) -> RouteGeometry {
        switch variant {
        case 0:
            // 屏 1：从西北侧出发，顺时针绕主楼大半圈到西南侧
            return arcRoute(layout: layout, from: 190, to: 470)
        case 1:
            // 屏 2：从北侧入口出发，绕 Apple Park 近一整圈
            return arcRoute(layout: layout, from: 255, to: 590)
        default:
            // 屏 3：从西南入口穿过南侧园区绕到东北果园
            return freeRoute(layout: layout)
        }
    }

    private static func arcRoute(layout: Layout, from: Double, to: Double) -> RouteGeometry {
        let radius = layout.loopRadius
        let center = layout.center
        func point(_ degree: Double) -> CGPoint {
            let radian = degree * .pi / 180
            return CGPoint(x: center.x + cos(radian) * radius, y: center.y + sin(radian) * radius)
        }
        var path = Path()
        let start = point(from)
        path.move(to: start)
        let steps = 140
        for step in 1...steps {
            let degree = from + (to - from) * Double(step) / Double(steps)
            path.addLine(to: point(degree))
        }
        return RouteGeometry(path: path, start: start, end: point(to))
    }

    private static func freeRoute(layout: Layout) -> RouteGeometry {
        let w = layout.width
        let h = layout.height
        let cx = layout.center.x
        let cy = layout.center.y
        let r = layout.radius
        let start = CGPoint(x: w * 0.17, y: h * 0.845)
        let end = CGPoint(x: cx + r * 0.35, y: cy - r * 1.55)
        var path = Path()
        path.move(to: start)
        path.addCurve(
            to: CGPoint(x: cx + r * 0.95, y: cy + r * 1.62),
            control1: CGPoint(x: w * 0.30, y: h * 0.93),
            control2: CGPoint(x: cx + r * 0.15, y: cy + r * 1.78)
        )
        path.addCurve(
            to: CGPoint(x: cx + r * 1.42, y: cy - r * 0.48),
            control1: CGPoint(x: w * 0.93, y: h * 0.76),
            control2: CGPoint(x: w * 0.95, y: cy + r * 0.35)
        )
        path.addCurve(
            to: end,
            control1: CGPoint(x: cx + r * 1.42, y: cy - r * 1.12),
            control2: CGPoint(x: cx + r * 0.95, y: cy - r * 1.55)
        )
        return RouteGeometry(path: path, start: start, end: end)
    }
}

/// 地图动态路线层：路线绘制进度、彗星、起点脉冲与终点标记。
/// 动画由 SwiftUI 形状插值驱动，路线几何在布局时只算一次；不再每帧用 Canvas 重绘整条路线，
/// 也不再用模糊滤镜（Canvas blur 是此前真机卡顿的主要 GPU 开销）。
private struct GlassCityRouteLayer: View {
    let path: Path
    let start: CGPoint
    let end: CGPoint
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    let routeWidth: CGFloat

    @State private var appearedAt: Date?
    @State private var progress: CGFloat = 0
    @State private var pulse = false
    @State private var cometHead: CGFloat = 0
    @State private var endVisible = false

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            // 外发光：宽半透明描边替代逐帧模糊
            path.trim(from: 0, to: progress)
                .stroke(
                    Color.accentColor.opacity(dark ? 0.5 : 0.3),
                    style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
                )

            // 主线
            path.trim(from: 0, to: progress)
                .stroke(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: routeWidth, lineCap: .round, lineJoin: .round)
                )

            // 流动虚线：只保留这一条低帧率轻量重绘，无滤镜
            FlowingRouteDashes(path: path, appearedAt: appearedAt, reduceMotion: reduceMotion)

            // 彗星高亮（入场完成后循环）
            path.trim(from: max(0, cometHead - 0.12), to: cometHead)
                .stroke(.white.opacity(0.25), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            path.trim(from: max(0, cometHead - 0.12), to: cometHead)
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round))

            // 起点脉冲
            Circle()
                .stroke(Color.accentColor.opacity(0.45), lineWidth: 2)
                .frame(width: 18, height: 18)
                .scaleEffect(pulse ? 29.0 / 9.0 : 1)
                .opacity(pulse ? 0 : 1)
                .position(start)

            // 起点圆点
            ZStack {
                Circle()
                    .fill(.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
            }
            .position(start)

            // 终点标记
            if endVisible {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .position(end)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .onAppear {
            appearedAt = Date()
            startAnimations()
        }
        .task {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(1250))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { endVisible = true }
            withAnimation(.linear(duration: 3.3).repeatForever(autoreverses: false)) { cometHead = 1 }
        }
    }

    private func startAnimations() {
        guard !reduceMotion else {
            progress = 1
            endVisible = true
            cometHead = 0.36
            return
        }
        withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 1.25).delay(0.08)) {
            progress = 1
        }
        withAnimation(.linear(duration: 1.818).repeatForever(autoreverses: false)) {
            pulse = true
        }
    }
}

/// 路线上的白色流动虚线：低帧率轻量重绘，只描一条虚线，不带模糊滤镜。
private struct FlowingRouteDashes: View {
    let path: Path
    let appearedAt: Date?
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: reduceMotion)) { timeline in
            let now = timeline.date
            let elapsed = reduceMotion ? 10 : max(0, now.timeIntervalSince(appearedAt ?? now))
            let progress = CGFloat(1 - pow(1 - min(1, elapsed / 1.25), 3))
            let time = reduceMotion ? 1.2 : now.timeIntervalSinceReferenceDate
            path.trimmedPath(from: 0, to: progress)
                .stroke(
                    .white.opacity(0.9),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [2, 9], dashPhase: -CGFloat(time * 24))
                )
        }
    }
}

// MARK: - 屏 1：玻璃舷窗里的 Apple Park + 环绕玻璃胶囊

struct GlassPortalHero: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var appeared = false
    @State private var float = false

    var body: some View {
        ZStack {
            portal
                .rotation3DEffect(.degrees(-7), axis: (x: 1, y: 0.3, z: 0), perspective: 0.6)
                .rotationEffect(.degrees(3))
                .offset(y: appeared ? 0 : 26)
                .scaleEffect(appeared ? 1 : 0.88)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "figure.walk", text: "15′", colorScheme: colorScheme)
                .offset(x: -102, y: float ? -100 : -92)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "bicycle", text: "2.4 km", colorScheme: colorScheme)
                .offset(x: 102, y: float ? -44 : -52)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "figure.run", text: "30′", colorScheme: colorScheme)
                .offset(x: 96, y: float ? 76 : 68)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "sparkles", text: nil, colorScheme: colorScheme)
                .offset(x: -102, y: float ? 48 : 56)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
        }
        .frame(width: 354, height: 316)
        .onAppear {
            guard !reduceMotion else {
                appeared = true
                return
            }
            withAnimation(.spring(response: 0.75, dampingFraction: 0.78).delay(0.05)) {
                appeared = true
            }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                float = true
            }
        }
    }

    private var portal: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 112, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.15) : Color.white)
                .frame(width: 224, height: 294)
                .overlay {
                    RoundedRectangle(cornerRadius: 112, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [.white.opacity(0.32), .white.opacity(0.06)]
                                    : [.white, Color.black.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 2
                        )
                }
                .shadow(
                    color: Color.accentColor.opacity(colorScheme == .dark ? 0.4 : 0.16),
                    radius: 22,
                    x: 0,
                    y: 12
                )

            GlassCityMap(variant: 0, colorScheme: colorScheme, reduceMotion: reduceMotion)
                .frame(width: 196, height: 266)
                .overlay {
                    LinearGradient(
                        colors: [.white.opacity(colorScheme == .dark ? 0.06 : 0.18), .clear, .black.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 100, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 100, style: .continuous)
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.16 : 0.45), lineWidth: 1)
                }
        }
        .frame(width: 224, height: 294)
    }
}

// MARK: - 屏 2：3D 透视手机 + 时间徽章 + 定位球

struct GlassPlannerHero: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var appeared = false
    @State private var float = false
    @State private var spin = false

    var body: some View {
        ZStack {
            phone
                .rotation3DEffect(.degrees(14), axis: (x: 1, y: -0.22, z: 0), perspective: 0.6)
                .rotationEffect(.degrees(-4))
                .mask(
                    LinearGradient(
                        colors: [.black, .black, .black.opacity(0.94), .black.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 352)
                )
                .offset(y: appeared ? 16 : 40)
                .scaleEffect(appeared ? 1 : 0.88)
                .opacity(appeared ? 1 : 0)

            timeBadge
                .rotationEffect(.degrees(4))
                .offset(x: 88, y: float ? -92 : -100)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.cyan],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "location.fill")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)
            .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.6))
            .shadow(color: Color.accentColor.opacity(colorScheme == .dark ? 0.45 : 0.3), radius: 12, x: 0, y: 6)
            .offset(x: -98, y: float ? -88 : -96)
            .scaleEffect(appeared ? 1 : 0.5)
            .opacity(appeared ? 1 : 0)
        }
        .frame(width: 354, height: 316)
        .onAppear {
            guard !reduceMotion else {
                appeared = true
                return
            }
            withAnimation(.spring(response: 0.75, dampingFraction: 0.78).delay(0.05)) {
                appeared = true
            }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                float = true
            }
        }
    }

    private var phone: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 38, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.985))
                .overlay {
                    RoundedRectangle(cornerRadius: 38, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [.white.opacity(0.4), .white.opacity(0.08)]
                                    : [.black.opacity(0.18), .black.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 2
                        )
                }
                .shadow(color: Color.accentColor.opacity(colorScheme == .dark ? 0.4 : 0.16), radius: 22, x: 0, y: 14)

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.black.opacity(0.86))
                    .frame(width: 62, height: 16)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                ZStack(alignment: .bottom) {
                    GlassCityMap(variant: 1, colorScheme: colorScheme, reduceMotion: reduceMotion)

                    HStack(spacing: 10) {
                        Image(systemName: "figure.walk")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.accentColor, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Capsule().fill(Color.primary.opacity(0.75)).frame(width: 58, height: 6)
                            Capsule().fill(Color.primary.opacity(0.28)).frame(width: 84, height: 5)
                        }
                        Spacer(minLength: 0)
                        Text("30′")
                            .font(.caption.weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.58)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(colorScheme == .dark ? 0.25 : 0.7), lineWidth: 1)
                    )
                    .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .frame(width: 222, height: 304)
    }

    private var timeBadge: some View {
        ZStack {
            Circle().fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.58))
            // 时间弧缓慢转动：交给图层旋转动画，不再用 24fps TimelineView 逐帧重绘。
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.1), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(spin ? -138 : -90))
            }
            .padding(9)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 8).repeatForever(autoreverses: false)) {
                    spin = true
                }
            }
            VStack(spacing: 2) {
                Image(systemName: "clock.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                Text("20–60′")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .frame(width: 118, height: 118)
        .overlay(
            Circle().strokeBorder(.white.opacity(colorScheme == .dark ? 0.28 : 0.85), lineWidth: 1.4)
        )
        .shadow(color: Color.accentColor.opacity(colorScheme == .dark ? 0.4 : 0.2), radius: 14, x: 0, y: 7)
    }
}

// MARK: - 屏 3：正视手机 + 破框玻璃通知卡

struct GlassReminderHero: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var appeared = false
    @State private var barProgress: CGFloat = 0.22

    var body: some View {
        ZStack {
            phone
                .rotationEffect(.degrees(-2))
                .offset(y: appeared ? 6 : 28)
                .scaleEffect(appeared ? 1 : 0.9)
                .opacity(appeared ? 1 : 0)

            notificationCard
                .offset(y: appeared ? 4 : 26)
                .scaleEffect(appeared ? 1 : 0.86)
                .opacity(appeared ? 1 : 0)
        }
        .frame(width: 354, height: 316)
        .task {
            // 入场动画延后一拍启动，确保首帧提交后正常过渡到终态。
            guard !reduceMotion else {
                appeared = true
                barProgress = 0.78
                return
            }
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) {
                appeared = true
            }
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeInOut(duration: 1.2)) {
                barProgress = 0.78
            }
        }
    }

    private var phone: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.13) : Color.white)
                .overlay {
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .strokeBorder(colorScheme == .dark ? .white.opacity(0.24) : .black.opacity(0.12), lineWidth: 2)
                }
                .shadow(color: Color.accentColor.opacity(colorScheme == .dark ? 0.4 : 0.14), radius: 20, x: 0, y: 10)

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.black.opacity(0.86))
                    .frame(width: 56, height: 15)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                GlassCityMap(variant: 2, colorScheme: colorScheme, reduceMotion: reduceMotion)
                    .overlay(
                        LinearGradient(
                            colors: [.white.opacity(colorScheme == .dark ? 0.05 : 0.12), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
        .frame(width: 202, height: 288)
    }

    private var notificationCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.cyan],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "bell.badge.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)
            .overlay(Circle().strokeBorder(.white.opacity(0.65), lineWidth: 1.4))
            .shadow(color: Color.accentColor.opacity(colorScheme == .dark ? 0.4 : 0.25), radius: 10, x: 0, y: 5)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    Capsule()
                        .fill(Color.primary.opacity(0.78))
                        .frame(width: 84, height: 8)
                    Spacer(minLength: 6)
                    Text("18:30")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                }

                Capsule()
                    .fill(Color.primary.opacity(0.26))
                    .frame(width: 132, height: 6)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.12))
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(0, proxy.size.width * barProgress))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .frame(width: 322)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.58)))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? .white.opacity(0.25) : .white.opacity(0.85),
                    lineWidth: 1
                )
        }
        .shadow(
            color: Color.accentColor.opacity(colorScheme == .dark ? 0.35 : 0.16),
            radius: 22,
            x: 0,
            y: 12
        )
    }
}
