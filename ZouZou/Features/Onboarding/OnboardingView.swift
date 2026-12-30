import CoreLocation
import Observation
import SwiftUI
import UserNotifications

/// 首次启动三屏引导：创作初衷 → 规划走（定位）→ 自由走（通知）。
/// 纯 SwiftUI 原生绘制动态街区、3D 透视手机与 Liquid Glass 横幅通知，
/// 彻底替换旧版不透明暖白底静态 PNG，完整适配 Light / Dark 双模式。
struct OnboardingView: View {
    /// 根视图持有的引导完成标记：第三屏主按钮置位后，根视图切到主界面。
    let onboarding: OnboardingState

    @State private var page = 0
    @State private var isMovingForward = true
    @State private var location = LocationService()
    @State private var notifications = UserNotificationScheduler()
    /// 定位被拒后提示去设置（硬阻拦，停本页）。
    @State private var showDeniedHint = false
    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page {
        static let intro = 0
        static let plan = 1
        static let free = 2
        static let count = 3
    }

    var body: some View {
        ZStack {
            // 全局统一氛围背景：浅色通透极光白，深色深邃蓝晕夜色
            OnboardingAtmosphereBackground(page: page, colorScheme: colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        pageContent(for: page)
                            .id(page)
                            .transition(pageTransition)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
                .defaultScrollAnchor(.center, for: .alignment)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar
        }
        // 定位被拒：硬阻拦停本页，提示去设置。
        .alert(localized("onboarding.location.required", "需要开启定位"), isPresented: $showDeniedHint) {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Text(localized("onboarding.location.settings", "去设置"))
            }
            Button(role: .cancel) {} label: {
                Text(localized("onboarding.location.cancel", "以后再说"))
            }
        } message: {
            Text(localized("onboarding.location.message", "定位是规划路线的前提。请到系统设置里允许走走访问位置，才能继续。"))
        }
        .onChange(of: location.authorizationStatus) { _, status in
            // 用户在设置里重新授权后，才放行到下一屏。
            deniedAwareAdvance(status: status)
        }
    }

    // MARK: - 顶部锚点栏（品牌微标 + 3 段胶囊进度）

    private var topBar: some View {
        HStack(alignment: .center) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .overlay(
                        Circle()
                            .stroke(Color.accentColor.opacity(0.28), lineWidth: 4)
                    )
                Text(localized("onboarding.intro.label", "走走"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(0..<Page.count, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(index == page ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        .frame(width: index == page ? 24 : 7, height: 6)
                        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8), value: page)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(page + 1) / \(Page.count)")
        }
    }

    // MARK: - 单屏内容（海报级排版 + 破框动态 Hero）

    @ViewBuilder
    private func pageContent(for currentPage: Int) -> some View {
        VStack(spacing: 0) {
            // 顶部关键词椭圆描边圈注（致敬参考图的海报符号化焦点）
            topTagBadge
                .padding(.top, 14)
                .padding(.bottom, 12)

            // 超大紧字距海报主标题
            Text(title)
                .font(dynamicTypeSize.isAccessibilitySize ? .largeTitle.bold() : .system(size: 38, weight: .bold))
                .tracking(-0.8)
                .lineSpacing(2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 4)

            // 标题下方流动虚线轨迹，无缝缝合文字与视觉主体
            FlowingDashDivider(page: currentPage)
                .frame(height: 28)
                .padding(.top, 6)
                .padding(.bottom, 6)

            // 三屏各自的破框 Hero 视觉主体
            heroArtwork(for: currentPage)
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 210 : 320)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(illustrationLabel)
                .padding(.bottom, 18)

            // 简洁正文说明
            Text(bodyText)
                .font(.body)
                .foregroundStyle(Color(.secondaryLabel))
                .lineSpacing(6)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
    }

    private var topTagBadge: some View {
        Text(topLabel)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.accentColor.opacity(colorScheme == .dark ? 0.55 : 0.45), lineWidth: 1.2)
            )
            .rotationEffect(.degrees(page == Page.plan ? -2.5 : (page == Page.free ? 2 : -1.5)))
    }

    @ViewBuilder
    private func heroArtwork(for currentPage: Int) -> some View {
        switch currentPage {
        case Page.plan:
            PerspectivePhoneHero(colorScheme: colorScheme, reduceMotion: reduceMotion)
        case Page.free:
            GlassNotificationHero(colorScheme: colorScheme, reduceMotion: reduceMotion)
        default:
            StreetPortalHero(colorScheme: colorScheme, reduceMotion: reduceMotion)
        }
    }

    // MARK: - 底部胶囊主按钮

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [
                    Color(.systemBackground).opacity(0),
                    Color(.systemBackground).opacity(0.92),
                    Color(.systemBackground),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 22)
            .allowsHitTesting(false)

            Button(action: primaryAction) {
                HStack(spacing: 8) {
                    Text(primaryButtonTitle)
                        .font(.body.weight(.semibold))
                    Image(systemName: primaryButtonIcon)
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.accentColor,
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.88 : 0.94),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.accentColor.opacity(colorScheme == .dark ? 0.42 : 0.28), radius: 16, x: 0, y: 8)
            }
            .buttonStyle(OnboardingPressScaleStyle())
            .accessibilityIdentifier("onboarding-primary")
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color(.systemBackground))
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let insertionEdge: Edge = isMovingForward ? .trailing : .leading
        let removalEdge: Edge = isMovingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity).combined(with: .scale(scale: 0.97)),
            removal: .move(edge: removalEdge).combined(with: .opacity).combined(with: .scale(scale: 0.97))
        )
    }

    // MARK: - 文案（沿用 Onboarding.xcstrings 多语言）

    private func localized(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        language.string(key, defaultValue: defaultValue, table: "Onboarding")
    }

    private var topLabel: String {
        switch page {
        case Page.plan: localized("onboarding.plan.label", "规划走")
        case Page.free: localized("onboarding.free.label", "自由走")
        default: localized("onboarding.intro.label", "走走")
        }
    }

    private var title: String {
        switch page {
        case Page.plan: localized("onboarding.plan.title", "按你有的时间，规划一条路线。")
        case Page.free: localized("onboarding.free.title", "随便走，该回去时提醒你。")
        default: localized("onboarding.intro.title", "出去走走吧。")
        }
    }

    private var bodyText: String {
        switch page {
        case Page.plan:
            localized("onboarding.plan.body", "想散步、跑步或骑车？选好方式和时长，走走帮你规划路线。开启定位后，可以从当前位置出发。")
        case Page.free:
            localized("onboarding.free.body", "设好最晚返回时间，走走会随你的位置更新返程估算。开启通知，锁屏时也能收到返程提醒。")
        default:
            localized(
                "onboarding.intro.body",
                "下班骑回家只要 15 分钟，可有时，我们还想在路上多待一会儿。午休想出去透口气，又怕来不及回来。——我们做了走走，想让忙碌的一天里，也能腾出一点时间，到外面转一圈。"
            )
        }
    }

    private var illustrationLabel: String {
        switch page {
        case Page.plan: localized("onboarding.plan.illustration", "街角的出发点，带一条规划的路线")
        case Page.free: localized("onboarding.free.illustration", "手机收到返程提醒")
        default: localized("onboarding.intro.illustration", "街区的散步路线")
        }
    }

    private var primaryButtonTitle: String {
        switch page {
        case Page.plan: localized("onboarding.plan.action", "开启定位")
        case Page.free: localized("onboarding.free.action", "开启返程提醒")
        default: localized("onboarding.intro.action", "开始")
        }
    }

    private var primaryButtonIcon: String {
        switch page {
        case Page.plan: "location.fill"
        case Page.free: "bell.badge.fill"
        default: "arrow.right"
        }
    }

    // MARK: - 动作

    /// 主按钮动作：逐屏推进；触发定位 / 通知授权。
    private func primaryAction() {
        switch page {
        case Page.intro:
            advance(to: Page.plan)
        case Page.plan:
            requestLocation()
        case Page.free:
            requestNotificationThenFinish()
        default: break
        }
    }

    private func advance(to target: Int) {
        isMovingForward = target >= page
        withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.84)) {
            page = target
        }
    }

    /// 屏 2 开启定位：未决定就申请，通过放行到屏 3，被拒停本页提示设置。
    private func requestLocation() {
        switch location.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            advance(to: Page.free)
        case .denied, .restricted:
            showDeniedHint = true
        default:
            // 不弹系统弹窗的场景兜底：这里放权由系统弹窗处理，授权状态变化再放行。
            location.requestAuthorizationIfNeeded()
        }
    }

    /// 定位状态变化后：授权通过 → 屏 3；被拒 → 停本页提示。
    private func deniedAwareAdvance(status: CLAuthorizationStatus) {
        guard page == Page.plan else { return }
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            advance(to: Page.free)
        case .denied, .restricted:
            showDeniedHint = true
        default:
            break
        }
    }

    /// 屏 3 主按钮：先完成引导，再请求通知授权。
    /// 授权允许、拒绝或系统弹窗没出现，都离开引导；弹窗照常出现。
    private func requestNotificationThenFinish() {
        let scheduler = notifications
        onboarding.completeAndRequestNotifications { await scheduler.requestAuthorization() }
    }
}

// MARK: - 按钮微交互

private struct OnboardingPressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

// MARK: - 全局氛围光晕背景（双模式独立调校）

private struct OnboardingAtmosphereBackground: View {
    let page: Int
    let colorScheme: ColorScheme

    private var orbOffset: CGSize {
        switch page {
        case 1: CGSize(width: 70, height: -40)
        case 2: CGSize(width: -60, height: 20)
        default: CGSize(width: 0, height: -60)
        }
    }

    var body: some View {
        ZStack {
            Color(.systemBackground)

            // 主光晕：Light 模式通透柔蓝，Dark 模式深邃电光蓝
            RadialGradient(
                colors: [
                    Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.13),
                    Color.cyan.opacity(colorScheme == .dark ? 0.10 : 0.06),
                    Color.clear,
                ],
                center: .center,
                startRadius: 20,
                endRadius: 340
            )
            .frame(width: 680, height: 680)
            .offset(orbOffset)
            .animation(.easeInOut(duration: 0.7), value: page)

            // 次级微弱暖青色补光，增加景深层次
            RadialGradient(
                colors: [
                    Color.teal.opacity(colorScheme == .dark ? 0.12 : 0.07),
                    Color.clear,
                ],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 280
            )
        }
    }
}

// MARK: - 标题下方流动虚线轨迹

private struct FlowingDashDivider: View {
    let page: Int

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: w * 0.06, y: h * 0.65))
                    path.addCurve(
                        to: CGPoint(x: w * 0.94, y: h * 0.35),
                        control1: CGPoint(x: w * 0.36, y: h * 0.05),
                        control2: CGPoint(x: w * 0.64, y: h * 1.1)
                    )
                }
                .stroke(
                    Color.accentColor.opacity(0.42),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 6])
                )

                Image(systemName: page == 2 ? "bell.fill" : (page == 1 ? "location.north.fill" : "figure.walk"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .padding(4)
                    .background(Color(.systemBackground), in: Circle())
                    .offset(x: page == 0 ? -w * 0.18 : (page == 1 ? w * 0.08 : w * 0.22), y: page == 0 ? -4 : 0)
            }
        }
    }
}

// MARK: - 共享微缩街区地图画布（纯 SwiftUI 原生，零 PNG）

private struct MiniCityMapCanvas: View {
    let colorScheme: ColorScheme
    let routeProgress: CGFloat
    let variant: Int
    var showPulseDot: Bool = false
    var pulsePhase: Bool = false

    private var blockColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.045)
    }

    private var parkColor: Color {
        colorScheme == .dark ? Color.mint.opacity(0.14) : Color.mint.opacity(0.16)
    }

    private var roadColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.13) : Color.white.opacity(0.95)
    }

    private var waterColor: Color {
        colorScheme == .dark ? Color.accentColor.opacity(0.20) : Color.cyan.opacity(0.18)
    }

    var body: some View {
        ZStack {
            // 底色
            colorScheme == .dark
                ? Color(white: 0.10)
                : Color(red: 0.94, green: 0.96, blue: 0.98)

            // 街区、水域、绿地、道路网格
            Canvas { context, size in
                let w = size.width
                let h = size.height

                // 水域斜带
                var river = Path()
                river.move(to: CGPoint(x: -10, y: h * 0.72))
                river.addCurve(
                    to: CGPoint(x: w + 10, y: h * 0.56),
                    control1: CGPoint(x: w * 0.32, y: h * 0.85),
                    control2: CGPoint(x: w * 0.65, y: h * 0.42)
                )
                context.stroke(river, with: .color(waterColor), style: StrokeStyle(lineWidth: w * 0.11, lineCap: .round))

                // 公园绿地块
                let parkRect = CGRect(x: w * 0.08, y: h * 0.14, width: w * 0.30, height: h * 0.24)
                context.fill(Path(roundedRect: parkRect, cornerRadius: 12), with: .color(parkColor))

                let parkRect2 = CGRect(x: w * 0.64, y: h * 0.66, width: w * 0.26, height: h * 0.20)
                context.fill(Path(roundedRect: parkRect2, cornerRadius: 10), with: .color(parkColor))

                // 建筑街区色块
                let blocks: [CGRect] = [
                    CGRect(x: w * 0.46, y: h * 0.08, width: w * 0.22, height: h * 0.18),
                    CGRect(x: w * 0.74, y: h * 0.12, width: w * 0.18, height: h * 0.24),
                    CGRect(x: w * 0.10, y: h * 0.44, width: w * 0.26, height: h * 0.18),
                    CGRect(x: w * 0.44, y: h * 0.34, width: w * 0.24, height: h * 0.16),
                    CGRect(x: w * 0.20, y: h * 0.74, width: w * 0.32, height: h * 0.16),
                ]
                for rect in blocks {
                    context.fill(Path(roundedRect: rect, cornerRadius: 7), with: .color(blockColor))
                }

                // 主道路网格
                let roads: [(CGPoint, CGPoint, CGFloat)] = [
                    (CGPoint(x: 0, y: h * 0.30), CGPoint(x: w, y: h * 0.26), 6),
                    (CGPoint(x: 0, y: h * 0.60), CGPoint(x: w, y: h * 0.58), 5),
                    (CGPoint(x: w * 0.38, y: 0), CGPoint(x: w * 0.42, y: h), 6),
                    (CGPoint(x: w * 0.70, y: 0), CGPoint(x: w * 0.62, y: h), 5),
                ]
                for (start, end, width) in roads {
                    var road = Path()
                    road.move(to: start)
                    road.addLine(to: end)
                    context.stroke(road, with: .color(roadColor), style: StrokeStyle(lineWidth: width, lineCap: .round))
                }
            }

            // 蓝色主题规划路线（带柔光与绘制进度）
            GeometryReader { proxy in
                let path = routePath(in: proxy.size, variant: variant)
                ZStack {
                    // 路线外发光
                    path
                        .trim(from: 0, to: routeProgress)
                        .stroke(
                            Color.accentColor.opacity(colorScheme == .dark ? 0.45 : 0.26),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round)
                        )
                        .blur(radius: 4)

                    // 核心实线轨迹
                    path
                        .trim(from: 0, to: routeProgress)
                        .stroke(
                            Color.accentColor,
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
                        )

                    // 起点脉冲圆点
                    let start = routeStart(in: proxy.size, variant: variant)
                    if showPulseDot {
                        Circle()
                            .fill(Color.accentColor.opacity(pulsePhase ? 0.0 : 0.35))
                            .frame(width: pulsePhase ? 46 : 16, height: pulsePhase ? 46 : 16)
                            .position(start)
                    }

                    Circle()
                        .fill(.white)
                        .frame(width: 14, height: 14)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .overlay(
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 8, height: 8)
                        )
                        .position(start)

                    // 终点圆点
                    if routeProgress > 0.85 {
                        let end = routeEnd(in: proxy.size, variant: variant)
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(color: Color.accentColor.opacity(0.45), radius: 4)
                            .position(end)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            }
        }
    }

    private func routeStart(in size: CGSize, variant: Int) -> CGPoint {
        switch variant {
        case 1: CGPoint(x: size.width * 0.42, y: size.height * 0.66)
        case 2: CGPoint(x: size.width * 0.24, y: size.height * 0.78)
        default: CGPoint(x: size.width * 0.22, y: size.height * 0.76)
        }
    }

    private func routeEnd(in size: CGSize, variant: Int) -> CGPoint {
        switch variant {
        case 1: CGPoint(x: size.width * 0.64, y: size.height * 0.24)
        case 2: CGPoint(x: size.width * 0.74, y: size.height * 0.22)
        default: CGPoint(x: size.width * 0.78, y: size.height * 0.24)
        }
    }

    private func routePath(in size: CGSize, variant: Int) -> Path {
        let w = size.width
        let h = size.height
        var path = Path()
        switch variant {
        case 1:
            // 往返环线感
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
            // 自由漫游 S 型曲线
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
            // 悠闲散步绕行曲线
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

// MARK: - 屏 1：城市舷窗取景框 + 破框环绕标签（致敬参考图第 1 屏）

private struct StreetPortalHero: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var routeProgress: CGFloat = 0
    @State private var floatUp = false

    var body: some View {
        ZStack {
            // 后景大虚线环，建立空间扩展感
            Ellipse()
                .stroke(
                    Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.16),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 7])
                )
                .frame(width: 300, height: 220)
                .rotationEffect(.degrees(-8))

            // 中央竖向圆角椭圆「城市舷窗」
            ZStack {
                // 舷窗厚边框与景深阴影
                RoundedRectangle(cornerRadius: 108, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.15) : Color.white)
                    .frame(width: 212, height: 278)
                    .overlay(
                        RoundedRectangle(cornerRadius: 108, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: colorScheme == .dark
                                        ? [.white.opacity(0.28), .white.opacity(0.05)]
                                        : [.white, Color.black.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 2
                            )
                    )
                    .shadow(
                        color: colorScheme == .dark
                            ? Color.accentColor.opacity(0.26)
                            : Color(red: 0.05, green: 0.18, blue: 0.36).opacity(0.14),
                        radius: 28,
                        x: 0,
                        y: 16
                    )

                // 窗内动态微缩街区地图
                MiniCityMapCanvas(
                    colorScheme: colorScheme,
                    routeProgress: routeProgress,
                    variant: 0,
                    showPulseDot: true
                )
                .frame(width: 192, height: 258)
                .clipShape(RoundedRectangle(cornerRadius: 98, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 98, style: .continuous)
                        .strokeBorder(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.07), lineWidth: 1)
                )
            }

            // 破框环绕的四枚玻璃胶囊徽章
            FloatingGlassPill(icon: "figure.walk", text: "15′", colorScheme: colorScheme)
                .offset(x: -102, y: floatUp ? -78 : -68)

            FloatingGlassPill(icon: "bicycle", text: "2.4 km", colorScheme: colorScheme)
                .offset(x: 98, y: floatUp ? -46 : -36)

            FloatingGlassPill(icon: "figure.run", text: "30′", colorScheme: colorScheme)
                .offset(x: 92, y: floatUp ? 78 : 68)

            FloatingGlassPill(icon: "sparkles", text: nil, colorScheme: colorScheme)
                .offset(x: -96, y: floatUp ? 64 : 54)
        }
        .onAppear {
            if reduceMotion {
                routeProgress = 1
            } else {
                withAnimation(.easeInOut(duration: 1.35).delay(0.12)) {
                    routeProgress = 1
                }
                withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                    floatUp = true
                }
            }
        }
    }
}

// MARK: - 屏 2：3D 透视倾斜手机界面冲出画面（致敬参考图第 2 屏）

private struct PerspectivePhoneHero: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var routeProgress: CGFloat = 0
    @State private var pulse = false
    @State private var floatUp = false

    var body: some View {
        ZStack {
            // 底部光晕托底
            Ellipse()
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16))
                .frame(width: 240, height: 60)
                .blur(radius: 26)
                .offset(y: 112)

            // 3D 透视迷你 iPhone 机身
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.98))
                    .overlay(
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: colorScheme == .dark
                                        ? [.white.opacity(0.32), .white.opacity(0.08)]
                                        : [.black.opacity(0.16), .black.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 2
                            )
                    )
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.45 : 0.18),
                        radius: 28,
                        x: 0,
                        y: 18
                    )

                VStack(spacing: 0) {
                    // 迷你灵动岛
                    Capsule()
                        .fill(Color.black.opacity(colorScheme == .dark ? 0.85 : 0.88))
                        .frame(width: 58, height: 16)
                        .padding(.top, 11)
                        .padding(.bottom, 8)

                    // 屏幕内真实感地图与规划路线
                    ZStack(alignment: .bottom) {
                        MiniCityMapCanvas(
                            colorScheme: colorScheme,
                            routeProgress: routeProgress,
                            variant: 1,
                            showPulseDot: true,
                            pulsePhase: pulse
                        )

                        // 屏幕底部迷你路线摘要玻璃卡
                        HStack(spacing: 10) {
                            Image(systemName: "figure.walk")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(Color.accentColor, in: Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.75))
                                    .frame(width: 58, height: 6)
                                Capsule()
                                    .fill(Color.primary.opacity(0.28))
                                    .frame(width: 84, height: 5)
                            }
                            Spacer(minLength: 0)
                            Text("30′")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.2 : 0.65), lineWidth: 1)
                        )
                        .padding(10)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
            .frame(width: 214, height: 280)
            .rotation3DEffect(.degrees(18), axis: (x: 1, y: -0.18, z: 0), perspective: 0.55)
            .offset(y: 12)
            .mask(
                LinearGradient(
                    colors: [.black, .black, .black.opacity(0.92), .black.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 330)
            )

            // 手机顶部破框悬浮的定位针与时长胶囊
            HStack(spacing: 6) {
                Image(systemName: "location.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)
            .background(Color.accentColor, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1.5))
            .shadow(color: Color.accentColor.opacity(0.45), radius: 14, y: 8)
            .offset(x: -96, y: floatUp ? -86 : -76)

            FloatingGlassPill(icon: "clock.fill", text: "20–60′", colorScheme: colorScheme)
                .offset(x: 88, y: floatUp ? -96 : -86)
        }
        .onAppear {
            if reduceMotion {
                routeProgress = 1
            } else {
                withAnimation(.easeInOut(duration: 1.25).delay(0.1)) {
                    routeProgress = 1
                }
                withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                    pulse = true
                }
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                    floatUp = true
                }
            }
        }
    }
}

// MARK: - 屏 3：正视手机框 + 中央破框横穿磨砂玻璃通知卡（致敬参考图第 3 屏）

private struct GlassNotificationHero: View {
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    @State private var routeProgress: CGFloat = 0
    @State private var cardEntered = false

    var body: some View {
        ZStack {
            // 后景延展的虚线弧线
            Path { path in
                path.move(to: CGPoint(x: 12, y: 215))
                path.addCurve(
                    to: CGPoint(x: 332, y: 90),
                    control1: CGPoint(x: 110, y: 270),
                    control2: CGPoint(x: 240, y: 20)
                )
            }
            .stroke(
                Color.accentColor.opacity(colorScheme == .dark ? 0.35 : 0.25),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 7])
            )
            .frame(width: 344, height: 300)

            // 正视迷你 iPhone 机身（作为景深背景层）
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.13) : Color.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .strokeBorder(
                                colorScheme == .dark ? .white.opacity(0.22) : .black.opacity(0.12),
                                lineWidth: 2
                            )
                    )
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.42 : 0.12),
                        radius: 22,
                        y: 12
                    )

                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.black.opacity(0.86))
                        .frame(width: 54, height: 15)
                        .padding(.top, 11)
                        .padding(.bottom, 8)

                    MiniCityMapCanvas(
                        colorScheme: colorScheme,
                        routeProgress: routeProgress,
                        variant: 2,
                        showPulseDot: true
                    )
                    .blur(radius: 1.2)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
            .frame(width: 196, height: 276)

            // 视觉高潮：宽于手机、左右破框横穿的 Liquid Glass 返程提醒横幅
            HStack(spacing: 14) {
                Image(systemName: "bell.badge.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        LinearGradient(
                            colors: [Color.accentColor, Color.cyan.opacity(0.9)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Circle()
                    )
                    .shadow(color: Color.accentColor.opacity(0.4), radius: 10, y: 4)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center) {
                        Capsule()
                            .fill(Color.primary.opacity(0.78))
                            .frame(width: 86, height: 8)
                        Spacer()
                        Text("18:30")
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                    }

                    Capsule()
                        .fill(Color.primary.opacity(0.28))
                        .frame(width: 138, height: 6)

                    // 返程时间进度条
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.12))
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: proxy.size.width * (cardEntered ? 0.78 : 0.25))
                        }
                    }
                    .frame(height: 5)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .frame(maxWidth: 306)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [.white.opacity(0.38), .white.opacity(0.08)]
                                : [.white.opacity(0.95), Color.accentColor.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.5
                    )
            )
            .shadow(
                color: colorScheme == .dark
                    ? Color.black.opacity(0.55)
                    : Color(red: 0.04, green: 0.16, blue: 0.34).opacity(0.16),
                radius: 26,
                x: 0,
                y: 14
            )
            .scaleEffect(cardEntered ? 1 : 0.92)
            .offset(y: cardEntered ? 6 : 18)
        }
        .onAppear {
            if reduceMotion {
                routeProgress = 1
                cardEntered = true
            } else {
                withAnimation(.easeInOut(duration: 1.2).delay(0.08)) {
                    routeProgress = 1
                }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.78).delay(0.18)) {
                    cardEntered = true
                }
            }
        }
    }
}

// MARK: - 通用玻璃胶囊徽章

private struct FloatingGlassPill: View {
    let icon: String
    let text: String?
    let colorScheme: ColorScheme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
            if let text {
                Text(text)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, text == nil ? 10 : 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? .white.opacity(0.25) : .white.opacity(0.9),
                    lineWidth: 1
                )
        )
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10),
            radius: 10,
            x: 0,
            y: 5
        )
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

    /// 点第三屏主按钮即完成；通知、定位等权限结果都不参与。
    func complete() {
        isComplete = true
        defaults.set(true, forKey: Self.storageKey)
    }

    /// 第三屏主按钮：先完成引导，再请求通知授权。
    /// 授权允许、拒绝或系统弹窗没出现，完成标记都已落盘。
    @discardableResult
    func completeAndRequestNotifications(
        _ requestAuthorization: @escaping @MainActor () async -> Bool
    ) -> Task<Void, Never> {
        complete()
        return Task { _ = await requestAuthorization() }
    }
}
