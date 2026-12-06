import SwiftUI

struct ContentView: View {
    let provider: MapProvider
    let changeProvider: (MapProvider) -> Void
    /// 最低高度：选点页露出搜索框和最近使用。
    private static let peekDetent = PresentationDetent.height(200)
    /// 运动设置的面板高度：地图露出上半屏，能看到浅绿圈。
    private static let settingsDetent = PresentationDetent.fraction(0.70)
    /// 各页共用同一组档位，切换页面时高度保持不变。
    private static let sheetDetents: Set<PresentationDetent> = [peekDetent, .medium, settingsDetent, .large]
    nonisolated private static let mapSpace = "map"

    @State private var model: PlannerModel
    @State private var location = LocationService()
    @State private var navigation: NavigationController
    /// 选点页地图最近一次停下时的中心（大头针所在位置）。
    @State private var mapCenter: Coordinate?
    /// 选点页的镜头目标：首次定位到当前位置，从路线页返回时回到终点。
    @State private var centerTarget: Coordinate?
    @State private var isWideLayout = false
    @AppStorage private var hasConsent: Bool
    @State private var showingConsent = false
    @State private var acceptedConsent = false
    /// 同意地图服务之前点下的地点：同意并拿到位置后接着进运动设置。
    @State private var pendingPlace: Place?
    @State private var showingInfo = false
    @FocusState private var isDestinationFocused: Bool
    /// 从哪条路线出发；结束时用它的终点名判断是否绕圈。
    @State private var activeContext: NavigationContext?
    /// 结束或到达后的小结；显示期间不弹选点面板。
    @State private var summary: WorkoutSummary?

    @State private var sheetDetent: PresentationDetent = .medium
    @State private var sheetHeight: CGFloat = 0
    @State private var mapHeight: CGFloat = 0
    /// 屏幕顶部安全区高度（状态栏）：顶部渐隐遮罩 = 它 + 16。
    @State private var topSafeInset: CGFloat = 0
    @State private var navigationCardBottom: CGFloat = 0
    @State private var navigationControlsTop: CGFloat = 0
    @State private var isFollowingUser = true
    /// 浅绿圈顶端在地图上的位置：「30 分钟能跑到」标签贴在这里。
    @State private var reachTop: CGPoint?
    /// 小屏放不下运动设置：面板改用 .large。
    @State private var settingsNeedsLargeDetent = false
    @State private var recenterRequest = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(provider: MapProvider = .personal, changeProvider: @escaping (MapProvider) -> Void = { _ in }) {
        self.provider = provider
        self.changeProvider = changeProvider
        _hasConsent = AppStorage(wrappedValue: false, provider.consentKey)
        _model = State(initialValue: provider.makeModel())
        _navigation = State(initialValue: NavigationController(rerouter: { request in
            try await provider.makePlanner().plan(request).recommended
        }))
    }

    private var origin: Coordinate? { model.origin }
    private var isPickingDestination: Bool { model.page == .picker && !navigation.isActive }
    private var mapOrigin: Coordinate? {
        if isPickingDestination { return nil }
        return navigation.origin ?? (model.plan == nil ? origin : model.planOrigin)
    }
    private var mapDestination: Coordinate? {
        if isPickingDestination || model.isAwaitingOrigin { return nil }
        return navigation.destination?.coordinate
            ?? (model.plan == nil ? model.selectedPlace?.coordinate : model.planDestination?.coordinate)
    }
    private var mapRoutes: [RouteCandidate] {
        if let route = navigation.route { return [route] }
        if isPickingDestination { return [] }
        // 时长被调成直达：地图只画这一条直达路线。
        if model.isDurationAdjusted, let plan = model.plan { return [plan.recommended] }
        return model.plan?.routes ?? []
    }
    private var mapSelectedRouteID: UUID? {
        navigation.route?.id ?? model.selectedRoute?.id
    }
    /// 运动设置里的浅绿圈：以起点为圆心、这段时间能跑/骑到的距离为半径。拖动时长时不画（v25 §2）。
    private var mapReach: ReachCircle? {
        guard model.page == .settings, !navigation.isActive, !model.isAdjustingDuration, let origin else { return nil }
        return ReachCircle(center: origin, radiusMeters: model.reachMeters)
    }

    private var isPlannerSheetPresented: Bool {
        hasConsent && !isWideLayout && !navigation.isActive && summary == nil
    }
    /// 路线页把规划错误显示在列表里，不弹窗。
    private var modelAlertMessage: String? { model.page == .route ? nil : model.errorMessage }
    private var hasError: Bool {
        modelAlertMessage != nil || location.errorMessage != nil || navigation.errorMessage != nil
    }

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    /// Enter and leave along the same edge; cross-fade only under Reduce Motion.
    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    var body: some View {
        Group {
            if isWideLayout {
                wideLayout
            } else {
                compactLayout
            }
        }
        // 720pt is the minimum useful side-by-side width: 360pt map + 360pt form.
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= 720
        } action: { isWideLayout = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topSafeInset = $0 }
        // 打开就是地图：同意过才请求定位；首次启动就弹地图服务说明卡（用户拍板）。
        .task {
            if hasConsent {
                location.request()
            } else {
                showingConsent = true
            }
        }
        .onChange(of: hasConsent, initial: true) { _, consent in
            model.isMapServiceAllowed = consent
        }
        .onChange(of: location.state, initial: true) { _, state in
            model.locationState = state
            continuePendingPlace()
        }
        // 第一次拿到位置：镜头移到用户（约 1 公里见方），大头针跟着。
        .onChange(of: origin, initial: true) { old, origin in
            guard let origin, old == nil || centerTarget == nil else { return }
            centerTarget = origin
        }
        .onChange(of: model.page) { _, page in
            switch page {
            case .settings:
                sheetDetent = settingsNeedsLargeDetent ? .large : Self.settingsDetent
            case .route:
                sheetDetent = .medium
            case .picker:
                break
            }
        }
        .onChange(of: sheetDetent) { old, new in
            // 在运动设置里把面板往下拖 = 回到选点页重选（并取消选中）。
            guard model.page == .settings else { return }
            let settings = settingsNeedsLargeDetent ? PresentationDetent.large : Self.settingsDetent
            guard old == settings, new != settings, new != .large else { return }
            closeRoutePage()
        }
        // 同意状态同步到模型后，用保留的搜索词重新执行。
        .task(id: SearchKey(query: model.destinationQuery, hasConsent: hasConsent && model.isMapServiceAllowed)) {
            guard hasConsent else { return }
            await model.search()
        }
        .onChange(of: navigation.isActive) { _, isActive in
            if isActive { isFollowingUser = true }
        }
        // 到达终点（绕圈回到起点 30 米内）：自动进入小结。
        .onChange(of: navigation.state) { _, state in
            if state == .arrived { finishNavigation(arrived: true) }
        }
        .sensoryFeedback(.success, trigger: model.plan?.recommendedRouteID) { _, id in id != nil }
        .sensoryFeedback(.selection, trigger: model.selectedPlace)
        .sensoryFeedback(.error, trigger: hasError) { _, isShowing in isShowing }
        .sensoryFeedback(trigger: navigation.state) { old, new in
            (old, new) == (.idle, .navigating) ? .start : nil
        }
        // 定时往返提醒「该往回走了」：.impact(.medium) + .success 只来一次（v25 §6）。
        .sensoryFeedback(.impact(weight: .medium), trigger: navigation.hasRemindedReturn) { _, reminder in reminder }
        .sensoryFeedback(.success, trigger: navigation.hasRemindedReturn) { _, reminder in reminder }
        // 到达 → 小结时 .success；长按结束的 .impact(.medium) 在「结束」按钮里。
        .sensoryFeedback(.success, trigger: summary?.id) { _, _ in summary?.endedEarly == false }
        .sheet(isPresented: $showingConsent, onDismiss: finishConsent) {
            ConsentCard(provider: provider, agree: agree, decline: { showingConsent = false }, changeProvider: changeProvider)
                .presentationDetents([.height(440)])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled)
        }
        .sheet(isPresented: $showingInfo) {
            InfoSheet(provider: provider, changeProvider: changeProvider)
        }
        .overlay {
            if let summary {
                SummaryView(summary: summary) { finishSummary() }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.2 : 0.3), value: summary)
        // While the planner sheet is up, the sheet hosts this alert instead.
        .modifier(ErrorAlert(isPresented: hasError && !isPlannerSheetPresented, message: errorText, dismiss: clearErrors))
    }

    // MARK: - Layouts

    /// iPhone portrait: the picker sits on a plain background before consent.
    /// Afterwards the planner floats over the map in a resizable sheet.
    private var compactLayout: some View {
        Group {
            if hasConsent {
                mapLayer
            } else {
                noMapBackground
            }
        }
            .overlay(alignment: .bottom) {
                if !hasConsent { preConsentPanel }
            }
            .sheet(isPresented: Binding(
                get: { isPlannerSheetPresented },
                set: { presented in
                    // 在运动设置里下滑关闭面板 = 回到选点页。
                    if !presented, model.page == .settings { model.closeRoutePage() }
                }
            )) {
                plannerSheet
            }
    }

    /// Landscape and wide windows: map and form side by side.
    private var wideLayout: some View {
        HStack(spacing: 0) {
            if hasConsent {
                mapLayer
                    .frame(minWidth: 360, maxWidth: .infinity)
            } else {
                noMapBackground
                    .frame(minWidth: 360, maxWidth: .infinity)
            }

            if !navigation.isActive, summary == nil {
                // 侧栏有自己的导航栈，选点、运动设置、路线依次切换。
                NavigationStack {
                    panel
                        .navigationBarTitleDisplayMode(.inline)
                }
                .frame(minWidth: 360, maxWidth: 480)
                .transition(slide(from: .trailing))
            }
        }
        .animation(motion, value: navigation.isActive)
    }

    /// 选点页、运动设置或路线页的内容；在 sheet 与宽屏侧栏中共用。
    @ViewBuilder
    private var panel: some View {
        switch model.page {
        case .route:
            RoutePageView(
                model: model,
                isWideLayout: isWideLayout,
                depart: depart(on:),
                back: { withAnimation(motion) { model.backToSettings() } },
                changeStart: closeRoutePage
            )
            .toolbar(.hidden, for: .navigationBar)
        case .settings:
            SportSettingsView(
                model: model,
                isWideLayout: isWideLayout,
                close: closeRoutePage,
                // 只有「好」能进路线页；定时往返由「好」直接进导航。
                confirm: confirmSettings,
                // 拨转盘或按 −/＋ 期间暂停可达圈呼吸（v25 §4）。
                onAdjustingChange: { model.isAdjustingDuration = $0 }
            )
            .toolbar(.hidden, for: .navigationBar)
        case .picker:
            DestinationPickerView(
                model: model,
                isDestinationFocused: $isDestinationFocused,
                isWideLayout: isWideLayout,
                choose: chooseDestination,
                submitSearch: requestMapConsent,
                showMapConsent: requestMapConsent,
                showPrivacy: { showingInfo = true },
                quickStart: { withAnimation(motion) { quickStart() } },
                chooseMode: { mode in withAnimation(motion) { chooseMode(mode) } },
                showsV25Entries: hasConsent
            )
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var plannerSheet: some View {
        panel
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
            .presentationDetents(Self.sheetDetents, selection: $sheetDetent)
            .presentationBackgroundInteraction(.enabled(upThrough: Self.settingsDetent))
            .presentationBackground(Color.panelBackground)
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(true)
            // Hint toward the outcome: reveal the map when there is something new on it.
            .onChange(of: model.plan?.recommendedRouteID) { _, id in
                if id != nil, sheetDetent == .large { sheetDetent = .medium }
            }
            .onChange(of: isDestinationFocused) { _, focused in
                if focused { sheetDetent = .large }
            }
            .modifier(ErrorAlert(isPresented: hasError, message: errorText, dismiss: clearErrors))
    }

    /// 同意地图服务之前的面板：搜索框、未开启地图行和最近使用。
    /// 同意前占位面板：保持 v24 样子，不出快速开始条和模式胶囊。
    private var preConsentPanel: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color(.tertiaryLabel))
                .frame(width: 36, height: 5)
                .padding(.top, 6)
                .padding(.bottom, 8)
            DestinationPickerView(
                model: model,
                isDestinationFocused: $isDestinationFocused,
                isWideLayout: false,
                choose: chooseDestination,
                submitSearch: requestMapConsent,
                showMapConsent: requestMapConsent,
                showPrivacy: { showingInfo = true },
                showsV25Entries: false
            )
        }
        .frame(height: 360)
        .frame(maxWidth: .infinity)
        .background(Color.panelBackground, in: .rect(cornerRadius: 28))
        .clipShape(.rect(cornerRadius: 28))
        .ignoresSafeArea(edges: .bottom)
        .shadow(color: .black.opacity(0.12), radius: 12, y: -2)
    }

    /// 未同意地图服务时的背景：无地图，纯面板色（原型 v6「选点 · 未开启地图」）。
    private var noMapBackground: some View {
        Color.panelBackground
            .ignoresSafeArea(edges: isWideLayout ? [] : .all)
    }

    // MARK: - Map

    private var obscuredTop: CGFloat {
        navigation.isActive ? navigationCardBottom : 0
    }

    private var obscuredBottom: CGFloat {
        if navigation.isActive { return max(0, mapHeight - navigationControlsTop) }
        if !hasConsent { return 360 }
        return isPlannerSheetPresented ? sheetHeight : 0
    }

    private var mapLayer: some View {
        mapView
        .accessibilityLabel("路线地图")
        .accessibilityHint(isPickingDestination ? "拖动地图，把大头针移到终点" : "显示起点、终点和路线")
        .ignoresSafeArea(edges: isWideLayout ? [] : .all)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if navigation.isActive {
                    if navigation.isTimedTrip {
                        TimedNavigationCard(navigation: navigation, totalSeconds: activeContext?.targetDurationSeconds ?? 0)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.frame(in: .named(Self.mapSpace)).maxY
                            } action: { navigationCardBottom = $0 }
                            .transition(slide(from: .top))
                    } else {
                        NavigationCard(navigation: navigation)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.frame(in: .named(Self.mapSpace)).maxY
                            } action: { navigationCardBottom = $0 }
                            .transition(slide(from: .top))
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if navigation.isActive {
                NavigationControls(
                    navigation: navigation,
                    finish: finishNavigation,
                    isFollowingUser: $isFollowingUser,
                    recenterRequest: $recenterRequest
                )
                    .onGeometryChange(for: CGFloat.self) {
                        $0.frame(in: .named(Self.mapSpace)).minY
                    } action: { navigationControlsTop = $0 }
                    .transition(slide(from: .bottom))
            }
        }
        .overlay(alignment: .top) {
            // 状态栏下面一条渐隐遮罩：时间、电量不再压在地名上。
            if !navigation.isActive {
                LinearGradient(
                    colors: [Color.statusBarScrim, Color.statusBarScrim.opacity(0)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: topSafeInset + 16)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            // 运动设置：圈顶一句"30 分钟能跑到"，贴在浅绿圈顶端。
            if model.page == .settings, !navigation.isActive, let reachTop {
                Text("\(model.rememberedDuration) 分钟能\(model.activity == .running ? "跑" : "骑")到")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: .rect(cornerRadius: 12))
                    .fixedSize()
                    .position(x: reachTop.x, y: max(24, reachTop.y))
                    .animation(.easeOut(duration: 0.18), value: reachTop)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            mapHeight = $0
            // 小屏（如 iPhone SE）0.70 屏放不下运动设置：改用 .large。
            settingsNeedsLargeDetent = $0 > 0 && $0 < 700
        }
        .coordinateSpace(.named(Self.mapSpace))
        .animation(motion, value: navigation.isActive)
        .animation(motion, value: model.page)
    }

    @ViewBuilder private var mapView: some View {
        if provider == .amap {
            #if targetEnvironment(simulator)
            Text("高德地图 SDK 请使用 iPhone 真机运行。")
            #else
            AMapRouteMapView(
                routes: mapRoutes, selectedRouteID: mapSelectedRouteID,
                origin: mapOrigin, destination: mapDestination, reach: mapReach,
                showsUserLocation: hasConsent, onReachTopChange: { reachTop = $0 },
                showsCenterPin: isPickingDestination, centerTarget: centerTarget,
                followsUser: navigation.isActive, recenterRequest: recenterRequest,
                obscuredTop: obscuredTop, obscuredBottom: obscuredBottom, reduceMotion: reduceMotion,
                onCameraMove: { model.mapWillMove() },
                onCameraIdle: { center in mapCenter = center; model.mapDidStop(at: center) },
                onSelectRoute: selectRouteOnMap, onFollowChange: { isFollowingUser = $0 }
            )
            #endif
        } else {
            RouteMapView(
                routes: mapRoutes,
                selectedRouteID: mapSelectedRouteID,
                origin: mapOrigin,
                destination: mapDestination,
                reach: mapReach,
                showsUserLocation: hasConsent,
                onReachTopChange: { reachTop = $0 },
                showsCenterPin: isPickingDestination,
                centerTarget: centerTarget,
                followsUser: navigation.isActive,
                recenterRequest: recenterRequest,
                obscuredTop: obscuredTop,
                obscuredBottom: obscuredBottom,
                reduceMotion: reduceMotion,
                onCameraMove: { model.mapWillMove() },
                onCameraIdle: { center in
                    mapCenter = center
                    model.mapDidStop(at: center)
                },
                onSelectRoute: selectRouteOnMap,
                onFollowChange: { isFollowingUser = $0 }
            )
        }
    }

    // MARK: - Actions

    private var errorText: String {
        modelAlertMessage ?? location.errorMessage ?? navigation.errorMessage ?? "未知错误"
    }

    private func clearErrors() {
        model.errorMessage = nil
        location.clearError()
        navigation.clearError()
    }

    private func requestMapConsent() {
        guard !hasConsent else { return }
        isDestinationFocused = false
        showingConsent = true
    }

    private func agree() {
        acceptedConsent = true
        showingConsent = false
    }

    /// 先收起同意卡，再恢复地图和选点面板，并请求系统定位授权。
    private func finishConsent() {
        guard acceptedConsent else {
            pendingPlace = nil
            return
        }
        acceptedConsent = false
        hasConsent = true
        location.request()
        continuePendingPlace()
    }

    /// 同意后、精确位置到达时，接着把之前点下的地点送进运动设置。
    private func continuePendingPlace() {
        guard hasConsent, let place = pendingPlace else { return }
        guard model.canChooseDestination else {
            if model.locationPrompt != nil { pendingPlace = nil }
            return
        }
        pendingPlace = nil
        choose(place)
    }

    private func depart(on route: RouteCandidate) {
        guard let context = model.navigationContext(for: route) else { return }
        model.selectRoute(route)
        activeContext = context
        model.recordRecent(context.destination)
        navigation.start(context: context, currentLocation: origin)
    }

    private func chooseDestination(_ place: Place) {
        if !hasConsent {
            pendingPlace = place
            requestMapConsent()
            return
        }
        guard model.canChooseDestination else {
            pendingPlace = place
            return
        }
        choose(place)
    }

    private func choose(_ place: Place) {
        isDestinationFocused = false
        // 搜索时升到了全高：收起键盘后回到中等高度，露出地图上的终点；其余高度保持不变。
        if sheetDetent == .large { sheetDetent = .medium }
        withAnimation(motion) { model.choose(place) }
    }

    /// 关闭运动设置：回到选点页并取消选中，地图停在刚才的地点，搜索词保留。
    private func closeRoutePage() {
        if let place = model.selectedPlace?.coordinate { centerTarget = place }
        withAnimation(motion) { model.closeRoutePage() }
    }

    /// 运动设置里点「好」：定时往返直接进导航；其余进路线页算路。
    private func confirmSettings() {
        if model.isTimedSettings {
            withAnimation(motion) {
                model.confirmTimedSettings()
                startTimedNavigation()
            }
        } else {
            withAnimation(motion) { model.confirmSettings() }
        }
    }

    /// 快速开始（v25 §1）：定时往返直接进导航，其余进路线页算路。
    private func quickStart() {
        guard model.lastDeparture != nil else { return }
        model.quickStart()
        if model.isTimedSettings, model.lastDeparture?.mode == .timedTrip {
            startTimedNavigation()
        }
    }

    /// 选点页模式胶囊：绕圈 / 定时往返不经过选点直接弹设置；去某地只切模式。
    private func chooseMode(_ mode: PlannerMode) {
        switch mode {
        case .destination:
            model.setMode(mode)
        case .loop:
            model.chooseLoopDirectly()
        case .timedTrip:
            model.chooseTimedTripDirectly()
        }
    }

    /// 定时往返（v25 §6）：无路线页直接进导航。地图不画路线，顶部换计时卡。
    private func startTimedNavigation() {
        guard let origin = model.origin, model.isTimedSettings else { return }
        let minutes = model.durationMinutes
        let context = NavigationContext(
            route: RouteCandidate(
                distanceMeters: 0,
                durationSeconds: TimeInterval(minutes * 60),
                coordinates: [origin, origin]
            ),
            origin: origin,
            destination: Place.pin(at: origin, name: "定时往返", subtitle: "不选终点 · 到时间提醒往回走"),
            activity: model.activity,
            pace: model.pace,
            targetDurationSeconds: TimeInterval(minutes * 60),
            isTimedTrip: true
        )
        activeContext = context
        navigation.start(context: context, currentLocation: origin)
    }

    private func selectRouteOnMap(_ id: UUID) {
        guard !navigation.isActive,
              let route = model.plan?.routes.first(where: { $0.id == id }) else { return }
        model.selectRoute(route)
    }

    /// 结束或到达：先记下小结（导航停止会清空这些状态），再停导航并显示小结。
    private func finishNavigation() { finishNavigation(arrived: false) }

    private func finishNavigation(arrived: Bool) {
        guard navigation.isActive else { return }
        if let context = activeContext {
            let route = context.route
            // 实际走过的距离（定位累加），不是「路线长 − 剩余」：绕圈刚出发时剩余可能被算成 0。
            let travelled = navigation.travelledDistance
            let isLoop = context.destination.canBeLoop
                && RoutePlanner.isLoop(origin: context.origin, destination: context.destination.coordinate)
            summary = WorkoutSummary(
                activity: context.activity,
                targetMinutes: Int((context.targetDurationSeconds / 60).rounded()),
                elapsedSeconds: navigation.elapsedTime(),
                travelledMeters: travelled,
                coordinates: route.coordinates,
                destinationName: isLoop ? nil : context.destination.name,
                endedEarly: !arrived,
                isTimedTrip: context.isTimedTrip,
                targetPaceSecondsPerKilometer: context.targetPaceSecondsPerKilometer,
                endedAt: .now
            )
        }
        navigation.stop()
    }

    /// 小结点"完成"：收起小结，回到选点页并清空已选地点，地图停在刚才的终点。
    private func finishSummary() {
        summary = nil
        activeContext = nil
        // 小结之后回到选点页：大头针回到用户现在的位置（不是刚才的终点）。
        withAnimation(motion) { model.closeRoutePage() }
        if let origin { centerTarget = origin } else if let mapCenter { centerTarget = mapCenter }
    }
}

private struct SearchKey: Equatable {
    let query: String
    let hasConsent: Bool
}

/// 首次同意卡：一句标题、一句说明、完整说明入口，"同意并继续"之后紧接着弹系统定位权限。
private struct ConsentCard: View {
    let provider: MapProvider
    let agree: () -> Void
    let decline: () -> Void
    let changeProvider: (MapProvider) -> Void
    @State private var showingInfo = false

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "location.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 60, height: 60)
                .background(Color.accentSoft, in: .circle)
                .padding(.top, 22)
                .accessibilityHidden(true)
            Text("规划路线要用到你的位置")
                .font(.title2.weight(.bold))
                .padding(.top, 12)
            Text("你的位置和要去的地方会发给地图服务，只用来找地点和算路线。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 8)
            Button("查看完整说明") { showingInfo = true }
                .font(.subheadline)
                .padding(.top, 6)
            Spacer(minLength: 12)
            Button(action: agree) {
                Text("同意并继续")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            Button("暂不") { decline() }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 10)
                .padding(.bottom, 4)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("使用\(provider.title)说明")
        .sheet(isPresented: $showingInfo) {
            InfoSheet(provider: provider, changeProvider: changeProvider)
        }
    }
}

/// 完整说明：服务全文、高德的隐私政策链接，以及地图方案切换。
private struct InfoSheet: View {
    let provider: MapProvider
    let changeProvider: (MapProvider) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("地图与地点服务") {
                    Text(provider.consentMessage)
                        .font(.callout)
                    if provider == .amap, let url = URL(string: "https://lbs.amap.com/pages/privacy/") {
                        Link("高德地图开放平台隐私政策", destination: url)
                    }
                }
                Section {
                    Picker("地图方案", selection: Binding(get: { provider }, set: { changeProvider($0) })) {
                        ForEach(MapProvider.allCases) { option in
                            Text(option.title).tag(option)
                                .disabled(!option.isSupported)
                        }
                    }
                } footer: {
                    Text("个人版备用使用 OpenFreeMap、Apple 地图和 Valhalla，公共服务没有可用性保证。")
                }
            }
            .navigationTitle("使用说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One error alert, attachable to whichever view is currently frontmost.
private struct ErrorAlert: ViewModifier {
    let isPresented: Bool
    let message: String
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        content.alert("提示", isPresented: Binding(get: { isPresented }, set: { if !$0 { dismiss() } })) {
            Button("好", action: dismiss)
        } message: {
            Text(message)
        }
    }
}

#Preview { ContentView() }

extension Animation {
    /// 默认临界阻尼；用户开启"减弱动态效果"时改为短暂的淡入淡出。
    static func standard(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.35)
    }
}

/// 加载中的一行：转圈与说明文字。选点页与路线页共用。
struct LoadingRow: View {
    let text: String

    var body: some View {
        HStack {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }
}

/// 主按钮：高 54 全宽，主色底，onTint 18pt semibold，全圆。不可点时不透明度 0.35。
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Color.onAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.accentColor, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
    }
}
