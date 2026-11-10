import SwiftUI

struct ContentView: View {
    /// Lowest sheet height: title bar, one row and the primary button stay reachable.
    private static let peekDetent = PresentationDetent.height(200)
    private static let mapSpace = "map"

    @State private var model = PlannerModel()
    @State private var location = LocationService()
    @State private var navigation = NavigationController()
    /// 选点页地图最近一次停下时的中心（大头针所在位置）。
    @State private var mapCenter: Coordinate?
    /// 选点页的镜头目标：首次定位到当前位置，从路线页返回时回到终点。
    @State private var centerTarget: Coordinate?
    @State private var isWideLayout = false
    @AppStorage("publicServiceConsent") private var hasConsent = false
    @State private var showingConsent = false
    @FocusState private var isDestinationFocused: Bool
    @State private var isDurationWheelExpanded = false

    /// 路线详情页展示的路线；返回路线页时置空，选中的路线不受影响。
    @State private var detailRouteID: UUID?
    @State private var sheetDetent: PresentationDetent = .medium
    @State private var sheetHeight: CGFloat = 0
    @State private var mapHeight: CGFloat = 0
    @State private var navigationCardBottom: CGFloat = 0
    @State private var navigationControlsTop: CGFloat = 0
    @State private var isFollowingUser = true
    @State private var recenterRequest = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var origin: Coordinate? { model.origin }
    private var isPickingDestination: Bool { model.page == .picker && !navigation.isActive }
    private var mapOrigin: Coordinate? {
        if isPickingDestination { return nil }
        return navigation.origin ?? (model.plan == nil ? origin : model.planOrigin)
    }
    private var mapDestination: Coordinate? {
        if isPickingDestination { return nil }
        return navigation.destination?.coordinate
            ?? (model.plan == nil ? model.selectedPlace?.coordinate : model.planDestination?.coordinate)
    }
    private var mapRoutes: [RouteCandidate] {
        if let route = navigation.route { return [route] }
        if isPickingDestination { return [] }
        return model.plan?.routes ?? []
    }
    private var mapSelectedRouteID: UUID? {
        navigation.route?.id ?? model.selectedRoute?.id
    }

    private var isPlannerSheetPresented: Bool {
        hasConsent && !isWideLayout && !navigation.isActive
    }
    /// 路线页把规划错误显示在列表里，不弹窗。
    private var modelAlertMessage: String? { model.page == .route ? nil : model.errorMessage }
    private var hasError: Bool {
        modelAlertMessage != nil || location.errorMessage != nil || navigation.errorMessage != nil
    }

    /// Critically damped by default; a short cross-fade when the user asks for less motion.
    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.35)
    }

    /// Enter and leave along the same edge; cross-fade only under Reduce Motion.
    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    var body: some View {
        Group {
            if !hasConsent {
                NavigationStack {
                    consentPlaceholder
                        .navigationTitle("走走")
                        .navigationBarTitleDisplayMode(.inline)
                }
            } else if isWideLayout {
                wideLayout
            } else {
                compactLayout
            }
        }
        // 720pt is the minimum useful side-by-side width: 360pt map + 360pt form.
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= 720
        } action: { isWideLayout = $0 }
        .task {
            if hasConsent { location.request() } else { showingConsent = true }
        }
        .onChange(of: location.state, initial: true) { _, state in
            model.locationState = state
        }
        .onChange(of: origin, initial: true) { _, origin in
            if centerTarget == nil, let origin { centerTarget = origin }
        }
        .task(id: isPickingDestination ? mapCenter : nil) {
            guard hasConsent, isPickingDestination, let mapCenter else { return }
            await model.loadNearby(around: mapCenter)
        }
        .task(id: model.destinationQuery) {
            guard hasConsent else { return }
            await model.search()
        }
        .onChange(of: navigation.isActive) { _, isActive in
            if isActive { isFollowingUser = true }
        }
        .sensoryFeedback(.success, trigger: model.plan?.recommendedRouteID) { _, id in id != nil }
        .sensoryFeedback(.selection, trigger: model.selectedPlace)
        .sensoryFeedback(.error, trigger: hasError) { _, isShowing in isShowing }
        .sensoryFeedback(trigger: navigation.state) { old, new in
            switch (old, new) {
            case (.idle, .navigating): .start
            case (_, .arrived): .success
            case (_, .idle): .stop
            default: nil
            }
        }
        .alert("使用公共地图服务", isPresented: $showingConsent) {
            Button("允许") {
                hasConsent = true
                location.request()
            }
            Button("稍后", role: .cancel) {}
        } message: {
            Text("路线规划会向 Apple 地图、OpenFreeMap 和 Valhalla 发送地图视区、当前位置与终点坐标。")
        }
        // While the planner sheet is up, the sheet hosts this alert instead.
        .modifier(ErrorAlert(isPresented: hasError && !isPlannerSheetPresented, message: errorText, dismiss: clearErrors))
    }

    // MARK: - Layouts

    /// iPhone portrait: the map fills the screen and the planner floats over it in a resizable sheet.
    private var compactLayout: some View {
        mapLayer
            .sheet(isPresented: Binding(get: { isPlannerSheetPresented }, set: { _ in })) {
                plannerSheet
            }
    }

    /// Landscape and wide windows: map and form side by side.
    private var wideLayout: some View {
        HStack(spacing: 0) {
            mapLayer
                .frame(minWidth: 360, maxWidth: .infinity)

            if !navigation.isActive {
                // 侧栏有自己的导航栈，进入路线详情页时地图保持可见。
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

    /// 选点页或路线页的内容；在 sheet 与宽屏侧栏中共用。
    @ViewBuilder
    private var panel: some View {
        if model.page == .route {
            plannerForm
                .navigationTitle("我的位置 → \(model.selectedPlace?.name ?? "终点")")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭", systemImage: "xmark", action: closeRoutePage)
                    }
                }
                .navigationDestination(item: $detailRouteID) { id in
                    routeDetail(id)
                }
                // 重新规划后详情页里的路线不在新的一批中时，回到路线页。
                .onChange(of: model.plan?.routes.map(\.id)) { _, ids in
                    if let detailRouteID, ids?.contains(detailRouteID) != true { self.detailRouteID = nil }
                }
        } else {
            destinationPicker
                .navigationTitle("去哪里")
        }
    }

    private var plannerSheet: some View {
        NavigationStack {
            panel
                .navigationBarTitleDisplayMode(.inline)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
        // 路线页在中等高度和全屏之间拖动；选点页额外保留最低高度。
        .presentationDetents(model.page == .route ? [.medium, .large] : [Self.peekDetent, .medium, .large], selection: $sheetDetent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled()
        // Hint toward the outcome: reveal the map when there is something new on it.
        .onChange(of: model.plan?.recommendedRouteID) { _, id in
            if id != nil, sheetDetent == .large { sheetDetent = .medium }
        }
        .onChange(of: isDestinationFocused) { _, focused in
            if focused { sheetDetent = .large }
        }
        .modifier(ErrorAlert(isPresented: hasError, message: errorText, dismiss: clearErrors))
    }

    private var consentPlaceholder: some View {
        ContentUnavailableView {
            Label("需要地图服务", systemImage: "map")
        } description: {
            Text("允许使用公共地图服务后，才能搜索地点和规划路线。")
        } actions: {
            Button("查看说明") { showingConsent = true }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Map

    private var obscuredTop: CGFloat {
        navigation.isActive ? navigationCardBottom : 0
    }

    private var obscuredBottom: CGFloat {
        if navigation.isActive { return max(0, mapHeight - navigationControlsTop) }
        return isPlannerSheetPresented ? sheetHeight : 0
    }

    private var mapLayer: some View {
        RouteMapView(
            routes: mapRoutes,
            selectedRouteID: mapSelectedRouteID,
            origin: mapOrigin,
            destination: mapDestination,
            showsCenterPin: isPickingDestination,
            centerTarget: centerTarget,
            followsUser: navigation.isActive,
            recenterRequest: recenterRequest,
            obscuredTop: obscuredTop,
            obscuredBottom: obscuredBottom,
            reduceMotion: reduceMotion,
            onCameraIdle: { mapCenter = $0 },
            onSelectRoute: selectRouteOnMap,
            onFollowChange: { isFollowingUser = $0 }
        )
        .accessibilityLabel("路线地图")
        .accessibilityHint(isPickingDestination ? "拖动地图，把大头针移到终点" : "显示起点、终点和路线")
        .ignoresSafeArea(edges: isWideLayout ? [] : .all)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if navigation.isActive {
                    navigationCard
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named(Self.mapSpace)).maxY
                        } action: { navigationCardBottom = $0 }
                        .transition(slide(from: .top))
                }
            }
        }
        .overlay(alignment: .bottom) {
            if navigation.isActive {
                navigationControls
                    .onGeometryChange(for: CGFloat.self) {
                        $0.frame(in: .named(Self.mapSpace)).minY
                    } action: { navigationControlsTop = $0 }
                    .transition(slide(from: .bottom))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { mapHeight = $0 }
        .coordinateSpace(.named(Self.mapSpace))
        .animation(motion, value: navigation.isActive)
    }

    // MARK: - Navigation HUD

    /// Glanceable while running or riding: distance first, then the maneuver.
    private var navigationCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(navigationTitle, systemImage: navigationSymbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                if navigation.state == .rerouting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在重新规划路线")
                }
            }

            if navigation.state == .guidingBack, let distance = navigation.distanceFromRoute {
                Text(formatDistance(distance))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: distance))
                    .accessibilityLabel("距离路线 \(formatDistance(distance))")
            } else if let distance = navigation.distanceToNextStep, navigation.state != .arrived {
                Text(formatDistance(distance))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: distance))
                    .accessibilityLabel("下一步 \(formatDistance(distance))")
            }

            Text(navigation.state == .guidingBack ? "请返回原路线" : navigation.currentInstruction)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal)
        .padding(.top, 8)
        .animation(motion, value: navigation.distanceToNextStep)
        .animation(motion, value: navigation.distanceFromRoute)
        .animation(motion, value: navigation.currentInstruction)
        .accessibilityElement(children: .combine)
    }

    private var navigationControls: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("剩余")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(formatDistance(navigation.distanceRemaining))
                        .font(.headline)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: navigation.distanceRemaining))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)
                .animation(motion, value: navigation.distanceRemaining)

                TimelineView(.periodic(from: navigation.startedAt ?? .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("已运动")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(formatElapsed(navigation.elapsedTime(at: context.date)))
                            .font(.headline)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)

                Spacer(minLength: 0)

                if !isFollowingUser {
                    Button {
                        isFollowingUser = true
                        recenterRequest += 1
                    } label: {
                        Image(systemName: "location.fill")
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("回到当前位置")
                    .transition(.scale.combined(with: .opacity))
                }

                ViewThatFits(in: .horizontal) {
                    navigationActions
                    navigationActions.labelStyle(.iconOnly)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .animation(motion, value: isFollowingUser)
        .animation(motion, value: navigation.state)
    }

    private var navigationActions: some View {
        HStack(spacing: 12) {
            Button(navigation.state == .arrived ? "完成" : "停止", systemImage: "xmark", role: .destructive) {
                navigation.stop()
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
        }
    }

    private var navigationTitle: String {
        switch navigation.state {
        case .idle: "导航"
        case .navigating: "导航中"
        case .guidingBack: "引导返回"
        case .rerouting: "正在重新规划"
        case .arrived: "已到达"
        }
    }

    private var navigationSymbol: String {
        switch navigation.state {
        case .idle, .navigating: "location.north.fill"
        case .guidingBack: "arrow.uturn.backward"
        case .rerouting: "arrow.triangle.branch"
        case .arrived: "flag.checkered"
        }
    }

    // MARK: - Planner form

    private var plannerForm: some View {
        Form {
            if model.locationPrompt != nil || origin == nil {
                originSection
            }
            activitySection
            durationAndPaceSection
            planSection
        }
        .formStyle(.grouped)
        // In the sheet, let the material show between rows.
        .scrollContentBackground(isWideLayout ? .automatic : .hidden)
        .animation(motion, value: model.plan?.recommendedRouteID)
        .animation(motion, value: model.selectedRouteID)
        .animation(motion, value: model.isPlanning)
        .animation(motion, value: model.locationPrompt)
    }

    private var originSection: some View {
        Section("起点") {
            if let prompt = model.locationPrompt {
                Label(prompt, systemImage: "location.slash")
                    .foregroundStyle(.secondary)
                if model.offersLocationSettings {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        Label("前往设置", systemImage: "gear")
                    }
                }
            } else {
                Label(model.originStatus, systemImage: "location.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var activitySection: some View {
        Section {
            Picker("运动方式", selection: Binding(
                get: { model.activity },
                set: { model.chooseActivity($0) }
            )) {
                ForEach(Activity.allCases) { activity in
                    Label(activity.title, systemImage: activity.symbol)
                        .tag(activity)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// "总时长 · 配速"一行，点开后显示总时长滚轮和配速选项。
    private var durationAndPaceSection: some View {
        Section {
            Button {
                withAnimation(motion) { isDurationWheelExpanded.toggle() }
            } label: {
                HStack {
                    Text("\(model.durationMinutes) 分钟 · \(model.pace.label)")
                        .monospacedDigit()
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isDurationWheelExpanded ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("总时长 \(model.durationMinutes) 分钟，\(model.pace.label)")
            .accessibilityHint(isDurationWheelExpanded ? "收起调整" : "展开调整总时长和配速")

            // 记忆值低于时长下限、被自动调高时的提示。
            if let notice = model.durationAdjustmentNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if isDurationWheelExpanded {
                // 滚轮只列出不低于时长下限的档位；拨动才写回偏好存储。
                Picker("总时长", selection: Binding(
                    get: { model.durationMinutes },
                    set: { model.chooseDuration($0) }
                )) {
                    ForEach(model.durationOptions, id: \.self) { minutes in
                        Text("\(minutes) 分钟").tag(minutes)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()

                Picker("配速或速度", selection: Binding(
                    get: { model.pace.value },
                    set: { value in
                        if let pace = Pace.options(for: model.activity).first(where: { $0.value == value }) {
                            model.choosePace(pace)
                        }
                    }
                )) {
                    ForEach(Pace.options(for: model.activity), id: \.value) { pace in
                        Text(pace.label).tag(pace.value)
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    /// 路线列表：规划中显示加载状态，失败时显示提示和重试，成功时显示卡片和"换一批"。
    @ViewBuilder
    private var planSection: some View {
        if let plan = model.plan {
            resultSection(plan)
        } else if model.isPlanning {
            Section {
                loadingRow("正在规划路线")
            }
        } else if let message = model.errorMessage {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("重试", systemImage: "arrow.clockwise") { model.refresh() }
            }
        }
    }

    // MARK: - Destination picker

    /// 选点页：搜索框为空时列出大头针附近的地点，有搜索词时列出搜索结果。点任意一项即确定终点。
    private var destinationPicker: some View {
        List {
            Section {
                TextField("搜索地点", text: $model.destinationQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused($isDestinationFocused)
            }

            if let prompt = model.locationPrompt {
                Section {
                    Label(prompt, systemImage: "location.slash")
                        .foregroundStyle(.secondary)
                    Button("前往设置", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }

            Section {
                if isSearchActive {
                    if model.isSearching && model.searchResults.isEmpty {
                        loadingRow("正在搜索")
                    } else if model.searchResults.isEmpty {
                        Label("未找到地点，请尝试其他关键词", systemImage: "magnifyingglass")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.searchResults) { placeRow($0, systemImage: "magnifyingglass") }
                    }
                } else if model.nearbyPlaces.isEmpty {
                    loadingRow(origin == nil ? model.originStatus : "正在查找附近地点")
                } else {
                    ForEach(model.nearbyPlaces) { place in
                        placeRow(place, systemImage: place.id != MapKitPlaceService.pinPlaceID ? "mappin"
                            : place.coordinate == model.origin ? "arrow.triangle.2.circlepath" : "mappin.circle.fill")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(isWideLayout ? .automatic : .hidden)
        .scrollDismissesKeyboard(.interactively)
        .animation(motion, value: model.nearbyPlaces.map(\.id))
        .animation(motion, value: model.searchResults.map(\.id))
    }

    private var isSearchActive: Bool {
        !model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func loadingRow(_ text: String) -> some View {
        HStack {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func placeRow(_ place: Place, systemImage: String) -> some View {
        Button { chooseDestination(place) } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(place.name)
                        .foregroundStyle(.primary)
                    if !place.subtitle.isEmpty {
                        Text(place.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(.red)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!model.canChooseDestination)
    }

    private func resultSection(_ plan: RoutePlan) -> some View {
        Section {
            ForEach(plan.routes) { route in
                routeCard(route, plan: plan)
            }

            Button {
                model.refresh()
            } label: {
                Label(model.isPlanning ? "正在更换路线" : "换一批", systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, isActive: model.isPlanning && !reduceMotion)
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.isPlanning)
        } header: {
            HStack {
                Text(plan.match.title)
                Spacer()
                Text("\(plan.routes.count) 条路线")
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        } footer: {
            if let explanation = planExplanation(plan) {
                Text(explanation)
            }
        }
    }

    @ViewBuilder
    private func routeDetail(_ id: UUID) -> some View {
        if let route = model.plan?.routes.first(where: { $0.id == id }) {
            RouteDetailView(
                route: route,
                destinationName: model.selectedPlace?.name ?? "终点",
                departureBlockedReason: model.departureUnavailableReason(for: route),
                depart: { depart(on: route) }
            )
            .scrollContentBackground(isWideLayout ? .automatic : .hidden)
        }
    }

    /// 路线卡片：点卡片在地图上高亮该路线并进入详情页；右侧"出发"直接开始导航。
    private func routeCard(_ route: RouteCandidate, plan: RoutePlan) -> some View {
        let isSelected = model.selectedRouteID == route.id
        let blockedReason = model.departureUnavailableReason(for: route)
        return HStack(alignment: .center, spacing: 12) {
            Button {
                model.selectRoute(route)
                detailRouteID = route.id
            } label: {
                HStack(alignment: .top) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(duration(route.durationSeconds))
                                .font(.headline)
                                .monospacedDigit()
                            if route.id == plan.recommendedRouteID {
                                Text("推荐")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.15), in: .capsule)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text("\(deltaDescription(route.durationSeconds)) · \(formatDistance(route.distanceMeters))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(detourDescription(route.detourRatio))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let blockedReason {
                            Text(blockedReason)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(routeAccessibilityLabel(route, plan: plan))
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button("出发") { depart(on: route) }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(blockedReason != nil)
                .accessibilityHint(blockedReason ?? "开始语音导航")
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

    private func depart(on route: RouteCandidate) {
        guard let context = model.navigationContext(for: route) else { return }
        model.selectRoute(route)
        // 导航结束后回到路线页，而不是详情页。
        detailRouteID = nil
        navigation.start(context: context, currentLocation: origin)
    }

    private func chooseDestination(_ place: Place) {
        isDestinationFocused = false
        sheetDetent = .medium
        withAnimation(motion) { model.choose(place) }
    }

    /// 关闭路线页：回到选点页，地图停在刚才的终点，搜索词保留。
    private func closeRoutePage() {
        centerTarget = model.selectedPlace?.coordinate
        withAnimation(motion) { model.closeRoutePage() }
    }

    private func selectRouteOnMap(_ id: UUID) {
        guard !navigation.isActive,
              let route = model.plan?.routes.first(where: { $0.id == id }) else { return }
        model.selectRoute(route)
    }

    // MARK: - Formatting

    private func duration(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / 60).rounded())) 分钟"
    }

    private func deltaDescription(_ seconds: TimeInterval) -> String {
        let target = model.durationMinutes
        let minutes = Int(((seconds - Double(target * 60)) / 60).rounded())
        if minutes == 0 { return "符合目标" }
        return minutes > 0 ? "比目标多 \(minutes) 分钟" : "比目标少 \(-minutes) 分钟"
    }

    private func detourDescription(_ ratio: Double) -> String {
        guard ratio > 1.005 else { return "最短直达" }
        return "比直达多 \(Int(((ratio - 1) * 100).rounded()))% 路程"
    }

    private func routeAccessibilityLabel(_ route: RouteCandidate, plan: RoutePlan) -> String {
        let kind = route.id == plan.recommendedRouteID ? "推荐路线" : "备选路线"
        return "\(kind)，\(duration(route.durationSeconds))，\(formatDistance(route.distanceMeters))，\(deltaDescription(route.durationSeconds))，\(detourDescription(route.detourRatio))"
    }

    private func formatElapsed(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    private func planExplanation(_ plan: RoutePlan) -> String? {
        guard plan.match == .direct else { return nil }
        let target = TimeInterval(model.durationMinutes * 60)
        return plan.recommended.durationSeconds > target
            ? "目标时长短于直达耗时，已显示最早预计到达路线。"
            : "没有更接近目标的可用路线，已显示直达路线。"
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
