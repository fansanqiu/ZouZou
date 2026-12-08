import SwiftUI
import MapKit
import CoreLocation

struct ContentView: View {
    /// 最低高度：选点页露出搜索框和最近使用。
    private static let peekDetent = PresentationDetent.height(200)
    /// 运动设置的常规面板高度。
    private static let settingsDetentFraction: CGFloat = 0.70
    private static let settingsDetent = PresentationDetent.fraction(settingsDetentFraction)
    /// 各页共用同一组档位，切换页面时高度保持不变。
    private static let sheetDetents: Set<PresentationDetent> = [peekDetent, .medium, settingsDetent, .large]
    nonisolated private static let mapSpace = "map"
    /// 点最近使用后，镜头先移到该地点再进运动设置的间隔。
    private static let recentChoiceLead: Duration = .milliseconds(350)

    @State private var model: PlannerModel
    @State private var location = LocationService()
    @State private var navigation: NavigationController
    /// 选点页地图最近一次停下时的中心（大头针所在位置）。
    @State private var mapCenter: Coordinate?
    /// 选点页的镜头目标：首次定位到当前位置，从路线页返回时回到终点。
    @State private var centerTarget: Coordinate?
    /// 每选一次搜索结果加一：地图据此把大头针移到 `centerTarget`，即使用户之前拖过地图。
    @State private var pickerFocusRequest = 0
    @State private var isWideLayout = false
    @AppStorage(MapKitConsent.key) private var hasConsent = false
    @State private var showingConsent = false
    @State private var acceptedConsent = false
    /// 同意地图服务之前点下的地点：同意并拿到位置后接着进运动设置。
    @State private var pendingPlace: Place?
    @State private var showingInfo = false
    /// 首页在 planner sheet 里时，根视图已经呈现了 sheet，再从根视图弹「使用说明」会被系统忽略；
    /// 这种情况改由 sheet 自己呈现（和 ErrorAlert 的做法一致）。
    @State private var showingInfoFromSheet = false
    /// 用户中心：和「使用说明」一样，面板在 sheet 里时从面板弹，否则从根视图弹。
    @State private var showingUserCenter = false
    @State private var showingUserCenterFromSheet = false
    @FocusState private var isDestinationFocused: Bool
    /// 从哪条路线出发；结束时用它的终点名判断是否绕圈。
    @State private var activeContext: NavigationContext?
    /// 结束或到达后的小结；显示期间不弹选点面板。
    @State private var endCard: EndCardSession?
    /// 文案抽取的历史：只在本次运行里保存，不重复最近几条。
    @State private var endCardPicker = EndCardPicker()
    /// 导航面板分段：显示地图 / 隐藏地图。隐藏地图整屏盖住地图，只继续计时。
    @State private var navigationMapMode: NavigationPanelMode = .showsMap
    /// 隐藏地图到点提醒：通知排定 / 取消与权限说明卡。
    @State private var reminder: HiddenMapReminderCoordinator

    @State private var sheetDetent: PresentationDetent = .medium
    @State private var sheetHeight: CGFloat = 0
    @State private var mapHeight: CGFloat = 0
    /// 屏幕顶部安全区高度（状态栏）：顶部渐隐遮罩 = 它 + 16。
    @State private var topSafeInset: CGFloat = 0
    /// 屏幕底部安全区高度（Home 指示条）：导航面板距它 4。
    @State private var bottomSafeInset: CGFloat = 0
    @State private var navigationCardBottom: CGFloat = 0
    @State private var navigationControlsTop: CGFloat = 0
    /// 导航地图镜头：跟随 / 总览 / 手动；手动停手 8 秒回到跟随。
    @State private var navigationCamera = NavigationCameraMachine()
    /// 每次在导航地图上松手递增：重新开始数 8 秒。
    @State private var navigationGestureEnds = 0
    @State private var durationPreEditDetent: PresentationDetent?
    /// 小屏放不下运动设置：面板改用 .large。
    @State private var settingsNeedsLargeDetent = false
    @State private var plannerViewport: PlannerMapViewport?
    @State private var plannerLocation = PlannerLocationRequest()
    @State private var plannerLocationTask: Task<Void, Never>?
    @State private var plannerLocationError: PlannerLocationError?
    /// 上一次回到当前位置失败了（权限被拒或定位关闭）：按钮变淡但仍可再点一次。
    @State private var plannerLocationFailed = false
    /// 地图停稳时蓝点是否偏离大头针、比例尺是否偏离默认；还没报上来时按位置偏处理，按钮先露出来。
    @State private var recenterNeed = RecenterNeed(positionOff: true, scaleOff: false)
    /// 本轮已点「回到原位」几次；手动动地图、按钮隐藏或失败时归零。
    @State private var recenterTaps = 0
    @State private var scaleResetRequest = 0
    @State private var didClaimInitialCamera = false
    /// 点一条最近使用后等镜头先动的那一拍；连点只算后一次。
    @State private var recentChoiceTask: Task<Void, Never>?
    /// 点「开始」到进导航之间的过场；进了导航、过了 2.5 秒兜底、取消或失败后为 nil。
    @State private var startTransition: StartTransition?
    /// 波纹起点：「开始」按钮中心（全局坐标）。
    @State private var startTransitionTouch: CGPoint?
    /// 过场已经把整屏盖住（波纹扩满 / 模糊成形）：到这一步才撤面板、清候选路线。
    @State private var startTransitionCovered = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        _model = State(initialValue: MapKitConsent.makeModel())
        _navigation = State(initialValue: NavigationController(rerouter: { request in
            try await RoutePlanner().plan(request).recommended
        }))
        _reminder = State(initialValue: HiddenMapReminderCoordinator(
            scheduler: UserNotificationScheduler()
        ))
    }

    private var origin: Coordinate? { model.origin }
    private var isPickingDestination: Bool { model.page == .home && !navigation.isActive && model.plan == nil }
    private var summary: WorkoutSummary? { endCard?.summary }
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
        // 过场盖住屏幕之后地图不画候选路线，免得镜头在暗场或模糊下面飞去框路线。
        if isPickingDestination || startTransitionCovered { return [] }
        // 时长被调成直达：地图只画这一条直达路线。
        if model.isDurationAdjusted, let plan = model.plan { return [plan.recommended] }
        return model.plan?.routes ?? []
    }
    private var mapSelectedRouteID: UUID? {
        navigation.route?.id ?? model.selectedRoute?.id
    }
    /// 过场正开场、还没盖住屏幕：面板与候选路线都保持原样，「开始」之后不跳一下（#72）。
    private var isStartTransitionOpening: Bool { startTransition != nil && !startTransitionCovered }
    private var isPlannerSheetPresented: Bool {
        hasConsent && !isWideLayout && !navigation.isActive && summary == nil
            && !startTransitionCovered && (!isCalculating || isStartTransitionOpening)
    }
    private var plannerSheetOcclusion: CGFloat {
        // The panel's layout height does not include the bottom hardware safe area.
        isPlannerSheetPresented ? sheetHeight + (plannerViewport?.safeArea.bottom ?? 0) : 0
    }

    private var plannerLocationAvailable: Bool {
        guard hasConsent, !navigation.isActive, summary == nil, !showingConsent, !showingInfo,
              let plannerViewport else { return false }
        if isWideLayout { return true }
        guard sheetHeight > 0 else { return false }
        // 小屏运动设置退到 .large 时地图上放不下，按钮改在面板里，这里跟着放行。
        return showsRecenterInsidePanel || plannerViewport.hasRoomForLocationButton(sheetHeight: plannerSheetOcclusion)
    }

    /// 算路中或失败：内容显示在地图上的卡片里，不弹面板。
    private var isCalculating: Bool { model.page == .calculating || model.page == .failed }
    /// 路线页把规划错误显示在列表里，不弹窗。
    private var modelAlertMessage: String? {
        switch model.page {
        case .calculating, .failed: nil
        case .home, .settings: model.errorMessage
        }
    }
    private var hasError: Bool {
        modelAlertMessage != nil || location.errorMessage != nil || navigation.errorMessage != nil
    }

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    /// Enter and leave along the same edge; cross-fade only under Reduce Motion.
    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    var body: some View {
        chrome
    }

    /// 这条修饰链合到 30 段以上后，Swift 单表达式的类型检查会超时（1.3 CI 报过）。
    /// 拆成三段只为缩短每个表达式的推导时间，行为不变。
    private var chrome: some View {
        sensoryContent
        .sheet(isPresented: $showingConsent, onDismiss: finishConsent) {
            ConsentCard(agree: agree, decline: { showingConsent = false })
                .presentationDetents([.height(440)])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled)
        }
        .sheet(isPresented: $showingInfo) {
            InfoSheet()
        }
        .sheet(isPresented: $showingUserCenter) {
            UserCenterSheet()
        }
        .overlay {
            if let startTransition {
                StartTransitionView(transition: startTransition, touch: startTransitionTouch,
                                    route: model.selectedRoute?.coordinates ?? [], cancel: cancelStartTransition)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .overlay {
            if let endCard {
                SummaryView(session: endCard, done: { finishSummary() }, again: { retryFromEndCard() })
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: endCard?.variant == .unsuccessful ? 0.2 : 0.3), value: summary)
        // While the planner sheet is up, the sheet hosts this alert instead.
        .modifier(ErrorAlert(isPresented: !isPlannerSheetPresented && hasError, message: errorText, dismiss: clearErrors,
                             plannerError: isPlannerSheetPresented ? nil : plannerLocationError,
                             dismissPlannerError: clearPlannerLocationError, retry: requestPlannerLocation, settings: openAppSettings))
    }

    private var sensoryContent: some View {
        layoutContent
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
        // 「换一条」出结果：成功 .success，失败 .error（语音在控制器里播，失败只在面板写一行字）。
        .sensoryFeedback(trigger: navigation.refreshFeedbackID) { _, _ in
            navigation.refreshOutcome?.effects.haptic == .error ? .error : .success
        }
        // 到达 → 小结时 .success；长按结束的 .impact(.medium) 在「结束」按钮里。
        // 未成功卡没有触感（规格 §六），哪怕不是长按结束的。
        .sensoryFeedback(.success, trigger: summary?.id) { _, _ in
            guard let summary else { return false }
            return EndCardVariant(elapsedSeconds: summary.elapsedSeconds) == .success
        }
    }

    private var layoutContent: some View {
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
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomSafeInset = $0 }
        // 首次启动先弹地图服务说明卡；定位授权只由定位按钮触发。
        .task {
            if !hasConsent { showingConsent = true }
        }
        .onChange(of: hasConsent, initial: true) { _, consent in
            model.isMapServiceAllowed = consent
            location.setUpdatesAllowed(consent)
        }
        .onChange(of: location.state, initial: true) { _, state in
            model.locationState = state
            continuePendingPlace()
        }
        .onChange(of: location.authorizationStatus) { _, status in
            if status != .denied, status != .restricted { plannerLocationFailed = false }
            continuePlannerLocation()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { cancelPlannerLocation() }
            if phase == .active { continuePlannerLocation() }
        }
        .onChange(of: plannerLocationAvailable) { _, available in
            if !available { cancelPlannerLocation() }
        }
        .onChange(of: isWideLayout) { _, _ in cancelPlannerLocation() }
        .onDisappear { cancelPlannerLocation() }
        // Keep the pre-authorized launch camera, unless the user has claimed it.
        .onChange(of: origin, initial: true) { _, origin in
            guard !didClaimInitialCamera, let origin, model.page == .home else { return }
            didClaimInitialCamera = true
            centerTarget = origin
        }
        .task(id: PinGeocodeKey(center: model.lastMapCenter, isMoving: model.isPinMoving,
                                enabled: hasConsent && model.page == .home)) {
            await model.updatePinName()
        }
        .onChange(of: model.page) { _, page in
            // 取消或失败：撤掉过场，露出运动设置或失败卡片。
            if page == .settings || page == .failed, let transition = startTransition {
                withAnimation(StartTransitionView.exitAnimation(for: transition)) { startTransition = nil }
            }
            cancelPlannerLocation()
            didClaimInitialCamera = true
            durationPreEditDetent = nil
            if page == .settings {
                sheetDetent = settingsNeedsLargeDetent ? .large : Self.settingsDetent
            }
        }
        // 同意状态同步到模型后，用保留的搜索词重新执行。
        .task(id: SearchKey(query: model.destinationQuery, hasConsent: hasConsent && model.isMapServiceAllowed,
                            manualOrigin: model.manualOrigin)) {
            guard hasConsent else { return }
            await model.search()
        }
        .onChange(of: navigation.isActive) { _, isActive in
            if isActive { navigationCamera = NavigationCameraMachine() }
            // 导航结束回到显示地图；隐藏地图只存在于导航中。
            if !isActive { navigationMapMode = .showsMap }
            syncHiddenMap()
        }
        // 导航地图松手后数 8 秒；期间再碰地图会清掉松手时刻，到点也不回跟随。
        .task(id: navigationGestureEnds) {
            guard navigationGestureEnds > 0 else { return }
            try? await Task.sleep(for: .seconds(NavigationCameraMachine.idleSeconds))
            guard !Task.isCancelled else { return }
            navigationCamera.returnToFollowIfIdle(at: .now)
        }
        // 切到隐藏地图：停止路线匹配与转向播报，只继续计时；切回恢复导航。
        .onChange(of: navigationMapMode) { _, _ in
            syncHiddenMap()
        }
        // 算路成功：模型把页面切回首页并加一次出发计数。过场还在就交给过场决定何时进导航，否则直接进。
        .onChange(of: model.departureCount) { _, _ in
            guard let route = model.selectedRoute else { return }
            isDestinationFocused = false
            if startTransition != nil {
                startTransition?.routeReady(at: .now)
            } else {
                depart(on: route)
            }
        }
        // 过场计时：到点进导航；2.5 秒还没算完就撤掉过场、回到算路卡片，之后算完照常直接进导航。
        .task(id: startTransition) {
            guard let transition = startTransition else {
                startTransitionCovered = false
                return
            }
            while !Task.isCancelled {
                // 盖住屏幕是撤面板、清候选路线的开关；取消时 coversScreen 为假，面板原样回来。
                let covered = transition.coversScreen(at: .now)
                if covered != startTransitionCovered { startTransitionCovered = covered }
                switch transition.phase(at: .now) {
                case .entering:
                    finishStartTransition()
                    return
                case .fallback:
                    withAnimation(StartTransitionView.exitAnimation(for: transition)) { startTransition = nil }
                    return
                case .cancelled:
                    return
                case .opening, .waiting, .growing:
                    try? await Task.sleep(for: .milliseconds(30))
                }
            }
        }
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
                    // 真正关闭运动设置才返回选点；切换面板高度保留所选终点。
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

            if !navigation.isActive, summary == nil, !startTransitionCovered, (!isCalculating || isStartTransitionOpening) {
                // 侧栏有自己的导航栈，首页与运动设置依次切换。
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

    /// 首页、运动设置或算路卡片；在 sheet 与宽屏侧栏中共用。
    @ViewBuilder
    private var panel: some View {
        switch model.page {
        case .settings:
            settingsPanel
        case .home:
            DestinationPickerView(
                model: model,
                isDestinationFocused: $isDestinationFocused,
                isWideLayout: isWideLayout,
                choose: chooseDestination,
                chooseRecent: chooseDestinationRecent,
                focus: focusSearchResult,
                submitSearch: requestMapConsent,
                showMapConsent: requestMapConsent,
                showPrivacy: showInfo,
                showAccount: showUserCenter,
                closeSearch: closeSearch
            )
            .toolbar(.hidden, for: .navigationBar)
        case .calculating, .failed:
            if isStartTransitionOpening {
                // 过场还没盖住屏幕：面板保持运动设置原样，盖住之后才允许收起（#72）。
                settingsPanel
            } else {
                // 算路卡片通常浮在地图上；这里是宽屏侧栏的兼容展示。
                calculatingCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private var settingsPanel: some View {
        SportSettingsView(
            model: model,
            isWideLayout: isWideLayout,
            close: closeRoutePage,
            // 定时往返由「开始」直接进导航，其余进算路卡片。
            confirm: confirmSettings,
            onDurationEditingChange: durationEditingChanged,
            headerAccessory: panelHeaderAccessory
        )
        .toolbar(.hidden, for: .navigationBar)
    }

    private var calculatingCard: some View {
        CalculatingCardView(
            model: model,
            cancel: { withAnimation(motion) { model.cancelCalculation() } },
            retry: { withAnimation(motion) { model.retry() } }
        )
        .frame(maxWidth: 420)
        .padding(16)
    }

    private func durationEditingChanged(_ editing: Bool) {
        guard model.page == .settings, !isWideLayout else { return }
        if editing {
            guard durationPreEditDetent == nil else { return }
            durationPreEditDetent = sheetDetent
            sheetDetent = .large
        } else if let previous = durationPreEditDetent {
            durationPreEditDetent = nil
            sheetDetent = previous
        }
    }

    /// 首页的「隐私说明」与头像：面板在 sheet 里时由 sheet 呈现，否则由根视图呈现。
    private func showInfo() {
        if isPlannerSheetPresented {
            showingInfoFromSheet = true
        } else {
            showingInfo = true
        }
    }

    /// 首页 44pt 头像：打开用户中心。
    private func showUserCenter() {
        if isPlannerSheetPresented {
            showingUserCenterFromSheet = true
        } else {
            showingUserCenter = true
        }
    }

    /// 搜索态右上关闭：退出搜索、收起键盘，面板从全高回到中等高度。
    private func closeSearch() {
        isDestinationFocused = false
        model.exitSearch()
        if sheetDetent == .large { sheetDetent = .medium }
    }

    /// 面板高度只由用户拖动写回这里：搜索态（全高）下拉到更低一档即退出搜索。
    /// 代码里直接改 `sheetDetent`（如选中地点后回到中等高度）不经过这里，不会误退出。
    private var plannerDetentSelection: Binding<PresentationDetent> {
        Binding(
            get: { sheetDetent },
            set: { detent in
                let pulledDownFromSearch = model.page == .home && sheetDetent == .large && detent != .large
                    && PickerLayout.isInSearch(isFocused: isDestinationFocused, query: model.destinationQuery)
                sheetDetent = detent
                if pulledDownFromSearch {
                    isDestinationFocused = false
                    model.exitSearch()
                }
            }
        )
    }

    private var plannerSheet: some View {
        panel
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
            .presentationDetents(Self.sheetDetents, selection: plannerDetentSelection)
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
            // 运动设置下拉到设置档以下：返回地图，与左上角返回相同。
            .onChange(of: sheetDetent) { _, detent in
                if model.page == .settings, detent == Self.peekDetent || detent == .medium { closeRoutePage() }
            }
            // 面板本身已经是一层 sheet：说明页、用户中心都必须从面板里弹，不能从外层再弹一层。
            .sheet(isPresented: $showingInfoFromSheet) {
                InfoSheet()
            }
            .sheet(isPresented: $showingUserCenterFromSheet) {
                UserCenterSheet()
            }
            .modifier(ErrorAlert(isPresented: hasError, message: errorText, dismiss: clearErrors,
                                 plannerError: plannerLocationError, dismissPlannerError: clearPlannerLocationError,
                                 retry: requestPlannerLocation, settings: openAppSettings))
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
                chooseRecent: chooseDestinationRecent,
                focus: focusSearchResult,
                submitSearch: requestMapConsent,
                showMapConsent: requestMapConsent,
                showPrivacy: showInfo,
                showAccount: showUserCenter,
                closeSearch: closeSearch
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

    /// Intentional page transitions choose a detent before its live geometry arrives.
    private var plannerTransitionDetentFraction: CGFloat? {
        guard isPlannerSheetPresented else { return nil }
        switch model.page {
        case .home: return nil
        case .settings: return settingsNeedsLargeDetent ? 1 : Self.settingsDetentFraction
        case .calculating, .failed: return nil
        }
    }

    private var mapLayer: some View {
        mapView
        .accessibilityLabel("路线地图")
        .accessibilityHint(isPickingDestination ? "拖动地图，把大头针移到终点" : "显示起点、终点和路线")
        .ignoresSafeArea(.container, edges: isWideLayout ? [] : .all)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // 隐藏地图：整屏用系统背景色盖住地图与路线，只留面板继续计时。
        .overlay {
            if navigation.isActive, navigationMapMode == .hidesMap {
                HiddenMapStage(
                    navigation: navigation,
                    reminder: reminder,
                    durationSeconds: activeContext?.targetDurationSeconds
                        ?? navigation.route?.durationSeconds ?? 0,
                    topInset: topSafeInset
                )
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if navigation.isActive, navigationMapMode != .hidesMap {
                    NavigationCard(navigation: navigation, cameraMode: navigationCamera.mode,
                                   onLocate: { navigationCamera.tapLocate() })
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named(Self.mapSpace)).maxY
                        } action: { navigationCardBottom = $0 }
                        .transition(slide(from: .top))
                }
            }
        }
        .overlay(alignment: .bottom) {
            if navigation.isActive {
                NavigationControls(
                    navigation: navigation,
                    finish: finishNavigation,
                    mapMode: $navigationMapMode,
                    bottomInset: bottomSafeInset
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
        .overlay(alignment: .top) {
            // 算路卡片：过场 2.5 秒兜底之后（或没有过场时）浮在地图上方，算好直接进导航，8 秒算不出就原地变成失败。
            if isCalculating && !isWideLayout && startTransition == nil {
                calculatingCard
                    .padding(.top, topSafeInset)
                    .transition(slide(from: .top))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
            mapHeight = $0
            // 小屏（如 iPhone SE）0.70 屏放不下运动设置：改用 .large。
            settingsNeedsLargeDetent = $0 > 0 && $0 < 700
        }
        // 浮在地图上的「回到原位」：贴面板右上角外侧，显隐时不改变面板高度与内容位置。
        .overlay(alignment: .topTrailing) {
            recenterOverlay
        }
        // ===== 1.3 收尾删除：过场 A/B 调试切换按钮（连同 StartTransitionDebug.swift）=====
        #if DEBUG
        .overlay(alignment: .bottomLeading) {
            if isPickingDestination, startTransition == nil {
                StartTransitionDebugToggle()
                    .padding(.leading, 16)
                    .padding(.bottom, max(plannerSheetOcclusion, bottomSafeInset) + 12)
            }
        }
        #endif
        // ===== 1.3 收尾删除 到此为止 =====
        .coordinateSpace(.named(Self.mapSpace))
        .animation(motion, value: navigation.isActive)
        .animation(motion, value: model.page)
    }

    private var mapView: some View {
        let page = model.page
        return RouteMapView(
            routes: mapRoutes, selectedRouteID: mapSelectedRouteID,
            origin: mapOrigin, destination: mapDestination,
            destinationPin: model.destinationPinCoordinate,
            showsUserLocation: LocationService.shouldUpdate(consented: hasConsent, authorization: location.authorizationStatus),
            showsCenterPin: isPickingDestination,
            centerPinAccessibilityName: isPickingDestination ? model.pinPlace.name : nil,
            centerTarget: centerTarget,
            pickerFocusRequest: pickerFocusRequest,
            followsUser: navigation.isActive, navigationCamera: navigationCamera.mode,
            navigationOverviewBox: navigation.route.flatMap {
                NavigationOverview.remainingBox(route: $0.coordinates, passedShapeIndex: navigation.passedShapeIndex,
                                                current: navigation.currentLocation)
            },
            plannerPage: model.page, isWideLayout: isWideLayout,
            plannerSheetHeight: isPlannerSheetPresented ? sheetHeight : 0,
            plannerMapInteractive: plannerLocationAvailable && scenePhase == .active,
            plannerLocationRequest: plannerLocation,
            scaleResetRequest: scaleResetRequest,
            plannerTransitionDetentFraction: plannerTransitionDetentFraction,
            navigationObscuredTop: navigation.isActive ? navigationCardBottom : 0,
            navigationObscuredBottom: navigation.isActive ? max(0, mapHeight - navigationControlsTop) : 0,
            reduceMotion: reduceMotion,
            onPlannerViewport: { plannerViewport = $0 },
            onUserCameraGesture: {
                didClaimInitialCamera = true
                recenterTaps = 0
                cancelPlannerLocation()
            },
            claimPlannerLocation: { id, fix in
                guard model.page == page, plannerLocationAvailable, scenePhase == .active,
                      location.plannerUpdatesAllowed else { return false }
                let now = Date.now
                return plannerLocation.claim(id, fix: fix, access: location.currentPlannerAccess(at: now), at: now)
            },
            onPlannerLocationApplied: plannerLocationApplied,
            onRecenterNeed: { need in
                recenterNeed = need
                if !need.positionOff && !need.scaleOff { recenterTaps = 0 }
            },
            onCameraMove: { model.mapWillMove() },
            onCameraIdle: { center in mapCenter = center; model.mapDidStop(at: center) },
            onSelectRoute: selectRouteOnMap,
            onNavigationGesture: navigationGesture
        )
    }

    /// 导航中手指拖动或缩放地图：离开跟随；松手后开始数 8 秒。
    private func navigationGesture(_ phase: RouteMapView.NavigationGesture) {
        switch phase {
        case .began:
            navigationCamera.beginGesture()
        case .ended:
            navigationCamera.endGesture(at: .now)
            navigationGestureEnds += 1
        case .trackingLost:
            // MapKit 自己停了跟随（没有经过手势）：按一次已松手的手动处理。
            guard navigationCamera.mode == .following else { return }
            navigationCamera.beginGesture()
            navigationGesture(.ended)
        }
    }

    private var recenterButtonState: RecenterButtonState {
        let denied = location.authorizationStatus == .denied || location.authorizationStatus == .restricted
        return plannerLocationFailed || denied ? .unavailable : .ready
    }

    private var plannerLocationButton: RecenterButton {
        RecenterButton(state: recenterButtonState, reduceTransparency: reduceTransparency,
                       action: tapRecenter)
    }

    /// 底部面板顶边在「map」坐标系里的位置：浮层按钮贴它上方 12。宽屏没有浮起的面板。
    private var plannerPanelTop: CGFloat? {
        guard !isWideLayout, isPlannerSheetPresented, sheetHeight > 0 else { return nil }
        return mapHeight - plannerSheetOcclusion
    }

    /// 浮层上边缘距地图顶的距离；nil 表示放不下（会压到指南针），此时不显示。
    private var recenterOverlayTop: CGFloat? {
        RecenterOverlayLayout.topInset(panelTop: plannerPanelTop, safeTop: plannerViewport?.safeArea.top ?? 0,
                                       wideLayout: isWideLayout)
    }

    /// 面板顶边上方放不下（小屏运动设置退到 .large）：按钮改落到设置页标题行右侧的空位。
    private var showsRecenterInsidePanel: Bool {
        !isWideLayout && model.page == .settings && recenterOverlayTop == nil
    }

    /// 设置页标题行右侧的「回到原位」；不落在这里时保持那颗 44×44 的空位。
    private var panelHeaderAccessory: AnyView? {
        guard showsRecenterInsidePanel, showsRecenterButton else { return nil }
        return AnyView(plannerLocationButton)
    }

    /// 浮在地图上的「回到原位」：贴面板右上角外侧，出现或隐藏都不参与面板布局。
    private var recenterOverlay: some View {
        ZStack {
            if showsRecenterButton, !showsRecenterInsidePanel, let top = recenterOverlayTop {
                plannerLocationButton
                    .padding(.top, top)
                    .padding(.trailing, RecenterOverlayLayout.trailing)
                    .transition(.opacity)
            }
        }
        .animation(motion, value: showsRecenterButton)
    }

    private var showsRecenterButton: Bool {
        plannerLocationAvailable && scenePhase == .active && startTransition == nil
            && RecenterStep.next(positionOff: recenterNeed.positionOff, scaleOff: recenterNeed.scaleOff,
                                 tap: recenterTaps + 1) != .hidden
    }

    /// 先摆正位置，再回默认比例尺：这一次做哪件由 `RecenterStep` 决定。
    private func tapRecenter() {
        guard plannerLocationAvailable, scenePhase == .active else { return }
        // 这一次的定位还没让地图动起来，或镜头正在飞：这次点击不算。
        if plannerLocation.id != nil, !(plannerLocation.isCorrecting && plannerLocation.phase == .refreshing) { return }
        recenterTaps += 1
        switch RecenterStep.next(positionOff: recenterNeed.positionOff, scaleOff: recenterNeed.scaleOff, tap: recenterTaps) {
        case .recenter:
            cancelPlannerLocation()
            requestPlannerLocation()
        case .resetScale:
            cancelPlannerLocation()
            didClaimInitialCamera = true
            scaleResetRequest += 1
        case .none, .hidden:
            break
        }
    }

    private func requestPlannerLocation() {
        guard plannerLocationAvailable, scenePhase == .active else { return }
        let tappedAt = Date.now
        let access = location.currentPlannerAccess(at: tappedAt)
        guard let id = plannerLocation.begin(at: tappedAt, access: access) else { return }
        didClaimInitialCamera = true
        plannerLocationError = nil
        plannerLocationFailed = false
        // Do not let the first permission grant implicitly confirm a previously tapped place.
        if access.authorization == .notDetermined { pendingPlace = nil }
        plannerLocationTask = Task {
            // Core Location warns that this system-wide query may block the main thread.
            let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
            guard !Task.isCancelled, plannerLocation.id == id, plannerLocationAvailable else { return }
            guard enabled else { failPlannerLocation(.servicesOff); return }
            plannerLocation.advance(id, to: .awaitingAuthorization)
            continuePlannerLocation()
        }
    }

    private func continuePlannerLocation() {
        guard scenePhase == .active, plannerLocationAvailable, let id = plannerLocation.id,
              plannerLocation.phase == .awaitingAuthorization || plannerLocation.phase == .preciseAuthorizationResolved else { return }
        let now = Date.now
        let access = location.currentPlannerAccess(at: now)
        switch access.authorization {
        case .notDetermined:
            // Authorization can also be checked again on return from the system prompt.
            // Core Location will not present a second prompt while one is pending.
            location.requestPlannerAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            switch access.accuracy {
            case .fullAccuracy:
                refreshPlannerLocation(id, access: access, at: now)
            case .reducedAccuracy:
                if plannerLocation.advance(id, to: .awaitingPreciseAuthorization) {
                    location.requestPlannerPreciseAuthorization {
                        guard plannerLocationAvailable,
                              plannerLocation.advance(id, to: .preciseAuthorizationResolved) else { return }
                        // The prompt may complete before scenePhase reports active again.
                        continuePlannerLocation()
                    }
                } else {
                    failPlannerLocation(.preciseRequired)
                }
            @unknown default:
                failPlannerLocation(.unavailable)
            }
        case .denied, .restricted:
            failPlannerLocation(.denied)
        @unknown default:
            failPlannerLocation(.unavailable)
        }
    }

    private func refreshPlannerLocation(_ id: UUID, access: PlannerLocationAccess, at now: Date) {
        guard plannerLocation.startRefreshing(id, access: access, at: now) else { return }
        AccessibilityNotification.Announcement("正在获取当前位置").post()
        plannerLocationTask = Task {
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
            guard !Task.isCancelled, plannerLocation.id == id, plannerLocationAvailable else { return }
            // 旧定位已经把地图移过去了，等不到更新的就保持原样，不提示失败。
            if plannerLocation.isCorrecting { cancelPlannerLocation(); return }
            if !enabled { failPlannerLocation(.servicesOff) }
            else if location.authorizationStatus == .denied || location.authorizationStatus == .restricted {
                failPlannerLocation(.denied)
            } else if location.plannerAccuracyAuthorization == .reducedAccuracy {
                failPlannerLocation(.preciseRequired)
            } else { failPlannerLocation(plannerLocation.coarseAccuracy == nil ? .unavailable : .lowAccuracy) }
        }
    }

    private func plannerLocationApplied(_ id: UUID, _ applied: Bool) {
        guard plannerLocation.id == id else { return }
        if applied {
            // 用较旧的定位先移过去时请求还在等新定位校正；校正落地不再重复播报。
            let awaitingCorrection = plannerLocation.phase == .refreshing
            if awaitingCorrection || !plannerLocation.isCorrecting {
                AccessibilityNotification.Announcement("已回到当前位置").post()
            }
            plannerLocationFailed = false
            if !awaitingCorrection { cancelPlannerLocation() }
        } else if plannerLocationAvailable, scenePhase == .active {
            failPlannerLocation(location.plannerAccuracyAuthorization == .reducedAccuracy ? .preciseRequired : .unavailable)
        } else {
            cancelPlannerLocation()
        }
    }

    private func cancelPlannerLocation() {
        plannerLocationTask?.cancel()
        plannerLocationTask = nil
        plannerLocation.cancel()
        plannerLocationError = nil
    }

    private func failPlannerLocation(_ error: PlannerLocationError) {
        cancelPlannerLocation()
        recenterTaps = 0
        plannerLocationError = error
        // 失败后按钮变淡，但仍可点：下一次点击就是重试。
        plannerLocationFailed = true
    }

    private func clearPlannerLocationError() { plannerLocationError = nil }

    private func openAppSettings() {
        clearPlannerLocationError()
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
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

    /// 先收起同意卡，再恢复地图和选点面板。
    private func finishConsent() {
        guard acceptedConsent else {
            pendingPlace = nil
            return
        }
        acceptedConsent = false
        hasConsent = true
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
        navigation.start(context: context, currentLocation: model.preciseOrigin)
    }

    private func chooseDestination(_ place: Place) {
        if !hasConsent {
            pendingPlace = place
            requestMapConsent()
            return
        }
        guard model.canChooseDestination else {
            if location.authorizationStatus != .notDetermined { pendingPlace = place }
            return
        }
        choose(place)
    }

    /// 点搜索结果：收起键盘、面板回到中等高度露出地图，大头针移到该地点；不进运动设置。
    private func focusSearchResult(_ place: Place) {
        guard hasConsent, model.page == .home else { return }
        isDestinationFocused = false
        if sheetDetent == .large { sheetDetent = .medium }
        // 正在「回到原位」的那次请求让位给用户刚选的地点。
        cancelPlannerLocation()
        didClaimInitialCamera = true
        centerTarget = place.coordinate
        pickerFocusRequest += 1
        withAnimation(motion) { model.focus(place) }
    }

    /// 点一条最近使用：先把地图移到该地点，停一拍再进运动设置。两个动作都发生，地图先动。
    private func chooseDestinationRecent(_ place: Place) {
        guard hasConsent, model.canChooseDestination, model.page == .home else {
            // 还没同意地图服务或定位没就绪：走大头针那条流程，同意或就绪后进设置。
            chooseDestination(place)
            return
        }
        isDestinationFocused = false
        if sheetDetent == .large { sheetDetent = .medium }
        // 正在「回到原位」的那次请求让位给用户刚选的地点。
        cancelPlannerLocation()
        didClaimInitialCamera = true
        centerTarget = place.coordinate
        pickerFocusRequest += 1
        withAnimation(motion) { model.focus(place) }
        // 镜头先动，进设置晚一拍，让人看清地点落在哪。
        recentChoiceTask?.cancel()
        recentChoiceTask = Task {
            try? await Task.sleep(for: Self.recentChoiceLead)
            guard !Task.isCancelled, model.page == .home else { return }
            choose(place)
        }
    }

    private func choose(_ place: Place) {
        isDestinationFocused = false
        // 搜索时升到了全高：收起键盘后回到中等高度，露出地图上的终点；其余高度保持不变。
        if sheetDetent == .large { sheetDetent = .medium }
        withAnimation(motion) { model.choose(place) }
    }

    /// 运动设置里点返回：回到首页，已选地点和时长保留。地图停在刚才的地点。
    private func closeRoutePage() {
        if let place = model.selectedPlace?.coordinate { centerTarget = place }
        withAnimation(motion) { model.backToHome() }
    }

    /// 运动设置里点「开始」：进入算路中并起过场，过场决定何时进导航。
    private func confirmSettings(touch: CGPoint?) {
        if hasConsent { location.requestAuthorizationIfNeeded() }
        withAnimation(motion) { model.confirmSettings() }
        guard model.page == .calculating else { return }
        // ===== 1.3 收尾删除：调试构建用切换按钮选的那套；删除时只留 #else 里那一行 =====
        #if DEBUG
        let style = StartTransitionStyle.debugChoice
        #else
        let style = StartTransitionStyle.standard
        #endif
        // ===== 1.3 收尾删除 到此为止 =====
        startTransitionTouch = touch
        startTransition = StartTransition(style: style, reduceMotion: reduceMotion, startedAt: .now)
    }

    /// 过场走完（或到 2.5 秒）：进导航，同时撤掉过场；导航面板沿用原来的从底部升起。
    private func finishStartTransition() {
        guard let transition = startTransition else { return }
        if let route = model.selectedRoute { depart(on: route) }
        withAnimation(StartTransitionView.exitAnimation(for: transition)) { startTransition = nil }
    }

    /// 过场里点「取消」：先让过场作废（之后不会再进导航），再回到运动设置；过场由页面变化撤掉。
    private func cancelStartTransition() {
        startTransition?.cancel()
        withAnimation(motion) { model.cancelCalculation() }
    }

    /// 显示地图 / 隐藏地图：隐藏时让导航只计时、不导航；切回时恢复路线指引。
    private func syncHiddenMap() {
        navigation.isMapHidden = navigation.isActive && navigationMapMode == .hidesMap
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
            // 实际轨迹同样在 navigation.stop() 之前取；隐藏地图期间也在累积。
            let travelledCoordinates = navigation.travelledCoordinates
            let summary = WorkoutSummary(
                activity: context.activity,
                targetMinutes: Int((context.targetDurationSeconds / 60).rounded()),
                elapsedSeconds: navigation.elapsedTime(),
                travelledMeters: travelled,
                coordinates: route.coordinates,
                travelledCoordinates: travelledCoordinates,
                // 绕圈回到起点：小结不写终点名。
                destinationName: context.isLoop ? nil : context.destination.name,
                endedEarly: !arrived,
                isTimedTrip: context.isTimedTrip,
                targetPaceSecondsPerKilometer: context.targetPaceSecondsPerKilometer,
                endedAt: .now,
                startedAt: navigation.startedAt ?? .now
            )
            endCard = makeEndCard(summary: summary, context: context)
            // 满 5 分钟才入历史；文件可能有几 MB，放到后台写。写失败只少一条历史，不打扰用户。
            if let record = HistoryRecord(summary: summary) {
                Task.detached(priority: .utility) { try? HistoryStore().append(record) }
            }
        }
        navigation.stop()
    }

    /// 抽文案、判断节日；未成功时保留这次的出发数据，成功时不留。
    private func makeEndCard(summary: WorkoutSummary, context: NavigationContext) -> EndCardSession {
        let variant = EndCardVariant(elapsedSeconds: summary.elapsedSeconds)
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = .current
        let holiday = EndCardHolidayDetector.holiday(on: summary.endedAt, gregorian: gregorian, lunar: lunar)
        var generator = SystemRandomNumberGenerator()
        let line = endCardPicker.draw(variant: variant, holiday: holiday, using: &generator)
        let retry: EndCardRetry? = variant == .unsuccessful
            ? EndCardRetry(
                mode: context.isLoop ? .loop : .destination,
                activity: context.activity,
                minutes: summary.targetMinutes,
                paceValue: context.pace.value,
                place: context.isLoop ? nil : context.destination,
                origin: context.origin
            )
            : nil
        return EndCardSession(summary: summary, line: line, retry: retry)
    }

    /// 未成功卡点「再来一次」：清掉保留的数据，按同样的设置和出发点重新规划。
    private func retryFromEndCard() {
        guard let departure = endCard?.retry else { return }
        endCard?.finish()
        endCard = nil
        activeContext = nil
        withAnimation(motion) {
            model.retry(departure.departure, from: departure.origin)
        }
    }

    /// 小结点"完成"：收起小结，回到选点页并清空已选地点，地图停在刚才的终点。
    private func finishSummary() {
        endCard?.finish()
        endCard = nil
        activeContext = nil
        // 小结之后回到选点页：大头针回到用户现在的位置（不是刚才的终点）。
        withAnimation(motion) { model.closeRoutePage() }
        if let origin { centerTarget = origin } else if let mapCenter { centerTarget = mapCenter }
    }
}

private struct SearchKey: Equatable {
    let query: String
    let hasConsent: Bool
    let manualOrigin: Coordinate?
}

/// 首次同意卡：一句标题、一句说明、完整说明入口，"同意并继续"之后紧接着弹系统定位权限。
private struct ConsentCard: View {
    let agree: () -> Void
    let decline: () -> Void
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
            Text("使用 Apple 地图规划路线")
                .font(.title2.weight(.bold))
                .padding(.top, 12)
            Text("搜索词和路线坐标会发给 Apple 地图。你也可以手动选择起点。")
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
        .accessibilityLabel("使用 Apple 地图说明")
        .sheet(isPresented: $showingInfo) {
            InfoSheet()
        }
    }
}

/// 完整说明：服务全文和 Apple 地图隐私政策。
private struct InfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("地图与地点服务") {
                    Text(MapKitConsent.message)
                        .font(.callout)
                    if let url = URL(string: "https://www.apple.com.cn/legal/privacy/data/zh-cn/apple-maps/") {
                        Link("Apple 地图与隐私", destination: url)
                    }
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

enum RecenterButtonState: Equatable {
    /// 可点。
    case ready
    /// 权限被拒或定位关闭：图标变淡，但仍可点，点一下重试。
    case unavailable
}

/// 浮在地图上的「回到原位」圆形按钮：点下就动镜头，不转圈、不禁用。
struct RecenterButton: View {
    let state: RecenterButtonState
    let reduceTransparency: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "scope")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(state == .ready ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 44, height: 44)
            .background {
                if reduceTransparency {
                    Circle().fill(Color(uiColor: .systemBackground))
                } else {
                    Circle().fill(.regularMaterial)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("回到当前位置")
        .accessibilityHint("将地图移回你所在的位置")
    }
}

private enum PlannerLocationError: Equatable {
    case unavailable, lowAccuracy, denied, preciseRequired, servicesOff

    var title: String { "暂时无法获取当前位置" }

    /// 权限没给或系统定位关掉时，只有「去设置」能解决。
    var needsSettings: Bool {
        switch self {
        case .denied, .preciseRequired, .servicesOff: true
        case .unavailable, .lowAccuracy: false
        }
    }

    var detail: String {
        switch self {
        case .unavailable: "地图保持不变，请稍后再试。"
        case .lowAccuracy: "当前定位不够准，请到空旷处再试。"
        case .denied: "请在设置中允许走走使用定位。"
        case .preciseRequired: "地图保持不变。你可以在设置的「位置」中开启「精确位置」。"
        case .servicesOff: "请在设置中打开定位服务。"
        }
    }
}

/// Present one native alert on the frontmost view, keeping recenter failures separate from business errors.
private struct ErrorAlert: ViewModifier {
    let isPresented: Bool
    let message: String
    let dismiss: () -> Void
    let plannerError: PlannerLocationError?
    let dismissPlannerError: () -> Void
    let retry: () -> Void
    let settings: () -> Void

    func body(content: Content) -> some View {
        let currentError = plannerError
        let close = currentError == nil ? dismiss : dismissPlannerError
        return content.alert(currentError?.title ?? "提示", isPresented: Binding(
            get: { currentError != nil || isPresented }, set: { if !$0 { close() } }
        )) {
            if currentError?.needsSettings == true {
                Button("去设置", action: settings)
                Button("取消", role: .cancel, action: close)
            } else if currentError != nil {
                Button("重试", action: retry)
                Button("取消", role: .cancel, action: close)
            } else {
                Button("好", action: dismiss)
            }
        } message: {
            if let currentError {
                Text(currentError.detail)
            } else {
                Text(message)
            }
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

private struct PinGeocodeKey: Equatable {
    let center: Coordinate?
    let isMoving: Bool
    let enabled: Bool
}
