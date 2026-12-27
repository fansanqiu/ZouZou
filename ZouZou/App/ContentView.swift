import SwiftUI
import MapKit
import CoreLocation


struct ContentView: View {
    /// 最低高度：选点页露出搜索框和最近使用。
    private static let peekDetent = PresentationDetent.height(PlannerMapViewport.collapsedPickerSheetHeight)
    private static let sheetDetents: Set<PresentationDetent> = [peekDetent, .large]
    nonisolated private static let mapSpace = "map"
    /// 点最近使用后，镜头先移到该地点再进运动设置的间隔。
    private static let recentChoiceLead: Duration = .milliseconds(350)

    @State private var model: PlannerModel
    @State private var location: LocationService
    /// 首页定位动作被权限或系统定位开关挡住时的提示。
    @State private var locationBlockedError: PlannerLocationError?
    @State private var navigation: NavigationController
    /// 选点页地图最近一次停下时的中心（大头针所在位置）。
    @State private var mapCenter: Coordinate?
    /// 选点页的镜头目标：首次定位到当前位置，从路线页返回时回到终点。
    @State private var centerTarget: PickerCameraTarget?
    /// 每次主动聚焦加一，即使目标坐标和上次一样也要响应。
    @State private var pickerFocusRequest = 0
    @State private var pickerRecenterIsApproximate: Bool?
    @State private var isWaitingForRecenter = false
    @State private var recenterError: AppError?
    @State private var recenterPlacement = RecenterButtonPlacement()
    @State private var isWideLayout = false
    @State private var showingUserCenter = false
    @FocusState private var isDestinationFocused: Bool
    /// 从哪条路线出发；结束时用它的终点名判断是否绕圈。
    @State private var activeContext: NavigationContext?
    /// 结束或到达后的小结；显示期间不弹选点面板。
    @State private var endCard: EndCardSession?
    /// 结束导航那一刻的 `origin` 快照：若小结期间定位又更新了，点「完成」时用新位置，否则保留导航结束时的精确位置。
    @State private var originAtNavigationFinish: Coordinate?
    /// 文案抽取的历史：只在本次运行里保存，不重复最近几条。
    @State private var endCardPicker = EndCardPicker()
    /// 导航面板分段：显示地图 / 隐藏地图。隐藏地图整屏盖住地图，只继续计时。
    @State private var navigationMapMode: NavigationPanelMode = .showsMap
    /// 隐藏地图到点提醒：通知排定 / 取消。
    @State private var reminder: HiddenMapReminderCoordinator

    @State private var sheetDetent: PresentationDetent = Self.peekDetent
    /// 面板、地图和屏幕的几何：量到的数写进这里，高度与边距也从这里读。
    @State private var geometry = PanelGeometry()
    @State private var navigationPanel = NavigationPanelPresentation()
    /// 导航地图镜头：跟随 / 总览 / 偏离默认视角；移动、旋转或缩放后 9 秒自动回正，点击立即回正。
    @State private var navigationCamera = NavigationCameraMachine()
    /// 每次导航手势结束加一，驱动 9 秒自动回到默认视角的计时任务。
    @State private var navigationGestureEnds = 0
    /// 点「去这里」触发了系统定位授权：只记这一个动作，授权回来执行一次就清掉；拒绝或超时丢弃。
    /// 大头针记的是「哪个大头针」而不是那一刻的坐标：授权期间地图可能被移到新位置。
    @State private var choiceAwaitingAuthorization: AwaitingChoice?
    @State private var awaitingAuthorizationTask: Task<Void, Never>?
    /// 点一条最近使用后等镜头先动的那一拍；连点只算后一次。
    @State private var recentChoiceTask: Task<Void, Never>?
    /// 通用液态聚拢与蓝色粒子波浪协调器（供运动设置「开始」、导航「换一条」及任意按钮复用）。
    @State private var sweepCoordinator = LiquidGlassSweepCoordinator()
    private var isSettingsStartSweepActive: Bool {
        sweepCoordinator.isActive(for: LiquidGlassSweepID.settingsStart)
    }
    private var startTransition: StartTransition? {
        isSettingsStartSweepActive ? sweepCoordinator.activeTransition : nil
    }
    /// 过场已在覆盖层底下挂载实时导航：到这一步才撤运动设置面板、清规划候选路线。
    @State private var startTransitionCovered = false
    @Environment(\.appLanguage) private var navigationLanguage
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var planningLanguage
    @Environment(\.locale) private var locale

    init() {
        // 定位和地图读同一个 LocationService：这里建一次，两边共用。
        let location = LocationService()
        _location = State(initialValue: location)
        _model = State(initialValue: PlannerModel())
        _navigation = State(initialValue: NavigationController(rerouter: { request in
            try await RoutePlanner().plan(request).recommended
        }))
        _reminder = State(initialValue: HiddenMapReminderCoordinator(
            scheduler: UserNotificationScheduler()
        ))
    }

    private var origin: Coordinate? { model.origin }
    private var picker: DestinationPickerState { model.picker }
    private var isPickingDestination: Bool { model.page == .home && !navigation.isActive && model.plan == nil }
    private var summary: HistoryRecord? { endCard?.summary }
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
    private var isSportSettingsPresented: Bool {
        !navigation.isActive && !startTransitionCovered && (model.page == .settings || isStartTransitionOpening)
    }
    private var isPlannerSheetPresented: Bool {
        !isWideLayout && showsPlanner
    }
    private var showsPlanner: Bool {
        !navigation.isActive && summary == nil && !startTransitionCovered
            && (isPickingDestination || isSportSettingsPresented)
    }
    /// 规划地图此刻可交互：不在导航或小结里，且 App 在前台。
    private var plannerMapInteractive: Bool {
        !navigation.isActive && summary == nil && scenePhase == .active
            && !isSportSettingsPresented && !showingUserCenter
    }
    private var canRecenter: Bool {
        isPickingDestination && plannerMapInteractive && (isWideLayout || sheetDetent != .large)
    }
    private var recenterLocationBlock: PlannerLocationError? {
        let error = PlannerLocationError(blocked: location.state)
        return error == .preciseRequired ? nil : error
    }
    private var showsLocationNoticeButton: Bool {
        canRecenter && model.locationNotice != nil
    }

    /// 算路中或失败：内容显示在地图上的卡片里，不弹面板。
    private var isCalculating: Bool { model.page == .calculating || model.page == .failed }
    /// 路线页把规划错误显示在列表里，不弹窗。
    private var modelAlertMessage: String? {
        switch model.page {
        case .calculating, .failed: nil
        case .home: model.errorMessage(language: planningLanguage) ?? picker.errorMessage(language: planningLanguage)
        case .settings: model.errorMessage(language: planningLanguage)
        }
    }
    private var hasError: Bool {
        recenterError != nil || modelAlertMessage != nil || location.error != nil || navigation.errorMessage != nil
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
        .liquidGlassSweepRoot(sweepCoordinator)
        .sheet(item: settingsPresentation(inWideLayout: true), content: settingsSheet)
        .overlay {
            if let endCard {
                SummaryView(session: endCard, done: { finishSummary() })
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: endCard?.variant == .unsuccessful ? 0.2 : 0.3), value: summary)
        // While the planner sheet is up, the sheet hosts this alert instead.
        .modifier(ErrorAlert(isPresented: !isPlannerSheetPresented && !isSportSettingsPresented && hasError,
                             message: errorText, dismiss: clearErrors,
                             plannerError: isPlannerSheetPresented ? nil : locationBlockedError,
                             dismissPlannerError: { locationBlockedError = nil },
                             settings: openAppSettings))
    }

    private var sensoryContent: some View {
        layoutContent
        .onChange(of: navigationLanguage, initial: true) { _, language in
            navigation.language = language
        }
        // 到达终点（绕圈回到起点 30 米内）：自动进入小结。
        .onChange(of: navigation.state) { _, state in
            if state == .arrived { finishNavigation(preservingArrivalAnnouncement: true) }
        }
        // 过场鼓点律动接管期间，抑制旧的算路成功与导航启动触感，避免打断律动。
        .sensoryFeedback(.success, trigger: model.plan?.recommendedRouteID) { _, id in
            id != nil && !sweepCoordinator.ownsHaptics(for: LiquidGlassSweepID.settingsStart)
        }
        .sensoryFeedback(.selection, trigger: model.selectedPlace)
        .sensoryFeedback(.error, trigger: hasError) { _, isShowing in isShowing }
        .sensoryFeedback(trigger: navigation.state) { old, new in
            guard (old, new) == (.idle, .navigating),
                  !sweepCoordinator.ownsHaptics(for: LiquidGlassSweepID.settingsStart) else { return nil }
            return .start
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
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { geometry.windowHeight = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { geometry.topSafeInset = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { geometry.bottomSafeInset = $0 }
        // 首次启动直接显示首页；定位授权只在实际需要当前位置时请求。
        .onChange(of: location.state, initial: true) { _, state in
            model.locationState = state
            if let target = picker.takeInitialCameraTarget(for: state) { centerTarget = target }
            resumeRecenter()
        }
        .onChange(of: canRecenter) { _, available in
            if !available { isWaitingForRecenter = false }
        }
        .task(id: isWaitingForRecenter && location.authorizationStatus != .notDetermined) {
            guard isWaitingForRecenter, location.authorizationStatus != .notDetermined else { return }
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            guard isWaitingForRecenter, canRecenter else { return }
            isWaitingForRecenter = false
            recenterError = .recenterLocationUnavailable
        }
        .onChange(of: location.authorizationStatus) { _, status in
            if status == .denied || status == .restricted { clearAwaitingAuthorization() }
        }
        // 授权通过、位置到手后，把刚才那一按接着做完，只做一次。
        .onChange(of: model.canChooseDestination) { _, _ in resumeAwaitingChoice() }
        .onChange(of: model.canChoosePin) { _, _ in resumeAwaitingChoice() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // 从设置回来时系统定位服务开关可能变了，后台重查一次。
                location.refreshLocationServicesEnabled()
                resumeRecenter()
            } else if phase == .background {
                isWaitingForRecenter = false
            }
        }
        .task(id: PinGeocodeKey(center: picker.lastMapCenter, isMoving: picker.isPinMoving,
                                enabled: picker.isActive, pointOfInterestRevision: picker.pointOfInterestRevision)) {
            await picker.updatePinName()
        }
        .onChange(of: model.page) { _, page in
            if page == .home { location.refreshLocationServicesEnabled() }
        }
        // 搜索可用模糊位置。无定位时，按用户浏览后停稳的大头针偏置。
        .task(id: model.searchKey) {
            await picker.search(near: model.pickerSearchOrigin)
        }
        .onChange(of: navigation.isActive) { _, isActive in
            if isActive {
                navigationCamera = NavigationCameraMachine()
                navigationGestureEnds = 0
            }
            // 导航结束回到显示地图；隐藏地图只存在于导航中。
            if !isActive { navigationMapMode = .showsMap }
            syncHiddenMap()
        }
        .task(id: navigation.isActive && navigationCamera.mode.isManual ? navigationGestureEnds : -1) {
            guard navigation.isActive, navigationCamera.mode.isManual else { return }
            do { try await Task.sleep(for: .seconds(NavigationCameraMachine.idleSeconds)) } catch { return }
            guard navigation.isActive else { return }
            navigationCamera.returnToDefaultIfIdle(at: .now)
        }
        // 切到隐藏地图：停止路线匹配与转向播报，只继续计时；切回恢复导航。
        .onChange(of: navigationMapMode) { _, _ in
            syncHiddenMap()
        }
        // 算路成功：过场仍在时由通用协调器接管何时挂载导航；没有过场时直接出发。
        .onChange(of: model.departureCount) { _, _ in
            guard let route = model.selectedRoute else { return }
            isDestinationFocused = false
            if !isSettingsStartSweepActive, !navigation.isActive {
                depart(on: route)
            }
        }
    }

    // MARK: - Layouts

    /// iPhone portrait: the planner floats over the map in a resizable sheet.
    private var compactLayout: some View {
        navigationPanelPresentation
            .sheet(isPresented: Binding(
                get: { isPlannerSheetPresented },
                set: { _ in }
            )) {
                plannerSheet
            }
    }

    /// Landscape and wide windows: map and form side by side.
    private var wideLayout: some View {
        HStack(spacing: 0) {
            navigationPanelPresentation
                .frame(minWidth: 360, maxWidth: .infinity)

            if showsPlanner {
                NavigationStack {
                    homePanel
                        .navigationBarTitleDisplayMode(.inline)
                }
                .frame(minWidth: 360, maxWidth: 480)
                .transition(slide(from: .trailing))
            }
        }
        .animation(motion, value: navigation.isActive)
    }

    private var homePanel: some View {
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
    }

    private enum SettingsPage: String, Identifiable {
        case general, sport

        var id: Self { self }
    }

    // Present from the home sheet on iPhone and from the root when home is a sidebar.
    private func settingsPresentation(inWideLayout: Bool) -> Binding<SettingsPage?> {
        Binding(
            get: {
                guard isWideLayout == inWideLayout else { return nil }
                if isSportSettingsPresented { return .sport }
                return showingUserCenter ? .general : nil
            },
            set: { page in
                guard page == nil, isWideLayout == inWideLayout else { return }
                if showingUserCenter {
                    showingUserCenter = false
                } else if model.page == .settings, !isSettingsStartSweepActive {
                    closeSportSettings()
                }
            }
        )
    }

    @ViewBuilder
    private func settingsSheet(_ page: SettingsPage) -> some View {
        switch page {
        case .general:
            UserCenterSheet()
                .settingsSheetPresentation()
        case .sport:
            sportSettingsSheet
        }
    }

    private var sportSettingsSheet: some View {
        NavigationStack {
            SportSettingsView(
                model: model,
                close: closeSportSettings,
                confirm: confirmSettings,
                sweepCoordinator: sweepCoordinator
            )
        }
        .presentationDetents([.height(SettingsSheetLayout.sportSettingsHeight)])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .interactiveDismissDisabled(isSettingsStartSweepActive)
        .modifier(ErrorAlert(isPresented: isSportSettingsPresented && model.page == .settings && hasError,
                             message: errorText, dismiss: clearErrors,
                             plannerError: locationBlockedError, dismissPlannerError: { locationBlockedError = nil },
                             settings: openAppSettings,
                             retry: model.canRetryFromSettings ? { withAnimation(motion) { model.retry() } } : nil))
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

    /// 首页 44pt 设置图标：打开设置页。
    private func showUserCenter() {
        recentChoiceTask?.cancel()
        showingUserCenter = true
    }

    /// 搜索态右上关闭：退出搜索、收起键盘，面板从全高回落到选点档。
    private func closeSearch() {
        isDestinationFocused = false
        picker.exitSearch()
        if sheetDetent == .large { sheetDetent = Self.peekDetent }
    }

    /// 用户从搜索态下拉到收起档时退出搜索。选中地点时由代码直接设置 `sheetDetent`。
    private var plannerDetentSelection: Binding<PresentationDetent> {
        Binding(
            // Keep the map visible underneath the modal and restore the user's home detent on close.
            get: { isSportSettingsPresented ? Self.peekDetent : sheetDetent },
            set: { detent in
                guard !isSportSettingsPresented else { return }
                let pulledDownFromSearch = model.page == .home && sheetDetent == .large && detent == Self.peekDetent
                    && PickerLayout.isInSearch(isFocused: isDestinationFocused, query: picker.destinationQuery)
                sheetDetent = detent
                if pulledDownFromSearch {
                    isDestinationFocused = false
                    picker.exitSearch()
                }
            }
        )
    }

    private var plannerSheet: some View {
        homePanel
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { geometry.sheetHeight = $0 }
            .background {
                if isPickingDestination {
                    SheetTopReporter(onChange: recenterPlacement.place)
                        .onDisappear { recenterPlacement.place(sheetTop: nil) }
                }
            }
            .presentationDetents(Self.sheetDetents, selection: plannerDetentSelection)
            .presentationBackgroundInteraction(.enabled(upThrough: Self.peekDetent))
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled(true)
            .onChange(of: isDestinationFocused) { _, focused in
                if focused { sheetDetent = .large }
            }
            .sheet(item: settingsPresentation(inWideLayout: false), content: settingsSheet)
            .modifier(ErrorAlert(isPresented: !isSportSettingsPresented && hasError, message: errorText, dismiss: clearErrors,
                                 plannerError: locationBlockedError, dismissPlannerError: { locationBlockedError = nil },
                                 settings: openAppSettings))
    }

    // MARK: - Navigation panel

    /// 「设置时长」：隐藏地图的到点提醒按它算，舞台和权限弹窗共用一个数。
    private var hiddenMapDurationSeconds: TimeInterval {
        activeContext?.targetDurationSeconds ?? navigation.route?.durationSeconds ?? 0
    }

    /// 导航中把面板当系统原生 sheet 弹出来；结束导航就一起收掉，地图回到显示地图档。
    private var navigationPanelPresentation: some View {
        mapLayer
            .sheet(isPresented: Binding(get: { navigation.isActive }, set: { _ in })) {
                NavigationPanelSheet(
                    presentation: navigationPanel,
                    geometry: geometry,
                    includesTurnCard: navigationMapMode != .hidesMap,
                    navigation: navigation,
                    reminder: reminder,
                    reminderDurationSeconds: hiddenMapDurationSeconds,
                    finish: { finishNavigation() },
                    sweepCoordinator: sweepCoordinator
                )
            }
    }

    // MARK: - Map

    private var plannerSheetHeight: CGFloat {
        if isSportSettingsPresented { return SettingsSheetLayout.sportSettingsHeight }
        return isPlannerSheetPresented ? geometry.sheetHeight : 0
    }

    private var mapLayer: some View {
        mapView
        .accessibilityLabel(planningLanguage.string("map.route_map", defaultValue: "路线地图", table: "Planning"))
        .accessibilityHint(isPickingDestination
            ? planningLanguage.string("map.pick_destination_hint", defaultValue: "拖动地图，把大头针移到终点", table: "Planning")
            : planningLanguage.string("map.route_hint", defaultValue: "显示起点、终点和路线", table: "Planning"))
        .ignoresSafeArea(.container, edges: isWideLayout ? [] : .all)
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // 隐藏地图：整屏用系统背景色盖住地图与路线，只留面板继续计时。
        .overlay {
            if navigation.isActive, navigationMapMode == .hidesMap {
                HiddenMapStage(
                    navigation: navigation,
                    reminder: reminder,
                    durationSeconds: hiddenMapDurationSeconds,
                    topInset: geometry.topSafeInset,
                    onNeedsPermission: { navigationPanel.showsReminderPermission = true }
                )
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if navigation.isActive, navigationMapMode != .hidesMap {
                    NavigationCard(navigation: navigation)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .global).maxY
                        } action: { geometry.navigationCardBottom = $0 }
                        .transition(slide(from: .top))
                }
            }
        }
        // 左侧音量与地图模式按钮：贴着底部面板上沿往上摞，面板拖动时整列跟着走。
        // 用独立子视图订阅面板每帧顶边，避免拖动 sheet 时触发 ContentView 整树及 `.sheet` 逐帧重算。
        .overlay(alignment: .bottomLeading) {
            if navigation.isActive {
                NavigationButtonColumnContainer(geometry: geometry, navigationActive: navigation.isActive, edge: .leading) {
                    navigationButtonColumn
                }
                .transition(slide(from: .bottom))
            }
        }
        // 右侧总览/导航切换按钮：贴着底部面板上沿，面板拖动时跟着走。
        .overlay(alignment: .bottomTrailing) {
            if navigation.isActive {
                NavigationButtonColumnContainer(geometry: geometry, navigationActive: navigation.isActive, edge: .trailing) {
                    NavigationLocateButton(mode: navigationCamera.mode, action: { navigationCamera.tapLocate() })
                }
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
                .frame(height: geometry.topSafeInset + 16)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .top) {
            // 算路卡片：过场 2.5 秒兜底之后（或没有过场时）浮在地图上方，算好直接进导航，8 秒算不出就原地变成失败。
            if isCalculating && startTransition == nil {
                calculatingCard
                    .padding(.top, geometry.topSafeInset)
                    .transition(slide(from: .top))
            }
        }
        .overlay(alignment: .top) {
            if showsLocationNoticeButton, let notice = model.locationNotice(language: planningLanguage) {
                locationNoticeButton(notice)
                    .padding(.top, isWideLayout ? 12 : geometry.topSafeInset + 8)
                    .transition(slide(from: .top))
            }
        }
        .overlay {
            if isPickingDestination, summary == nil, startTransition == nil {
                RecenterButtonLayer(
                    placement: recenterPlacement, isWideLayout: isWideLayout,
                    isAvailable: plannerMapInteractive,
                    isDimmed: recenterLocationBlock != nil,
                    action: tapRecenter
                )
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            geometry.mapTopGlobal = frame.minY
            geometry.mapHeight = frame.height
        }
        .coordinateSpace(.named(Self.mapSpace))
        .animation(motion, value: navigation.isActive)
        .animation(motion, value: model.page)
        .animation(reduceMotion ? nil : motion, value: showsLocationNoticeButton)
    }

    private var mapView: some View {
        let selectPointOfInterest: (@MainActor (MKMapFeatureAnnotation) -> Void)? =
            canRecenter && plannerMapInteractive ? focusPointOfInterest : nil
        return RouteMapView(
            routes: mapRoutes, selectedRouteID: mapSelectedRouteID,
            origin: mapOrigin, destination: mapDestination,
            destinationPin: model.destinationPinCoordinate,
            showsUserLocation: LocationService.shouldUpdate(authorization: location.authorizationStatus),
            showsCenterPin: isPickingDestination,
            centerPinAccessibilityName: isPickingDestination ? picker.pinAddress.resolvedName : nil,
            centerTarget: centerTarget,
            language: planningLanguage,
            pickerFocusRequest: pickerFocusRequest,
            pickerRecenterIsApproximate: pickerRecenterIsApproximate,
            followsUser: navigation.isActive, navigationCamera: navigationCamera.mode,
            navigationOverviewBox: navigation.route.flatMap {
                NavigationOverview.remainingBox(route: $0.coordinates, passedShapeIndex: navigation.passedShapeIndex,
                                                current: navigation.currentLocation)
            },
            navigationRouteProgress: navigation.isActive ? navigation.routeProgress : nil,
            plannerPage: model.page, isWideLayout: isWideLayout,
            plannerSheetHeight: plannerSheetHeight,
            plannerMapInteractive: plannerMapInteractive,
            navigationObscuredTop: navigation.isActive && navigationMapMode != .hidesMap ? geometry.navigationCardBottom : 0,
            navigationObscuredBottom: navigationObscuredBottom,
            reduceMotion: reduceMotion,
            onUserCameraGesture: {
                picker.claimInitialCamera()
                isWaitingForRecenter = false
            },
            onCameraMove: { picker.mapWillMove() },
            onCameraIdle: { center in
                if let center { mapCenter = center }
                picker.mapDidStop(at: center)
            },
            onSelectPointOfInterest: selectPointOfInterest,
            onSelectRoute: selectRouteOnMap,
            onNavigationGesture: navigationGesture
        )
    }

    /// 导航中移动、旋转或缩放地图：进入偏离默认视角状态，松手后重新倒数 9 秒自动回到原视角的默认视角。
    private func navigationGesture(_ phase: RouteMapView.NavigationGesture) {
        switch phase {
        case .began:
            navigationCamera.beginGesture()
        case .ended:
            navigationCamera.endGesture(at: .now)
            navigationGestureEnds += 1
        case .trackingLost:
            guard navigationCamera.mode == .following else { return }
            navigationCamera.beginGesture()
            navigationCamera.endGesture(at: .now)
            navigationGestureEnds += 1
        }
    }

    /// 导航左侧两颗按钮：从下往上「地图模式」「音量」，整列贴面板上沿。
    private var navigationButtonColumn: some View {
        VStack(spacing: NavigationButtonColumnLayout.spacing) {
            VoiceVolumeControl(announcer: navigation.announcer)
            NavigationMapModeButton(mode: navigationMapMode) {
                withAnimation(motion) { navigationMapMode = navigationMapMode.toggled }
            }
        }
    }

    /// 隔离每帧面板顶边变化对 `ContentView` 主体的刷新，只移动贴着面板上沿的按钮。
    private struct NavigationButtonColumnContainer<Content: View>: View {
        let geometry: PanelGeometry
        let navigationActive: Bool
        let edge: Edge.Set
        @ViewBuilder let content: () -> Content

        var body: some View {
            content()
                .padding(edge, NavigationButtonColumnLayout.trailing)
                .padding(.bottom, geometry.buttonColumnBottom(navigationActive: navigationActive))
        }
    }

    private var navigationObscuredBottom: CGFloat {
        navigationPanel.obscuredBottom(
            in: geometry,
            includesTurnCard: navigationMapMode != .hidesMap,
            navigationActive: navigation.isActive
        )
    }

    /// 地图正上方居中的玻璃胶囊：定位异常时显示「定位服务已关闭 >」，点击触发统一弹窗。
    private func locationNoticeButton(_ notice: LocationNotice) -> some View {
        Button {
            if let error = PlannerLocationError(blocked: model.locationState) {
                locationBlockedError = error
            }
        } label: {
            HStack(spacing: 4) {
                Text(notice.entryLabel)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .accessibilityLabel(planningLanguage.string("location.notice_accessibility_label", defaultValue: "\(notice.entryLabel)，\(notice.detail)", table: "Planning"))
        .accessibilityHint(planningLanguage.string("location.open_notice_hint", defaultValue: "查看开启定位服务的说明", table: "Planning"))
    }

    private func openAppSettings() {
        locationBlockedError = nil
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    // MARK: - Actions

    private var errorText: String {
        recenterError?.description(language: planningLanguage) ?? modelAlertMessage ?? location.error?.description(language: planningLanguage)
            ?? navigation.errorMessage ?? planningLanguage.string("error.unknown", defaultValue: "未知错误", table: "Planning")
    }

    private func clearErrors() {
        recenterError = nil
        model.clearError()
        picker.clearError()
        location.clearError()
        navigation.clearError()
    }

    private func depart(on route: RouteCandidate, defersInitialAnnouncement: Bool = false) {
        guard let context = model.navigationContext(for: route) else { return }
        model.selectRoute(route)
        activeContext = context
        model.recordRecent(context.destination)
        navigationCamera = NavigationCameraMachine()
        navigationGestureEnds = 0
        navigationPanel.collapse()
        navigation.start(
            context: context,
            currentLocation: model.preciseOrigin,
            defersInitialAnnouncement: defersInitialAnnouncement
        )
    }

    private func chooseDestination(_ place: Place) {
        isWaitingForRecenter = false
        guard model.canChooseDestination else {
            presentBlockedLocationOrAuthorize { awaitAuthorization(for: .place(place)) }
            return
        }
        choose(place)
    }

    /// 大头针下的「去这里」：位置还没到手时先要授权，允许后接着把这一按做完。
    private func choosePinDestination() {
        isWaitingForRecenter = false
        guard model.canChoosePin else {
            // 地图还在动或还没停稳：这次点击不算。
            guard picker.canAimAtDestination else { return }
            presentBlockedLocationOrAuthorize { awaitAuthorization(for: .pin) }
            return
        }
        choose(model.pinPlace)
    }

    /// 点「去这里」拿不到起点：被拒、服务关闭或只有大致位置时弹首页同一份提示；
    /// 权限还没问过就直接请求系统授权，不弹提示。
    private func presentBlockedLocationOrAuthorize(authorize: () -> Void) {
        if let error = PlannerLocationError(blocked: model.locationState) {
            locationBlockedError = error
        } else if location.authorizationStatus == .notDetermined {
            authorize()
            location.requestAuthorizationIfNeeded()
        }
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
        picker.claimInitialCamera()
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

    private func tapRecenter() {
        guard canRecenter, scenePhase == .active, !isWaitingForRecenter else { return }
        clearAwaitingAuthorization()
        recentChoiceTask?.cancel()
        picker.claimInitialCamera()
        isWaitingForRecenter = true
        resumeRecenter()
        if isWaitingForRecenter { location.requestAuthorizationIfNeeded() }
    }

    private func resumeRecenter() {
        guard isWaitingForRecenter, canRecenter, scenePhase == .active else { return }
        switch location.state {
        case .precise(let coordinate?), .approximate(let coordinate?):
            isWaitingForRecenter = false
            picker.mapWillMove()
            centerTarget = PickerCameraTarget(coordinate: coordinate)
            pickerRecenterIsApproximate = location.accuracyAuthorization == .reducedAccuracy
            pickerFocusRequest += 1
        case .denied, .restricted, .servicesOff:
            isWaitingForRecenter = false
            locationBlockedError = recenterLocationBlock
        case .notDetermined, .precise(nil), .approximate(nil):
            break
        }
    }

    /// 点搜索结果：收起键盘、面板回到 200 露出搜索，大头针移到该地点；不进运动设置。
    private func focusSearchResult(_ place: Place) {
        guard model.page == .home else { return }
        movePicker(to: place.coordinate)
        withAnimation(motion) { picker.focus(place) }
    }

    private func focusPointOfInterest(_ feature: MKMapFeatureAnnotation) {
        guard canRecenter, plannerMapInteractive, CLLocationCoordinate2DIsValid(feature.coordinate) else { return }
        clearAwaitingAuthorization()
        recentChoiceTask?.cancel()
        let coordinate = MapKitCoordinates.fromMap(feature.coordinate)
        movePicker(to: coordinate)
        if let place = MapKitPlaceService.place(
            name: feature.title ?? nil, subtitle: feature.subtitle ?? nil,
            coordinate: coordinate, category: feature.pointOfInterestCategory
        ), !place.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            withAnimation(motion) { picker.focus(place) }
        } else {
            picker.focusUnnamedPointOfInterest(at: coordinate) {
                try await MapKitPlaceService.resolvePointOfInterest(feature, at: coordinate)
            }
        }
    }

    private func movePicker(to coordinate: Coordinate) {
        isWaitingForRecenter = false
        pickerRecenterIsApproximate = nil
        isDestinationFocused = false
        if sheetDetent == .large { sheetDetent = Self.peekDetent }
        centerTarget = PickerCameraTarget(coordinate: coordinate)
        pickerFocusRequest += 1
    }

    /// 点一条最近使用：先把地图移到该地点，停一拍再进运动设置。两个动作都发生，地图先动。
    private func chooseDestinationRecent(_ place: Place) {
        guard model.canChooseDestination, model.page == .home else {
            // 定位没就绪：走大头针那条流程，就绪后进设置。
            chooseDestination(place)
            return
        }
        isWaitingForRecenter = false
        pickerRecenterIsApproximate = nil
        isDestinationFocused = false
        centerTarget = PickerCameraTarget(coordinate: place.coordinate)
        pickerFocusRequest += 1
        withAnimation(motion) { picker.focus(place) }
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
    private func closeSportSettings() {
        if let coordinate = model.selectedPlace?.coordinate { centerTarget = PickerCameraTarget(coordinate: coordinate) }
        withAnimation(motion) { model.backToHome() }
    }

    /// 运动设置里点「开始」：通过通用 `LiquidGlassSweepCoordinator` 启动全屏聚拢 + 彩色粒子波浪过场并进入导航。
    private func confirmSettings(source: CGRect?) {
        guard !sweepCoordinator.isRunning, model.page == .settings, model.canConfirmSettings else { return }
        let initialDepartureCount = model.departureCount
        var didMountNavigation = false

        sweepCoordinator.trigger(
            from: LiquidGlassSweepID.settingsStart,
            fallbackSource: source,
            settleDelay: .zero,
            // 系统按钮留在快照里随画面一同聚拢，不再叠一层自定义保留按钮。
            overlayOptions: LiquidGlassSweepOverlayOptions(
                cancelAnchorID: LiquidGlassSweepID.settingsBackCancel,
                onWaveStart: { _ in
                    navigation.beginDeferredInitialAnnouncement()
                },
                language: planningLanguage,
                locale: locale
            ),
            prepareReveal: {
                didMountNavigation = await prepareNavigationRevealUnderOverlay()
                return didMountNavigation
            },
            onCancel: {
                withoutStartAnimation { model.cancelCalculation() }
            },
            onComplete: { reason in
                switch reason {
                case .revealed:
                    if !didMountNavigation, let route = model.selectedRoute {
                        withoutStartAnimation { depart(on: route) }
                    } else {
                        navigation.beginDeferredInitialAnnouncement()
                    }
                case .cancelled:
                    break
                case .released:
                    if model.page == .failed {
                        withoutStartAnimation { model.returnToSettingsPreservingError() }
                    }
                case .invalidated:
                    if !didMountNavigation, let route = model.selectedRoute, model.page == .home {
                        withoutStartAnimation { depart(on: route) }
                    } else if !didMountNavigation, model.page == .failed {
                        withoutStartAnimation { model.returnToSettingsPreservingError() }
                    }
                }
                withoutStartAnimation {
                    startTransitionCovered = false
                }
            }
        ) {
            withoutStartAnimation { model.confirmSettings() }
            // 长时间算不出来时由 PlannerModel 的 8 秒超时置为失败并取消在途请求；
            // 这里等待页面离开「算路中」，避免路由提供方不响应取消时工作永远不返回、失败回弹无法出现。
            while model.page == .calculating, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else { return .release }
            if model.departureCount > initialDepartureCount, model.selectedRoute != nil {
                return .reveal
            }
            return .release
        }
    }

    private func prepareNavigationRevealUnderOverlay() async -> Bool {
        let usesSweep = sweepCoordinator.activeTransition?.usesSweep ?? false
        var didSuppressUIKitSheetAnimation = false
        if usesSweep, UIView.areAnimationsEnabled {
            didSuppressUIKitSheetAnimation = true
            UIView.setAnimationsEnabled(false)
        }
        defer {
            if didSuppressUIKitSheetAnimation {
                UIView.setAnimationsEnabled(true)
            }
        }

        // 先撤掉选点/运动设置两层 sheet 并等 UIKit 与 SwiftUI 完成退场，
        // 避免与导航底部面板在同一个 rootVC 上同时切换导致面板延迟弹出。
        UIView.performWithoutAnimation {
            withoutStartAnimation {
                startTransitionCovered = true
                geometry.navigationPanelTopWindow = nil
                geometry.navigationPanelTopGlobal = 0
                geometry.readingsHeight = 0
                geometry.navigationPanelSettled = isWideLayout
            }
        }
        await sweepCoordinator.surface.dismissPresentedSheetImmediatelyIfNeeded()
        if !isWideLayout {
            try? await Task.sleep(for: .milliseconds(8))
        }

        var mounted = false
        UIView.performWithoutAnimation {
            withoutStartAnimation {
                if let route = model.selectedRoute {
                    depart(on: route, defersInitialAnnouncement: usesSweep)
                    mounted = navigation.isActive
                }
            }
        }
        guard mounted else { return false }
        guard usesSweep else { return true }

        let deadline = Date.now.addingTimeInterval(StartTransition.navigationMountCapSeconds)
        while !Task.isCancelled, Date.now < deadline {
            let panelVisible = geometry.navigationPanelTopWindow != nil || geometry.navigationPanelTopGlobal > 0
            if isWideLayout || (geometry.navigationPanelSettled && geometry.readingsHeight > 0 && panelVisible) {
                break
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
        // 给 CoreAnimation 一帧时间提交刚就位的导航面板，让随后截屏可直接命中无阻塞路径。
        if !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(16))
        }
        return true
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

    /// 结束或到达：先记下小结与最新定位（导航停止会清空这些状态），再停导航、在全屏小结背后归位选点地图。
    private func finishNavigation(preservingArrivalAnnouncement: Bool = false) {
        guard navigation.isActive else { return }
        // 若定位已判定到达，即使点按先于 onChange 被处理，也按到达记录。
        let arrived = navigation.state == .arrived
        let latestCoordinate = navigation.currentLocation ?? origin ?? mapCenter
        originAtNavigationFinish = origin
        if let context = activeContext {
            let route = context.route
            // 实际走过的距离（定位累加），不是「路线长 − 剩余」：绕圈刚出发时剩余可能被算成 0。
            let travelled = navigation.travelledDistance
            // 实际轨迹同样在 navigation.stop() 之前取；隐藏地图期间也在累积。
            let travelledCoordinates = navigation.travelledCoordinates
            let summary = HistoryRecord(
                startedAt: navigation.startedAt ?? .now,
                endedAt: .now,
                activity: context.activity,
                elapsedSeconds: navigation.elapsedTime(),
                meters: travelled,
                plannedCoordinates: route.coordinates,
                travelledCoordinates: travelledCoordinates,
                // 绕圈回到起点：小结不写终点名。
                destinationName: context.isLoop ? nil : context.destination.name,
                targetMinutes: Int((context.targetDurationSeconds / 60).rounded()),
                endedEarly: !arrived,
                targetPaceSecondsPerKilometer: context.targetPaceSecondsPerKilometer
            )
            endCard = makeEndCard(summary: summary)
            // 满 5 分钟才入历史；文件可能有几 MB，放到后台写。写失败只少一条历史，不打扰用户。
            if summary.belongsInHistory {
                Task.detached(priority: .utility) { try? HistoryStore().append(summary) }
            }
        }
        activeContext = nil
        navigation.stop(preservingArrivalAnnouncement: preservingArrivalAnnouncement)
        // 全屏小结盖住地图时直接清掉旧路线并把镜头对准当前位置，避免先框选旧路线再动画拉回造成图钉偏移。
        withoutStartAnimation {
            model.closeRoutePage()
            if let latestCoordinate { centerTarget = PickerCameraTarget(coordinate: latestCoordinate) }
        }
    }

    /// 抽文案、判断节日。
    private func makeEndCard(summary: HistoryRecord) -> EndCardSession {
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

    /// 小结点"完成"：收起小结，回到选点页；若小结期间定位有更新，将大头针同步到最新当前位置。
    private func finishSummary() {
        let updatedOrigin = origin != originAtNavigationFinish ? origin : nil
        originAtNavigationFinish = nil
        endCard = nil
        activeContext = nil
        withAnimation(motion) { model.closeRoutePage() }
        if let coordinate = updatedOrigin ?? (centerTarget == nil ? (origin ?? mapCenter) : nil) {
            centerTarget = PickerCameraTarget(coordinate: coordinate)
        }
    }
}

#Preview {
    @Previewable @State var preference = AppLanguagePreference(
        defaults: UserDefaults(suiteName: "ZouZou.Preview") ?? .standard
    )
    let language = preference.effectiveLanguage
    ContentView()
        .environment(preference)
        .environment(\.appLanguage, language)
        .environment(\.locale, preference.effectiveLocale)
}
