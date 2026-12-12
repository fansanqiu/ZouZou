import SwiftUI
import MapKit
import CoreLocation


struct ContentView: View {
    /// 最低高度：选点页露出搜索框和最近使用。
    private static let peekDetent = PresentationDetent.height(200)
    /// 运动设置的常规面板高度。
    private static let settingsDetentFraction: CGFloat = 0.70
    private static let settingsDetent = PresentationDetent.fraction(settingsDetentFraction)
    /// 三球最终需求（1817）：首页面板保留 3 档——200pt、0.7、全屏，只移除 medium。
    /// 全屏正常可停靠，搜索态自动全屏、小屏兜底等行为照旧。
    private static let sheetDetents: Set<PresentationDetent> = [peekDetent, settingsDetent, .large]
    /// 导航面板的两个档位：和首页同一个 sheet，收起 140、展开 250。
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
    /// 设置页：面板在 sheet 里时从面板弹，否则从根视图弹。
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

    /// 全屏自动回落的档位：设置页回 0.70，选点页回 200 露出搜索（Colo 1813 规格点 3）。
    private var fallbackDetent: PresentationDetent {
        model.page == .settings ? Self.settingsDetent : Self.peekDetent
    }

    @State private var sheetDetent: PresentationDetent = Self.peekDetent
    @State private var sheetHeight: CGFloat = 0
    @State private var mapHeight: CGFloat = 0
    /// 根视图高度：窗口高度取不到时的兜底。
    @State private var windowHeight: CGFloat = 0
    /// 地图顶边在屏幕坐标里的位置；和面板顶边同一个坐标系，用来算浮层按钮的位置。
    @State private var mapTopGlobal: CGFloat = 0
    /// 面板卡片露在屏幕上的顶边（屏幕坐标）。由面板自己量，比推 `sheetHeight` 准。
    @State private var panelTopGlobal: CGFloat = 0
    /// 面板 reporter 每 tick 直接写按钮 hosting view 的 frame；这里只存弱引用，不做 @State 中转。
    @State private var recenterPlacement = RecenterButtonPlacement()
    /// 屏幕顶部安全区高度（状态栏）：顶部渐隐遮罩 = 它 + 16。
    @State private var topSafeInset: CGFloat = 0
    /// 屏幕底部安全区高度（Home 指示条）：导航面板距它 4。
    @State private var bottomSafeInset: CGFloat = 0
    @State private var navigationCardBottom: CGFloat = 0
    /// 面板内容量出来的自然高（设计 §3.1：两档取基准与内容高的较大者）。
    @State private var panelReadingsHeight: CGFloat = 0
    @State private var panelActionsHeight: CGFloat = 0
    /// 导航面板当前档位：收起 / 展开。
    @State private var navigationPanelDetent: PresentationDetent
        = .height(NavigationPanelLayout.collapsedHeight)
    /// 隐藏地图还没问过通知权限：弹一次系统说明，由面板那一层出。
    @State private var hiddenMapPermissionAsk = false
    /// 导航面板顶边（屏幕坐标），由面板自己量；读不到时用窗口里每帧读的这一个。
    @State private var navigationPanelTopGlobal: CGFloat = 0
    @State private var navigationPanelTopWindow: CGFloat?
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
    /// 上一次回到原位失败了（权限被拒或定位关闭）：按钮变淡但仍可再点一次。
    @State private var plannerLocationFailed = false
    /// 地图停稳时蓝点是否偏离大头针、比例尺是否偏离默认；还没报上来时按位置偏处理，按钮先露出来。
    @State private var recenterNeed = RecenterNeed(positionOff: true, scaleOff: false)
    /// 本轮已点「回到原位」几次；手动动地图、按钮隐藏或失败时归零。
    @State private var recenterTaps = 0
    /// 点「去这里」触发了系统定位授权：只记这一个动作，授权回来执行一次就清掉；拒绝或超时丢弃。
    /// 大头针记的是「哪个大头针」而不是那一刻的坐标：授权期间地图可能被移到新位置。
    @State private var choiceAwaitingAuthorization: AwaitingChoice?
    @State private var awaitingAuthorizationTask: Task<Void, Never>?
    @State private var scaleResetRequest = 0
    @State private var didClaimInitialCamera = false
    /// 点一条最近使用后等镜头先动的那一拍；连点只算后一次。
    @State private var recentChoiceTask: Task<Void, Never>?
    /// 点「开始」到进导航之间的过场；结束时连同覆盖窗口一起释放。
    @State private var startTransitionPresentation: StartTransitionPresentation?
    private var startTransition: StartTransition? { startTransitionPresentation?.transition }
    @State private var startTransitionSurface = StartTransitionSurfaceController()
    @State private var startButtonDriver = LiquidGlassButtonDriver()
    /// 过场已在覆盖层底下挂载实时导航：到这一步才撤运动设置面板、清规划候选路线。
    @State private var startTransitionCovered = false
    @State private var navigationPanelSettled = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        _model = State(initialValue: PlannerModel())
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
        !isWideLayout && !navigation.isActive && summary == nil
            && !startTransitionCovered && (!isCalculating || isStartTransitionOpening)
    }
    private var plannerSheetOcclusion: CGFloat {
        // The panel's layout height does not include the bottom hardware safe area.
        isPlannerSheetPresented ? sheetHeight + (plannerViewport?.safeArea.bottom ?? 0) : 0
    }

    private var plannerLocationAvailable: Bool {
        guard !navigation.isActive, summary == nil,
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
        .background { StartTransitionSurface(controller: startTransitionSurface) }
        .sheet(isPresented: $showingUserCenter) {
            UserCenterSheet()
                .presentationDetents([.height(UserCenterSheet.detentHeight)])
                .presentationDragIndicator(.visible)
                // iOS 26 部分高度 sheet 默认 Liquid Glass，不再自定义背景顶掉它（Colo 规格二）。
        }
        .overlay {
            if let endCard {
                SummaryView(session: endCard, done: { finishSummary() })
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
            if state == .arrived { finishNavigation() }
        }
        .sensoryFeedback(.success, trigger: model.plan?.recommendedRouteID) { _, id in id != nil }
        .sensoryFeedback(.selection, trigger: model.selectedPlace)
        .sensoryFeedback(.error, trigger: hasError) { _, isShowing in isShowing }
        .sensoryFeedback(trigger: navigation.state) { old, new in
            (old, new) == (.idle, .navigating) ? .start : nil
        }
        // 「换一条」出结果：成功 .success，失败 .error（语音在控制器里播，失败只在面板写一行字）。
        .sensoryFeedback(trigger: navigation.refreshFeedbackID) { _, _ in
            navigation.refreshOutcome?.effects.haptic == .error ? .error : .success
        }
        // 手动结束给一次 .success；自动到达时仅成功小结给触感（规格 §六）。
        .sensoryFeedback(.success, trigger: summary?.id) { _, _ in
            guard let summary else { return false }
            return summary.endedEarly || EndCardVariant(elapsedSeconds: summary.elapsedSeconds) == .success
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
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topSafeInset = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomSafeInset = $0 }
        // 首次启动直接显示首页；定位授权只在实际需要当前位置时请求。
        .onChange(of: location.state, initial: true) { _, state in
            model.locationState = state
        }
        .onChange(of: location.authorizationStatus) { _, status in
            if status != .denied, status != .restricted { plannerLocationFailed = false }
            if status == .denied || status == .restricted { clearAwaitingAuthorization() }
            continuePlannerLocation()
        }
        // 授权通过、位置到手后，把刚才那一按接着做完，只做一次。
        .onChange(of: model.canChooseDestination) { _, _ in resumeAwaitingChoice() }
        .onChange(of: model.canChoosePin) { _, _ in resumeAwaitingChoice() }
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
                                enabled: model.page == .home)) {
            await model.updatePinName()
        }
        .onChange(of: model.page) { _, page in
            if page == .failed, let presentation = startTransitionPresentation {
                beginFailedStartRelease(presentation)
            }
            cancelPlannerLocation()
            didClaimInitialCamera = true
            durationPreEditDetent = nil
            if page == .settings {
                sheetDetent = settingsNeedsLargeDetent ? .large : Self.settingsDetent
                if startTransitionPresentation == nil, startButtonDriver.state != .idle {
                    startButtonDriver.resetToIdle(animated: false)
                }
            }
        }
        // 搜索词或手动起点变化时重新执行搜索。
        .task(id: SearchKey(query: model.destinationQuery, manualOrigin: model.manualOrigin)) {
            await model.search()
        }
        .onChange(of: navigation.isActive) { _, isActive in
            if isActive { navigationCamera = NavigationCameraMachine() }
            // 导航结束回到显示地图；隐藏地图只存在于导航中。
            if !isActive { navigationMapMode = .showsMap }
            syncHiddenMap()
        }
        // 导航地图松手后数 5 秒；期间再碰地图会清掉松手时刻，到点也不回跟随。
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
        // 算路成功：过场仍在时记录就绪时刻，由聚拢/波浪时序决定何时挂载导航；没有过场时直接出发。
        .onChange(of: model.departureCount) { _, _ in
            guard let route = model.selectedRoute else { return }
            isDestinationFocused = false
            if let presentation = startTransitionPresentation {
                presentation.transition.routeReady(at: .now)
            } else if !navigation.isActive {
                depart(on: route)
            }
        }
        .task(id: startTransitionPresentation.map(ObjectIdentifier.init)) {
            guard let presentation = startTransitionPresentation else {
                startTransitionCovered = false
                return
            }
            await driveStartTransition(presentation)
        }
    }

    // MARK: - Layouts

    /// iPhone portrait: the planner floats over the map in a resizable sheet.
    private var compactLayout: some View {
        navigationPanelPresentation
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
            navigationPanelPresentation
                .frame(minWidth: 360, maxWidth: .infinity)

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
        if isStartTransitionOpening {
            // 聚拢期间（含算路提前完成返回 .home 或失败回弹的 0.22s 内）：面板保持运动设置原样，不闪回首页或算路卡片。
            settingsPanel
        } else {
            switch model.page {
            case .settings:
                settingsPanel
            case .home:
                DestinationPickerView(
                    model: model,
                    isDestinationFocused: $isDestinationFocused,
                    isWideLayout: isWideLayout,
                    choose: chooseDestination,
                    choosePin: choosePinDestination,
                    chooseRecent: chooseDestinationRecent,
                    focus: focusSearchResult,
                    showAccount: showUserCenter,
                    closeSearch: closeSearch
                )
                .toolbar(.hidden, for: .navigationBar)
            case .calculating, .failed:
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
            confirm: confirmSettings,
            buttonDriver: startButtonDriver,
            transitionSurface: startTransitionSurface,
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

    /// 首页 44pt 设置图标：打开设置页。
    private func showUserCenter() {
        if isPlannerSheetPresented {
            showingUserCenterFromSheet = true
        } else {
            showingUserCenter = true
        }
    }

    /// 搜索态右上关闭：退出搜索、收起键盘，面板从全高回落到选点档。
    private func closeSearch() {
        isDestinationFocused = false
        model.exitSearch()
        if sheetDetent == .large { sheetDetent = fallbackDetent }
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
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panelTopGlobal = $0.minY }
            // 单一数据源：读不到就保持上一次的值，不退回布局值（退回去会落后一帧再追回来，按钮就抖）。
            .background(SheetTopReporter { top in
                // 首启引导切主界面的时序里，reporter 可能一直没找到 sheet（找不到就报 nil）：
                // 按钮还没被放置过（frame 仍是初始 .zero）时，用布局读到的 panelTopGlobal
                // 兜底放一次，别钉死在左上角。已放置过就维持原行为：读不到时留在上一次位置。
                if let host = recenterPlacement.host, host.frame.origin == .zero {
                    guard let fallback = top ?? (panelTopGlobal > 0 ? panelTopGlobal : nil),
                          fallback > 0 else { return }
                    placeRecenterButton(panelTopWindow: fallback)
                    return
                }
                guard let top, top > 0 else { return }
                placeRecenterButton(panelTopWindow: top)
            })
            .presentationDetents(Self.sheetDetents, selection: plannerDetentSelection)
            .presentationBackgroundInteraction(.enabled(upThrough: Self.settingsDetent))
            // iOS 26 部分高度 sheet 默认就是 Liquid Glass，不再自定义背景顶掉它（Colo 规格二）。
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(true)
            // Hint toward the outcome: reveal the map when there is something new on it.
            .onChange(of: model.plan?.recommendedRouteID) { _, id in
                if id != nil, sheetDetent == .large { sheetDetent = fallbackDetent }
            }
            .onChange(of: isDestinationFocused) { _, focused in
                if focused { sheetDetent = .large }
            }
            // 运动设置下拉到 200 露出搜索：返回地图，与左上角返回相同。
            .onChange(of: sheetDetent) { _, detent in
                if model.page == .settings, detent == Self.peekDetent { closeRoutePage() }
            }
            // 面板本身已经是一层 sheet：设置页必须从面板里弹，不能从外层再弹一层。
            .sheet(isPresented: $showingUserCenterFromSheet) {
                UserCenterSheet()
                    .presentationDetents([.height(UserCenterSheet.detentHeight)])
                    .presentationDragIndicator(.visible)
                    // iOS 26 部分高度 sheet 默认 Liquid Glass，不再自定义背景顶掉它（Colo 规格二）。
            }
            .modifier(ErrorAlert(isPresented: hasError, message: errorText, dismiss: clearErrors,
                                 plannerError: plannerLocationError, dismissPlannerError: clearPlannerLocationError,
                                 retry: requestPlannerLocation, settings: openAppSettings))
    }

    // MARK: - Navigation panel

    /// 「设置时长」：隐藏地图的到点提醒按它算，舞台和权限弹窗共用一个数。
    private var hiddenMapDurationSeconds: TimeInterval {
        activeContext?.targetDurationSeconds ?? navigation.route?.durationSeconds ?? 0
    }

    private func startHiddenMapReminder() {
        hiddenMapPermissionAsk = false
        let delay = HiddenMapReminderPlan.delaySeconds(
            durationSeconds: hiddenMapDurationSeconds, elapsed: navigation.elapsedTime()
        )
        let content = HiddenMapReminderPlan.content(durationSeconds: hiddenMapDurationSeconds)
        Task { await reminder.startAfterExplaining(delaySeconds: delay, content: content) }
    }

    private func skipHiddenMapReminder() {
        hiddenMapPermissionAsk = false
        reminder.skipExplaining()
    }

    /// 收起档：基准值与内容高取较大者，按屏高与转向卡封顶。
    private var panelCollapsedHeight: CGFloat {
        NavigationPanelLayout.detentHeight(
            isExpanded: false,
            readingsHeight: panelReadingsHeight,
            actionsHeight: panelActionsHeight,
            screenHeight: panelScreenHeight,
            bottomSafeArea: bottomSafeInset,
            cardBottom: navigationCardLimit
        )
    }

    private var panelExpandedHeight: CGFloat {
        NavigationPanelLayout.detentHeight(
            isExpanded: true,
            readingsHeight: panelReadingsHeight,
            actionsHeight: panelActionsHeight,
            screenHeight: panelScreenHeight,
            bottomSafeArea: bottomSafeInset,
            cardBottom: navigationCardLimit
        )
    }

    /// 屏高（点）。设计写的是「面板封顶到屏幕四成半」，所以按屏幕算，
    /// 不按地图或根视图的高度——那两个都比屏矮一截（少了状态栏和指示条）。
    private var panelScreenHeight: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.bounds.height ?? windowHeight
    }

    /// 转向卡下沿：面板长上去别盖住正在走的那一步；隐藏地图和卡片不在时按 nil。
    private var navigationCardLimit: CGFloat? {
        guard navigation.isActive, navigationMapMode != .hidesMap, navigationCardBottom > 0 else { return nil }
        return navigationCardBottom
    }

    /// 量出来的高写回档位：变化超过 1 点才写，且不带隐式动画——
    /// 否则「写回档位 → 布局变 → 又量出新高」会自己抖。
    private func storePanelReadingsHeight(_ height: CGFloat) {
        guard abs(height - panelReadingsHeight) > 1 else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { panelReadingsHeight = height }
    }

    private func storePanelActionsHeight(_ height: CGFloat) {
        guard abs(height - panelActionsHeight) > 1 else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { panelActionsHeight = height }
    }

    private var isNavigationPanelExpanded: Bool {
        navigationPanelDetent == .height(panelExpandedHeight)
    }

    private var navigationPanelDetents: Set<PresentationDetent> {
        [.height(panelCollapsedHeight), .height(panelExpandedHeight)]
    }

    /// 档位跟着重算后的高度走，也不带动画：第一次量到就位，别滑一下。
    private func setPanelDetent(from old: CGFloat, to new: CGFloat) {
        guard navigationPanelDetent == .height(old) else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { navigationPanelDetent = .height(new) }
    }

    /// 读数区能滚的高度：封顶之后剩下的那一截；没封顶就是 nil（不滚）。
    private var panelReadingsLimit: CGFloat? {
        let detent = isNavigationPanelExpanded ? panelExpandedHeight : panelCollapsedHeight
        let natural = NavigationPanelLayout.naturalHeight(
            isExpanded: isNavigationPanelExpanded,
            readingsHeight: panelReadingsHeight,
            actionsHeight: panelActionsHeight
        )
        guard panelReadingsHeight > 0, natural > detent + 0.5 else { return nil }
        return NavigationPanelLayout.readingsScrollHeight(
            detent: detent, isExpanded: isNavigationPanelExpanded, actionsHeight: panelActionsHeight
        )
    }

    /// 导航底部面板：和首页同一个 sheet，收起与展开两档，把手交给系统。
    private var navigationPanelSheet: some View {
        NavigationPanelContent(
            navigation: navigation,
            finish: finishNavigation,
            isExpanded: isNavigationPanelExpanded,
            onReadingsHeight: { storePanelReadingsHeight($0) },
            onActionsHeight: { storePanelActionsHeight($0) },
            readingsHeightLimit: panelReadingsLimit
        )
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { navigationPanelTopGlobal = $0.minY }
        // 拖动中 SwiftUI 的布局停住，动的只是 presentation layer：这里每帧读，按钮列才不落后一帧。
        .background(SheetTopReporter(
            onChange: { navigationPanelTopWindow = $0 },
            onSettledChange: { navigationPanelSettled = $0 }
        ))
        .presentationDetents(navigationPanelDetents, selection: $navigationPanelDetent)
        // 量出来的高度变了，当前档位跟着新值走，别停在一个已经不在档位集合里的旧值。
        .onChange(of: panelCollapsedHeight) { old, new in
            setPanelDetent(from: old, to: new)
        }
        .onChange(of: panelExpandedHeight) { old, new in
            setPanelDetent(from: old, to: new)
        }
        .presentationDragIndicator(.visible)
        // iOS 26 部分高度 sheet 默认就是 Liquid Glass，不再自定义背景顶掉它（Colo 规格二）。
        .presentationBackgroundInteraction(.enabled)
        .interactiveDismissDisabled(true)
        // 权限说明必须从面板这一层弹：它是最上面的 sheet，系统 alert 才压得住，
        // 舞台那一层弹会和 sheet 打架。文案见 HiddenMapPermission，触发在舞台。
        .alert(HiddenMapPermission.title, isPresented: $hiddenMapPermissionAsk) {
            Button(HiddenMapPermission.startTitle, action: startHiddenMapReminder)
            Button(HiddenMapPermission.skipTitle, role: .cancel, action: skipHiddenMapReminder)
        } message: {
            Text(HiddenMapPermission.message)
        }
    }

    /// 导航中把面板当 sheet 弹出来；结束导航就一起收掉，地图回到显示地图档。
    private var navigationPanelPresentation: some View {
        mapLayer
            .sheet(isPresented: Binding(get: { navigation.isActive }, set: { _ in })) {
                navigationPanelSheet
            }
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
                    durationSeconds: hiddenMapDurationSeconds,
                    topInset: topSafeInset,
                    onNeedsPermission: { hiddenMapPermissionAsk = true }
                )
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if navigation.isActive, navigationMapMode != .hidesMap {
                    NavigationCard(navigation: navigation)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named(Self.mapSpace)).maxY
                        } action: { navigationCardBottom = $0 }
                        .transition(slide(from: .top))
                }
            }
        }
        // 右侧三颗按钮：贴着底部面板上沿往上摞，面板拖动时整列跟着走（设计 v4）。
        .overlay(alignment: .bottomTrailing) {
            if navigation.isActive {
                navigationButtonColumn
                    .padding(.trailing, NavigationButtonColumnLayout.trailing)
                    .padding(.bottom, navigationButtonColumnBottom)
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
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            mapTopGlobal = $0.minY
            mapHeight = $0.height
            // 小屏（如 iPhone SE）0.70 屏放不下运动设置：改用 .large。
            // 用窗口高度判断，别用地图高度——搜索时键盘会把地图高度压到 700 以下，
            // 误判成小屏、设置页被迫全屏（搜索选点回归的根因）。窗口高度不受键盘影响。
            let windowHeight =
                (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.bounds.height
                ?? $0.height
            settingsNeedsLargeDetent = windowHeight > 0 && windowHeight < 700
        }
        // 浮在地图上的「回到原位」：贴面板右上角外侧。按钮位置由面板 reporter 每 tick
        // 直接写它的 hosting view frame，不经过这里是 SwiftUI 布局（见 placeRecenterButton）。
        .overlay {
            if showsRecenterButton, !showsRecenterInsidePanel {
                RecenterButtonLayer(
                    state: recenterButtonState,
                    reduceTransparency: reduceTransparency,
                    action: tapRecenter,
                    placement: recenterPlacement
                )
            }
        }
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
            showsUserLocation: LocationService.shouldUpdate(authorization: location.authorizationStatus),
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
            plannerRecenterTop: showsRecenterButton && !showsRecenterInsidePanel ? recenterOverlayTop : nil,
            navigationObscuredTop: navigation.isActive ? navigationCardBottom : 0,
            navigationObscuredBottom: navigationObscuredBottom,
            reduceMotion: reduceMotion,
            onPlannerViewport: { plannerViewport = $0 },
            onUserCameraGesture: {
                didClaimInitialCamera = true
                recenterTaps = 0
                cancelPlannerLocation()
            },
            claimPlannerLocation: { id, fix in
                guard model.page == page, plannerLocationAvailable, scenePhase == .active else { return false }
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

    /// 底部面板卡片露在屏幕上那条边在「map」坐标系里的位置：浮层按钮贴它上方 `gap`。
    /// 只给「地图让指南针」（`plannerRecenterTop`）算重叠用，量到的布局值就够，
    /// 不需要每帧 presentation 值——按钮本身的定位在 `placeRecenterButton` 里每 tick 直写。
    private var plannerPanelTop: CGFloat? {
        guard !isWideLayout, isPlannerSheetPresented, sheetHeight > 0 else { return nil }
        let top = panelTopGlobal
        guard top > 0 else { return nil }
        return top - mapTopGlobal
    }

    /// 浮层上边缘距地图顶的距离。按钮常在，压到指南针时钉在指南针下方，不再有隐藏一档。
    /// 这个数从地图顶起算，用来给「地图让指南针」刷 Compass 的位置；按钮本身由
    /// `placeRecenterButton` 每 tick 直写 frame，不经这里的布局。
    private var recenterOverlayTop: CGFloat {
        RecenterOverlayLayout.topInset(panelTop: plannerPanelTop, safeTop: plannerViewport?.safeArea.top ?? 0,
                                       wideLayout: isWideLayout)
    }

    /// 面板 reporter 同一 tick 里读面板 presentation top（窗口坐标）后调用：把按钮的 hosting
    /// view 的 frame 写到地图坐标系的同一位置，读和写同频、不经 @State。
    /// 这就修了 120Hz 真机上按钮一读一写慢半拍追面板的抖（模拟器 19fps 看不出来）。
    private func placeRecenterButton(panelTopWindow: CGFloat) {
        guard !isWideLayout, isPlannerSheetPresented,
              let container = recenterPlacement.container, let host = recenterPlacement.host,
              mapTopGlobal > 0 else { return }
        let panelTop = panelTopWindow - mapTopGlobal
        let inset = RecenterOverlayLayout.topInset(
            panelTop: panelTop,
            safeTop: plannerViewport?.safeArea.top ?? 0,
            wideLayout: isWideLayout
        )
        let size = RecenterOverlayLayout.buttonSize
        let trailing = RecenterOverlayLayout.trailing
        // hosting view 的 container 铺满地图，frame 就是地图坐标；按钮贴地图右上角外侧。
        let width = container.bounds.width
        let x = width > 0 ? width - trailing - size : 0
        guard host.frame.origin != CGPoint(x: x, y: inset) else { return }
        host.frame = CGRect(x: x, y: inset, width: size, height: size)
    }

    /// 面板顶边上方放不下（小屏运动设置退到 .large）：按钮改落到设置页标题行右侧的空位。
    private var showsRecenterInsidePanel: Bool { false }

    /// 设置页标题行右侧的「回到原位」；不落在这里时保持那颗 44×44 的空位。
    private var panelHeaderAccessory: AnyView? {
        guard showsRecenterInsidePanel, showsRecenterButton else { return nil }
        return AnyView(plannerLocationButton)
    }


    /// 导航右侧三颗按钮：从下往上「回到当前位置」「地图模式」「音量」，整列贴面板上沿。
    private var navigationButtonColumn: some View {
        VStack(spacing: NavigationButtonColumnLayout.spacing) {
            VoiceVolumeControl(announcer: navigation.announcer)
            NavigationMapModeButton(mode: navigationMapMode) {
                withAnimation(motion) { navigationMapMode = navigationMapMode.toggled }
            }
            NavigationLocateButton(mode: navigationCamera.mode, action: { navigationCamera.tapLocate() })
        }
    }

    /// 面板卡片顶边在「map」坐标系里的位置。拖动中读窗口里的 presentation 位置，`onGeometryChange` 当兜底。
    private var navigationPanelTop: CGFloat? {
        guard navigation.isActive, mapHeight > 0 else { return nil }
        let top = navigationPanelTopWindow ?? navigationPanelTopGlobal
        guard top > 0 else { return nil }
        return top - mapTopGlobal
    }

    /// 竖列底边距地图底的距离：最下一颗离面板上沿永远 20，面板一动就跟着走。
    private var navigationButtonColumnBottom: CGFloat {
        NavigationButtonColumnLayout.bottomInset(
            panelTop: navigationPanelTop, mapHeight: mapHeight, bottomSafeArea: bottomSafeInset
        )
    }

    /// 总览取景要让出的底部高度：面板在地图里挡住多高。
    ///
    /// 用档位高度算的稳定值，不用每帧读到的面板上沿。面板是 sheet，进场那 0.4 秒
    /// 它一路滑上来，每帧读数都不一样，跟着改边距等于每帧让跟随模式重新居中一次——
    /// 屏幕上是地图在抖（12-09 三球报的就是这个）。按钮列仍然读每帧值，它要跟手。
    private var navigationObscuredBottom: CGFloat {
        guard navigation.isActive else { return 0 }
        let detent = isNavigationPanelExpanded ? panelExpandedHeight : panelCollapsedHeight
        return NavigationPanelLayout.obscuredBottom(
            detentHeight: detent,
            bottomSafeArea: bottomSafeInset,
            screenHeight: panelScreenHeight,
            mapTop: mapTopGlobal,
            mapHeight: mapHeight
        )
    }

    /// 12-08 三球：按钮常在，不再因为「位置和比例尺都对得上」自动隐藏。
    private var showsRecenterButton: Bool {
        plannerLocationAvailable && scenePhase == .active && startTransition == nil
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
        case .none:
            break
        case .hidden:
            // 按钮常在：位置和比例尺都对得上时，点一下也摆正一次，免得按了没反应。
            cancelPlannerLocation()
            requestPlannerLocation()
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

    private func depart(on route: RouteCandidate) {
        guard let context = model.navigationContext(for: route) else { return }
        model.selectRoute(route)
        activeContext = context
        model.recordRecent(context.destination)
        navigationPanelDetent = .height(panelCollapsedHeight)
        navigation.start(context: context, currentLocation: model.preciseOrigin)
    }

    private func chooseDestination(_ place: Place) {
        guard model.canChooseDestination else {
            // 起点要用当前位置时，第一次点「去这里」才弹系统定位授权。
            if model.manualOrigin == nil, location.authorizationStatus == .notDetermined {
                awaitAuthorization(for: .place(place))
                location.requestAuthorizationIfNeeded()
            }
            return
        }
        choose(place)
    }

    /// 大头针下的「去这里」：位置还没到手时先要授权，允许后接着把这一按做完。
    private func choosePinDestination() {
        guard model.canChoosePin else {
            if model.manualOrigin == nil, location.authorizationStatus == .notDetermined {
                awaitAuthorization(for: .pin)
                location.requestAuthorizationIfNeeded()
            }
            return
        }
        choose(model.pinPlace)
    }

    /// 授权回来、位置就绪（大头针选点还要等地图停稳）才执行；条件没齐就继续等，由超时丢弃。
    private func resumeAwaitingChoice() {
        guard let choice = choiceAwaitingAuthorization, model.page == .home, model.canChooseDestination else { return }
        switch choice {
        case .place(let place):
            clearAwaitingAuthorization()
            choose(place)
        case .pin:
            guard model.canChoosePin else { return }
            clearAwaitingAuthorization()
            choose(model.pinPlace)
        }
    }

    private func awaitAuthorization(for choice: AwaitingChoice) {
        choiceAwaitingAuthorization = choice
        // 位置一到，地图不要自己跳走：用户点的是眼前这根大头针。
        didClaimInitialCamera = true
        awaitingAuthorizationTask?.cancel()
        // 用户一直不答、或只给了模糊位置：不无限挂着，到点丢弃。
        awaitingAuthorizationTask = Task {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            choiceAwaitingAuthorization = nil
        }
    }

    private func clearAwaitingAuthorization() {
        awaitingAuthorizationTask?.cancel()
        awaitingAuthorizationTask = nil
        choiceAwaitingAuthorization = nil
    }

    /// 点搜索结果：收起键盘、面板回到 200 露出搜索，大头针移到该地点；不进运动设置。
    private func focusSearchResult(_ place: Place) {
        guard model.page == .home else { return }
        isDestinationFocused = false
        if sheetDetent == .large { sheetDetent = fallbackDetent }
        // 正在「回到原位」的那次请求让位给用户刚选的地点。
        cancelPlannerLocation()
        didClaimInitialCamera = true
        centerTarget = place.coordinate
        pickerFocusRequest += 1
        withAnimation(motion) { model.focus(place) }
    }

    /// 点一条最近使用：先把地图移到该地点，停一拍再进运动设置。两个动作都发生，地图先动。
    private func chooseDestinationRecent(_ place: Place) {
        guard model.canChooseDestination, model.page == .home else {
            // 定位没就绪：走大头针那条流程，就绪后进设置。
            chooseDestination(place)
            return
        }
        isDestinationFocused = false
        if sheetDetent == .large { sheetDetent = fallbackDetent }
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
        withAnimation(motion) { model.choose(place) }
    }

    /// 运动设置里点返回：回到首页，已选地点和时长保留。地图停在刚才的地点。
    private func closeRoutePage() {
        if let place = model.selectedPlace?.coordinate { centerTarget = place }
        withAnimation(motion) { model.backToHome() }
    }

    /// 运动设置里点「开始」：先抓取整屏快照与按钮坐标，随后把按钮切到「规划中」，同时启动算路与全屏聚拢。
    private func confirmSettings(source: CGRect?) {
        guard startTransitionPresentation == nil, model.page == .settings, model.canConfirmSettings else { return }
        let startedAt = Date.now
        let reduceMotion = self.reduceMotion
        let capture = !reduceMotion ? startTransitionSurface.captureInitial(fallbackSource: source) : nil

        let renderer: LiquidGlassSweepMetalRenderer?
        if let capture, let buttonRect = capture.source, let metalRenderer = LiquidGlassSweepMetalRenderer() {
            metalRenderer.configure(
                viewportSize: capture.windowBounds.size,
                scale: capture.scale,
                buttonRect: buttonRect,
                screenCornerRadius: capture.screenCornerRadius,
                oldImage: capture.image
            )
            renderer = metalRenderer
        } else {
            renderer = nil
        }

        let transition = StartTransition(
            reduceMotion: reduceMotion,
            captureAvailable: renderer != nil && capture?.source != nil,
            startedAt: startedAt
        )
        let presentation = StartTransitionPresentation(
            transition: transition,
            capture: capture,
            renderer: renderer,
            buttonDriver: startButtonDriver,
            initialDepartureCount: model.departureCount
        )

        let didPresent = startTransitionSurface.present(
            capture: transition.usesSweep ? capture : nil,
            interaction: .modal,
            onWaveTouchSkip: { [weak presentation] in
                guard let presentation, startTransitionPresentation === presentation else { return }
                skipRunningStartWave(presentation)
            },
            onInvalidated: { [weak presentation] in
                guard let presentation, startTransitionPresentation === presentation else { return }
                abortStartTransitionOnInvalidation(presentation)
            },
            content: {
                StartTransitionView(presentation: presentation, cancel: cancelStartTransition)
            }
        )

        if didPresent {
            startButtonDriver.setState(.pending, animated: !reduceMotion, at: startedAt)
            startTransitionPresentation = presentation
            withoutStartAnimation { model.confirmSettings() }
        } else {
            withAnimation(motion) { model.confirmSettings() }
        }
    }

    private func driveStartTransition(_ presentation: StartTransitionPresentation) async {
        var didEnableTouchSkip = false
        var didSuppressUIKitSheetAnimation = false
        func restoreUIKitAnimationsIfNeeded() {
            if didSuppressUIKitSheetAnimation {
                didSuppressUIKitSheetAnimation = false
                UIView.setAnimationsEnabled(true)
            }
        }
        defer { restoreUIKitAnimationsIfNeeded() }

        while !Task.isCancelled, startTransitionPresentation === presentation {
            if model.departureCount > presentation.initialDepartureCount,
               model.selectedRoute != nil,
               presentation.transition.routeReadyAt == nil {
                presentation.transition.routeReady(at: .now)
            }
            if model.page == .failed, presentation.transition.releaseReason == nil {
                restoreUIKitAnimationsIfNeeded()
                beginFailedStartRelease(presentation)
            }

            let now = Date.now
            if presentation.transition.shouldMountNavigation(at: now), !presentation.didMountNavigation {
                // SwiftUI `.sheet(isPresented:)` 在下一次事务提交时才真正调用 UIKit `present`；
                // 在不透明过场窗口遮挡期间短暂关闭 UIKit 动画，让导航底栏一步到位就绪，避免 0.5~0.9s 尾段冻结。
                if presentation.transition.usesSweep, UIView.areAnimationsEnabled {
                    didSuppressUIKitSheetAnimation = true
                    UIView.setAnimationsEnabled(false)
                }
                mountNavigationUnderOverlay(presentation)
                if !presentation.didMountNavigation {
                    restoreUIKitAnimationsIfNeeded()
                }
            }

            if presentation.didMountNavigation, presentation.transition.navigationPresentedAt == nil {
                let navReady = isWideLayout || (navigationPanelSettled && panelReadingsHeight > 0)
                let timedOut = presentation.transition.snapEndElapsed.map {
                    now.timeIntervalSince(presentation.transition.startedAt) >= $0 + StartTransition.navigationMountCapSeconds
                } ?? false
                if navReady || timedOut {
                    restoreUIKitAnimationsIfNeeded()
                    if let capture = presentation.capture,
                       let revealedImage = startTransitionSurface.captureRevealedWindow(matching: capture) {
                        presentation.renderer?.setRevealedImage(revealedImage)
                    }
                    presentation.transition.navigationPresented(at: .now)
                }
            }

            let phase = presentation.transition.phase(at: .now)
            switch phase {
            case .runningWave:
                presentation.triggerWavePulseIfNeeded(at: .now)
                if !didEnableTouchSkip {
                    didEnableTouchSkip = true
                    startTransitionSurface.updateInteraction(.skipWavePassThrough)
                }
            case .entering:
                completeStartTransitionToNavigation(presentation)
                return
            case .cancelled:
                dismissStartTransitionOverlay()
                return
            case .failed:
                dismissStartTransitionOverlay()
                withoutStartAnimation { model.returnToSettingsPreservingError() }
                return
            case .waiting, .snapping, .awaitingNavigation, .releasing:
                break
            }

            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func mountNavigationUnderOverlay(_ presentation: StartTransitionPresentation) {
        UIView.performWithoutAnimation {
            withoutStartAnimation {
                startTransitionCovered = true
                navigationPanelTopWindow = nil
                navigationPanelSettled = isWideLayout
            }
            if !isWideLayout {
                startTransitionSurface.dismissPresentedSheetImmediatelyIfNeeded()
            }
            withoutStartAnimation {
                if let route = model.selectedRoute {
                    depart(on: route)
                    presentation.didMountNavigation = navigation.isActive
                }
            }
        }
        if !presentation.didMountNavigation {
            beginFailedStartRelease(presentation)
        }
    }

    private func completeStartTransitionToNavigation(_ presentation: StartTransitionPresentation) {
        if !presentation.didMountNavigation, let route = model.selectedRoute {
            withoutStartAnimation { depart(on: route) }
        }
        let fadeOut = !presentation.transition.usesSweep
        if fadeOut { presentation.frozenAt = .now }
        startButtonDriver.resetToIdle(animated: false)
        startTransitionSurface.dismiss(duration: fadeOut ? StartTransition.fadeSeconds : 0)
        withoutStartAnimation {
            startTransitionPresentation = nil
            startTransitionCovered = false
        }
    }

    private func skipRunningStartWave(_ presentation: StartTransitionPresentation) {
        presentation.transition.skipWave(at: .now)
        completeStartTransitionToNavigation(presentation)
    }

    /// 「规划中」期间点左上角返回：取消算路，聚拢在 0.22s 内平滑回弹到 0，按钮切回「开始」。
    private func cancelStartTransition() {
        guard let presentation = startTransitionPresentation,
              !presentation.didMountNavigation,
              presentation.transition.phase(at: .now) == .waiting else { return }
        let now = Date.now
        withoutStartAnimation { model.cancelCalculation() }
        startButtonDriver.resetToIdle(animated: !reduceMotion, at: now)
        presentation.transition.beginRelease(.cancelled, at: now)
    }

    private func beginFailedStartRelease(_ presentation: StartTransitionPresentation) {
        guard !presentation.didMountNavigation, presentation.transition.releaseReason == nil else { return }
        let now = Date.now
        startButtonDriver.resetToIdle(animated: !reduceMotion, at: now)
        presentation.transition.beginRelease(.failed, at: now)
    }

    private func abortStartTransitionOnInvalidation(_ presentation: StartTransitionPresentation) {
        if !presentation.didMountNavigation, let route = model.selectedRoute, model.page == .home {
            withoutStartAnimation { depart(on: route) }
        } else if !presentation.didMountNavigation, model.page == .failed {
            withoutStartAnimation { model.returnToSettingsPreservingError() }
        }
        startButtonDriver.resetToIdle(animated: false)
        dismissStartTransitionOverlay()
    }

    private func dismissStartTransitionOverlay() {
        startTransitionSurface.dismiss(duration: 0)
        withoutStartAnimation {
            startTransitionPresentation = nil
            startTransitionCovered = false
        }
    }

    private func withoutStartAnimation(_ perform: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, perform)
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
    private func finishNavigation() {
        guard navigation.isActive else { return }
        // 若定位已判定到达，即使点按先于 onChange 被处理，也按到达记录。
        let arrived = navigation.state == .arrived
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
                targetPaceSecondsPerKilometer: context.targetPaceSecondsPerKilometer,
                endedAt: .now,
                startedAt: navigation.startedAt ?? .now
            )
            endCard = makeEndCard(summary: summary)
            // 满 5 分钟才入历史；文件可能有几 MB，放到后台写。写失败只少一条历史，不打扰用户。
            if let record = HistoryRecord(summary: summary) {
                Task.detached(priority: .utility) { try? HistoryStore().append(record) }
            }
        }
        navigation.stop()
    }

    /// 抽文案、判断节日。
    private func makeEndCard(summary: WorkoutSummary) -> EndCardSession {
        let variant = EndCardVariant(elapsedSeconds: summary.elapsedSeconds)
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = .current
        let holiday = EndCardHolidayDetector.holiday(on: summary.endedAt, gregorian: gregorian, lunar: lunar)
        var generator = SystemRandomNumberGenerator()
        let line = endCardPicker.draw(variant: variant, holiday: holiday, using: &generator)
        return EndCardSession(summary: summary, line: line)
    }

    /// 小结点"完成"：收起小结，回到选点页并清空已选地点，地图停在刚才的终点。
    private func finishSummary() {
        endCard = nil
        activeContext = nil
        // 小结之后回到选点页：大头针回到用户现在的位置（不是刚才的终点）。
        withAnimation(motion) { model.closeRoutePage() }
        if let origin { centerTarget = origin } else if let mapCenter { centerTarget = mapCenter }
    }
}

private struct SearchKey: Equatable {
    let query: String
    let manualOrigin: Coordinate?
}

/// 按钮底：系统玻璃，和导航里那两颗圆钮同一套；开启「减弱透明度」时退回实底，保住对比度。
/// 触发系统定位授权的那一按：允许后执行一次就清掉。
private enum AwaitingChoice {
    case place(Place)
    case pin
}

struct RecenterButtonSurface: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background { Circle().fill(Color(uiColor: .systemBackground)) }
        } else {
            content.glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

enum RecenterButtonState: Equatable {
    /// 可点。
    case ready
    /// 权限被拒或定位关闭：图标变淡，但仍可点，点一下重试。
    case unavailable
}

/// 浮在地图上的「回到当前位置」圆形按钮：点下就动镜头，不转圈、不禁用。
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
                .modifier(RecenterButtonSurface(reduceTransparency: reduceTransparency))
                .contentShape(Circle())
        }
        .foregroundStyle(state == .ready ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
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

private struct PinGeocodeKey: Equatable {
    let center: Coordinate?
    let isMoving: Bool
    let enabled: Bool
}
