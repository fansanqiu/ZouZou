import SwiftUI

/// 破框悬浮的玻璃胶囊徽章。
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
        .glassEffect(.regular, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? .white.opacity(0.22) : .white.opacity(0.9),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: 10, x: 0, y: 5)
    }
}

// MARK: - 共享微缩街区地图（纯 SwiftUI Canvas，带路线拖尾与脉冲）

struct GlassCityMap: View {
    let variant: Int
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    var routeWidth: CGFloat = 3.8

    @State private var appearedAt: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let now = timeline.date
            let elapsed = reduceMotion ? 10 : max(0, now.timeIntervalSince(appearedAt ?? now))
            let progress = CGFloat(1 - pow(1 - min(1, elapsed / 1.25), 3))
            let time = reduceMotion ? 1.2 : now.timeIntervalSinceReferenceDate
            Canvas { context, size in
                var ctx = context
                draw(in: &ctx, size: size, progress: progress, time: time)
            }
        }
        .onAppear { appearedAt = Date() }
    }

    private var dark: Bool { colorScheme == .dark }

    private func draw(in context: inout GraphicsContext, size: CGSize, progress: CGFloat, time: TimeInterval) {
        let w = size.width
        let h = size.height

        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .color(dark ? Color(white: 0.095) : Color(red: 0.93, green: 0.955, blue: 0.985))
        )

        // 河流
        var river = Path()
        river.move(to: CGPoint(x: -12, y: h * 0.74))
        river.addCurve(
            to: CGPoint(x: w + 12, y: h * 0.54),
            control1: CGPoint(x: w * 0.30, y: h * 0.90),
            control2: CGPoint(x: w * 0.68, y: h * 0.40)
        )
        context.stroke(
            river,
            with: .color(dark ? Color.accentColor.opacity(0.24) : Color.cyan.opacity(0.22)),
            style: StrokeStyle(lineWidth: w * 0.13, lineCap: .round)
        )
        context.stroke(
            river,
            with: .color(.white.opacity(dark ? 0.08 : 0.4)),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
        )

        // 公园与树
        let parks: [(CGRect, Int)] = [
            (CGRect(x: w * 0.06, y: h * 0.12, width: w * 0.30, height: h * 0.22), 5),
            (CGRect(x: w * 0.62, y: h * 0.66, width: w * 0.29, height: h * 0.21), 4),
            (CGRect(x: w * 0.60, y: h * 0.07, width: w * 0.24, height: h * 0.16), 3),
        ]
        for (index, park) in parks.enumerated() {
            let rect = park.0
            context.fill(
                Path(roundedRect: rect, cornerRadius: 12),
                with: .color(dark ? Color.mint.opacity(0.16) : Color.mint.opacity(0.24))
            )
            for tree in 0..<park.1 {
                let fx = CGFloat((tree * 37 + index * 13) % 86 + 7) / 100
                let fy = CGFloat((tree * 59 + index * 17) % 82 + 9) / 100
                let point = CGPoint(x: rect.minX + rect.width * fx, y: rect.minY + rect.height * fy)
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - 3.2, y: point.y - 3.2, width: 6.4, height: 6.4)),
                    with: .color(dark ? Color.green.opacity(0.4) : Color.green.opacity(0.45))
                )
            }
        }

        // 建筑街区
        let blocks: [CGRect] = [
            CGRect(x: w * 0.45, y: h * 0.08, width: w * 0.22, height: h * 0.18),
            CGRect(x: w * 0.74, y: h * 0.12, width: w * 0.19, height: h * 0.24),
            CGRect(x: w * 0.09, y: h * 0.44, width: w * 0.26, height: h * 0.18),
            CGRect(x: w * 0.44, y: h * 0.34, width: w * 0.24, height: h * 0.16),
            CGRect(x: w * 0.19, y: h * 0.73, width: w * 0.32, height: h * 0.17),
            CGRect(x: w * 0.40, y: h * 0.79, width: w * 0.20, height: h * 0.14),
        ]
        for rect in blocks {
            context.fill(
                Path(roundedRect: rect, cornerRadius: 8),
                with: .color(dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
            )
            let inner = rect.insetBy(dx: rect.width * 0.2, dy: rect.height * 0.22)
            if inner.width > 5, inner.height > 5 {
                context.fill(
                    Path(roundedRect: inner, cornerRadius: 4),
                    with: .color(dark ? Color.white.opacity(0.05) : Color.white.opacity(0.55))
                )
            }
        }

        // 道路网格
        let roads: [(CGPoint, CGPoint, CGFloat)] = [
            (CGPoint(x: 0, y: h * 0.30), CGPoint(x: w, y: h * 0.26), 7),
            (CGPoint(x: 0, y: h * 0.60), CGPoint(x: w, y: h * 0.58), 6),
            (CGPoint(x: w * 0.38, y: 0), CGPoint(x: w * 0.42, y: h), 7),
            (CGPoint(x: w * 0.70, y: 0), CGPoint(x: w * 0.62, y: h), 6),
            (CGPoint(x: 0, y: h * 0.45), CGPoint(x: w, y: h * 0.43), 4),
        ]
        for (start, end, width) in roads {
            var road = Path()
            road.move(to: start)
            road.addLine(to: end)
            context.stroke(
                road,
                with: .color(dark ? Color.white.opacity(0.14) : Color.white.opacity(0.96)),
                style: StrokeStyle(lineWidth: width, lineCap: .round)
            )
            context.stroke(
                road,
                with: .color(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.07)),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [4, 7])
            )
        }

        // 规划路线
        let route = Self.routePath(in: size, variant: variant)
        let trimmed = route.trimmedPath(from: 0, to: max(0, min(1, progress)))
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 4))
            layer.stroke(
                trimmed,
                with: .color(Color.accentColor.opacity(dark ? 0.55 : 0.35)),
                style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            )
        }
        context.stroke(
            trimmed,
            with: .linearGradient(
                Gradient(colors: [Color.accentColor, Color.cyan]),
                startPoint: CGPoint(x: 0, y: h),
                endPoint: CGPoint(x: w, y: 0)
            ),
            style: StrokeStyle(lineWidth: routeWidth, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            trimmed,
            with: .color(.white.opacity(0.9)),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [2, 9], dashPhase: -CGFloat(time * 24))
        )
        if progress > 0.98 {
            let head = CGFloat((time * 0.3).truncatingRemainder(dividingBy: 1))
            let comet = route.trimmedPath(from: max(0, head - 0.12), to: head)
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 3))
                layer.stroke(comet, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
        }

        // 起点脉冲
        let start = Self.routeStart(in: size, variant: variant)
        let phase = CGFloat((time * 0.55).truncatingRemainder(dividingBy: 1))
        let radius = 9 + 20 * phase
        context.stroke(
            Path(ellipseIn: CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(Color.accentColor.opacity(0.4 * (1 - phase))),
            style: StrokeStyle(lineWidth: 2)
        )
        context.fill(Path(ellipseIn: CGRect(x: start.x - 7, y: start.y - 7, width: 14, height: 14)), with: .color(.white))
        context.fill(Path(ellipseIn: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)), with: .color(Color.accentColor))

        // 终点标记
        if progress > 0.9 {
            let end = Self.routeEnd(in: size, variant: variant)
            let rect = CGRect(x: end.x - 5.5, y: end.y - 5.5, width: 11, height: 11)
            context.fill(Path(ellipseIn: rect), with: .color(Color.accentColor))
            context.stroke(Path(ellipseIn: rect), with: .color(.white), style: StrokeStyle(lineWidth: 2))
        }
    }

    private static func routeStart(in size: CGSize, variant: Int) -> CGPoint {
        switch variant {
        case 1: CGPoint(x: size.width * 0.42, y: size.height * 0.66)
        case 2: CGPoint(x: size.width * 0.24, y: size.height * 0.78)
        default: CGPoint(x: size.width * 0.22, y: size.height * 0.76)
        }
    }

    private static func routeEnd(in size: CGSize, variant: Int) -> CGPoint {
        switch variant {
        case 1: CGPoint(x: size.width * 0.64, y: size.height * 0.24)
        case 2: CGPoint(x: size.width * 0.74, y: size.height * 0.22)
        default: CGPoint(x: size.width * 0.78, y: size.height * 0.24)
        }
    }

    private static func routePath(in size: CGSize, variant: Int) -> Path {
        let w = size.width
        let h = size.height
        var path = Path()
        switch variant {
        case 1:
            path.move(to: routeStart(in: size, variant: 1))
            path.addCurve(
                to: CGPoint(x: w * 0.26, y: h * 0.34),
                control1: CGPoint(x: w * 0.20, y: h * 0.62),
                control2: CGPoint(x: w * 0.16, y: h * 0.44)
            )
            path.addCurve(
                to: routeEnd(in: size, variant: 1),
                control1: CGPoint(x: w * 0.38, y: h * 0.18),
                control2: CGPoint(x: w * 0.54, y: h * 0.12)
            )
            path.addCurve(
                to: CGPoint(x: w * 0.74, y: h * 0.58),
                control1: CGPoint(x: w * 0.80, y: h * 0.34),
                control2: CGPoint(x: w * 0.84, y: h * 0.50)
            )
        case 2:
            path.move(to: routeStart(in: size, variant: 2))
            path.addCurve(
                to: CGPoint(x: w * 0.54, y: h * 0.52),
                control1: CGPoint(x: w * 0.18, y: h * 0.58),
                control2: CGPoint(x: w * 0.44, y: h * 0.66)
            )
            path.addCurve(
                to: routeEnd(in: size, variant: 2),
                control1: CGPoint(x: w * 0.68, y: h * 0.38),
                control2: CGPoint(x: w * 0.60, y: h * 0.22)
            )
        default:
            path.move(to: routeStart(in: size, variant: 0))
            path.addCurve(
                to: CGPoint(x: w * 0.50, y: h * 0.48),
                control1: CGPoint(x: w * 0.42, y: h * 0.78),
                control2: CGPoint(x: w * 0.36, y: h * 0.52)
            )
            path.addCurve(
                to: routeEnd(in: size, variant: 0),
                control1: CGPoint(x: w * 0.66, y: h * 0.44),
                control2: CGPoint(x: w * 0.58, y: h * 0.24)
            )
        }
        return path
    }
}

// MARK: - 屏 1：玻璃舷窗里的街区 + 环绕玻璃胶囊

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
                .rotationEffect(.degrees(-6))
                .offset(x: -102, y: float ? -100 : -92)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "bicycle", text: "2.4 km", colorScheme: colorScheme)
                .rotationEffect(.degrees(3))
                .offset(x: 102, y: float ? -44 : -52)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "figure.run", text: "30′", colorScheme: colorScheme)
                .rotationEffect(.degrees(-3))
                .offset(x: 96, y: float ? 76 : 68)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

            GlassChip(icon: "sparkles", text: nil, colorScheme: colorScheme)
                .rotationEffect(.degrees(6))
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
                    color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16),
                    radius: 24,
                    x: 0,
                    y: 14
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
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.16), radius: 12, y: 6)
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
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.2), radius: 26, x: 0, y: 18)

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
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            Circle().fill(.ultraThinMaterial)
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: reduceMotion)) { timeline in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.1), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: 0.72)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90 - time.truncatingRemainder(dividingBy: 8) * 6))
                }
                .padding(9)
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
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 14, x: 0, y: 7)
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
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 22, y: 12)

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
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [.white.opacity(0.42), .white.opacity(0.08)]
                            : [.white.opacity(0.95), Color.accentColor.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        }
        .shadow(
            color: colorScheme == .dark
                ? Color.black.opacity(0.5)
                : Color(red: 0.04, green: 0.16, blue: 0.34).opacity(0.16),
            radius: 22,
            x: 0,
            y: 12
        )
    }
}
