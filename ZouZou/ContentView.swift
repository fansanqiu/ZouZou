import SwiftUI

struct ContentView: View {
    private enum MapSelectionTarget {
        case origin
        case destination

        var instruction: String {
            self == .origin ? "点按地图选择起点" : "点按地图选择终点"
        }
    }

    private enum InputField {
        case duration
        case destination
    }

    /// Lowest sheet height: title bar, one row and the primary button stay reachable.
    private static let peekDetent = PresentationDetent.height(200)
    private static let mapSpace = "map"

    @State private var model = PlannerModel()
    @State private var location = LocationService()
    @State private var navigation = NavigationController()
    @State private var manualOrigin: Coordinate?
    @State private var mapSelectionTarget: MapSelectionTarget?
    @State private var showingFavorites = false
    @State private var favoritePendingDeletion: FavoriteRoute?
    @State private var isWideLayout = false
    @AppStorage("publicServiceConsent") private var hasConsent = false
    @State private var showingConsent = false
    @FocusState private var focusedField: InputField?

    @State private var sheetDetent: PresentationDetent = .medium
    @State private var sheetHeight: CGFloat = 0
    @State private var mapHeight: CGFloat = 0
    @State private var navigationCardBottom: CGFloat = 0
    @State private var navigationControlsTop: CGFloat = 0
    @State private var isFollowingUser = true
    @State private var recenterRequest = 0
    @State private var mapPickCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var origin: Coordinate? { manualOrigin ?? location.coordinate }
    private var mapOrigin: Coordinate? {
        navigation.origin ?? model.displayedFavorite?.origin ?? (model.plan == nil ? origin : model.planOrigin)
    }
    private var mapDestination: Coordinate? {
        navigation.destination?.coordinate ?? model.displayedFavorite?.destination.coordinate
            ?? (model.plan == nil ? model.selectedPlace?.coordinate : model.planDestination?.coordinate)
    }
    private var mapRoutes: [RouteCandidate] {
        if let route = navigation.route { return [route] }
        if let favorite = model.displayedFavorite { return [favorite.route] }
        return model.plan?.routes ?? []
    }
    private var mapSelectedRouteID: UUID? {
        navigation.route?.id ?? model.selectedRoute?.id
    }

    private var isPlannerSheetPresented: Bool {
        hasConsent && !isWideLayout && !navigation.isActive
    }
    private var hasError: Bool {
        model.errorMessage != nil || location.errorMessage != nil || navigation.errorMessage != nil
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
        .task(id: model.destinationQuery) {
            guard hasConsent else { return }
            await model.search(near: origin)
        }
        .onChange(of: navigation.isActive) { _, isActive in
            if isActive { isFollowingUser = true }
        }
        .sensoryFeedback(.success, trigger: model.plan?.recommendedRouteID) { _, id in id != nil }
        .sensoryFeedback(.selection, trigger: model.favorites.count)
        .sensoryFeedback(.selection, trigger: mapPickCount)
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
            Text("路线规划会向 OpenFreeMap、Photon 和 Valhalla 发送地图视区、当前位置与终点坐标。")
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
        NavigationStack {
            HStack(spacing: 0) {
                mapLayer
                    .frame(minWidth: 360, maxWidth: .infinity)

                if !navigation.isActive {
                    plannerForm
                        .frame(minWidth: 360, maxWidth: 480)
                        .safeAreaInset(edge: .bottom, spacing: 0) { primaryActionBar }
                        .transition(slide(from: .trailing))
                }
            }
            .animation(motion, value: navigation.isActive)
            .navigationTitle("走走")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { plannerToolbar }
        }
    }

    private var plannerSheet: some View {
        NavigationStack {
            plannerForm
                .safeAreaInset(edge: .bottom, spacing: 0) { primaryActionBar }
                .navigationTitle("走走")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { plannerToolbar }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
        .presentationDetents([Self.peekDetent, .medium, .large], selection: $sheetDetent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled()
        // Hint toward the outcome: reveal the map when there is something new on it.
        .onChange(of: model.plan?.recommendedRouteID) { _, id in
            if id != nil, sheetDetent == .large { sheetDetent = .medium }
        }
        .onChange(of: model.displayedFavorite?.id) { _, id in
            if id != nil { sheetDetent = .medium }
        }
        .onChange(of: mapSelectionTarget) { _, target in
            sheetDetent = target == nil ? .medium : Self.peekDetent
        }
        .onChange(of: focusedField) { _, field in
            if field == .destination { sheetDetent = .large }
        }
        .sheet(isPresented: $showingFavorites) { favoritesSheet }
        .modifier(ErrorAlert(isPresented: hasError, message: errorText, dismiss: clearErrors))
    }

    @ToolbarContentBuilder
    private var plannerToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showingFavorites = true
            } label: {
                Label("收藏路线", systemImage: model.favorites.isEmpty ? "star" : "star.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(navigation.isActive)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("完成") { focusedField = nil }
        }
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
            isSelectingCoordinate: mapSelectionTarget != nil,
            followsUser: navigation.isActive,
            recenterRequest: recenterRequest,
            obscuredTop: obscuredTop,
            obscuredBottom: obscuredBottom,
            reduceMotion: reduceMotion,
            onSelectCoordinate: selectCoordinate,
            onSelectRoute: selectRouteOnMap,
            onFollowChange: { isFollowingUser = $0 }
        )
        .accessibilityLabel("路线地图")
        .accessibilityHint(mapSelectionTarget?.instruction ?? "显示起点、终点和路线")
        .ignoresSafeArea(edges: isWideLayout ? [] : .all)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if let mapSelectionTarget {
                    selectionBanner(mapSelectionTarget)
                        .transition(slide(from: .top))
                }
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
        .animation(motion, value: mapSelectionTarget)
        .animation(motion, value: navigation.isActive)
    }

    private func selectionBanner(_ target: MapSelectionTarget) -> some View {
        HStack {
            Label(target.instruction, systemImage: "hand.tap")
                .font(.callout.weight(.semibold))
            Spacer()
            Button {
                mapSelectionTarget = nil
            } label: {
                Image(systemName: "xmark")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消地图选点")
        }
        .padding(.leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .padding(.horizontal)
        .padding(.top, 8)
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

            if let distance = navigation.distanceToNextStep, navigation.state != .arrived {
                Text(formatDistance(distance))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: distance))
                    .accessibilityLabel("下一步 \(formatDistance(distance))")
            }

            Text(navigation.currentInstruction)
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
        case .rerouting: "正在重新规划"
        case .arrived: "已到达"
        }
    }

    private var navigationSymbol: String {
        switch navigation.state {
        case .idle, .navigating: "location.north.fill"
        case .rerouting: "arrow.triangle.branch"
        case .arrived: "flag.checkered"
        }
    }

    // MARK: - Planner form

    private var plannerForm: some View {
        Form {
            originSection
            activitySection
            durationAndPaceSection
            destinationSection

            if let favorite = model.displayedFavorite {
                favoritePreviewSection(favorite)
            } else if let plan = model.plan {
                resultSection(plan)
            }
        }
        .formStyle(.grouped)
        // In the sheet, let the material show between rows.
        .scrollContentBackground(isWideLayout ? .automatic : .hidden)
        .scrollDismissesKeyboard(.interactively)
        .animation(motion, value: model.plan?.recommendedRouteID)
        .animation(motion, value: model.displayedFavorite?.id)
        .animation(motion, value: model.selectedRouteID)
        .animation(motion, value: model.isSearching)
        .animation(motion, value: model.searchResults.map(\.id))
        .animation(motion, value: manualOrigin)
    }

    private var originSection: some View {
        Section("起点") {
            Label(manualOrigin == nil ? originLabel : "地图选点", systemImage: manualOrigin == nil ? "location.fill" : "mappin.and.ellipse")
                .foregroundStyle(origin == nil ? .secondary : .primary)
                .contentTransition(.symbolEffect(.replace))

            Button {
                focusedField = nil
                mapSelectionTarget = .origin
            } label: {
                Label("在地图上选择", systemImage: "map")
            }

            if manualOrigin != nil {
                Button {
                    manualOrigin = nil
                    mapSelectionTarget = nil
                    model.clearPlan()
                    location.request()
                } label: {
                    Label("改用当前位置", systemImage: "location")
                }
            }
        }
    }

    private var originLabel: String {
        if location.isDenied { return "定位不可用，可在地图上选择" }
        return location.coordinate == nil ? "正在获取当前位置" : "当前位置"
    }

    private var activitySection: some View {
        Section("运动方式") {
            Picker("运动方式", selection: Binding(
                get: { model.activity },
                set: { if let activity = $0 { model.chooseActivity(activity) } }
            )) {
                ForEach(Activity.allCases) { activity in
                    Label(activity.title, systemImage: activity.symbol)
                        .tag(Optional(activity))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var durationAndPaceSection: some View {
        Section {
            LabeledContent("总时长") {
                HStack {
                    TextField("45", text: $model.durationText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .focused($focusedField, equals: .duration)
                    Text("分钟")
                        .foregroundStyle(.secondary)
                }
            }

            if let activity = model.activity {
                Menu {
                    ForEach(paces(for: activity), id: \.value) { pace in
                        Button(pace.label) { model.choosePace(pace) }
                    }
                } label: {
                    LabeledContent("配速或速度") {
                        Text(model.pace?.label ?? "请选择")
                            .foregroundStyle(model.pace == nil ? .secondary : .primary)
                    }
                }
            }
        } header: {
            Text("目标")
        } footer: {
            if !model.durationText.isEmpty && model.durationMinutes == nil {
                Label("请输入 10 至 240 分钟", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            } else {
                Text("路线会优先匹配总时长，并尽量减少绕行。")
            }
        }
    }

    private var destinationSection: some View {
        Section("终点") {
            TextField("搜索地点", text: $model.destinationQuery)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($focusedField, equals: .destination)

            Button {
                focusedField = nil
                mapSelectionTarget = .destination
            } label: {
                Label("在地图上选择", systemImage: "map")
            }

            if model.isSearching {
                HStack {
                    ProgressView()
                    Text("正在搜索")
                        .foregroundStyle(.secondary)
                }
            } else if !model.searchResults.isEmpty {
                ForEach(model.searchResults) { place in
                    Button {
                        model.choose(place)
                        focusedField = nil
                    } label: {
                        VStack(alignment: .leading) {
                            Text(place.name)
                                .foregroundStyle(.primary)
                            if !place.subtitle.isEmpty {
                                Text(place.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } else if shouldShowNoSearchResults {
                Label("未找到地点，请尝试其他关键词", systemImage: "magnifyingglass")
                    .foregroundStyle(.secondary)
            } else if let place = model.selectedPlace {
                Label("已选择：\(place.name)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var shouldShowNoSearchResults: Bool {
        let query = model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.count >= 2 && model.selectedPlace?.name != query
    }

    private func resultSection(_ plan: RoutePlan) -> some View {
        Section {
            ForEach(plan.routes) { route in
                let isSelected = model.selectedRouteID == route.id
                HStack(alignment: .center) {
                    Button { model.selectRoute(route) } label: {
                        HStack(alignment: .top) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .contentTransition(.symbolEffect(.replace))
                            VStack(alignment: .leading) {
                                Text(route.id == plan.recommendedRouteID ? "推荐路线" : "备选路线")
                                    .font(.headline)
                                Text("\(duration(route.durationSeconds)) · \(formatDistance(route.distanceMeters))")
                                    .font(.subheadline)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Text("\(deltaDescription(route.durationSeconds)) · \(detourDescription(route.detourRatio))")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(routeAccessibilityLabel(route, plan: plan))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])

                    Button {
                        model.toggleFavorite(route)
                    } label: {
                        Image(systemName: model.isFavorite(route) ? "star.fill" : "star")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(model.isFavorite(route) ? .yellow : .secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.isFavorite(route) ? "取消收藏" : "收藏路线")
                }
            }

            Button {
                Task { await model.createPlan(from: origin, refreshing: true) }
            } label: {
                Label(model.isPlanning ? "正在更换路线" : "换一批路线", systemImage: "arrow.clockwise")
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

    private func favoritePreviewSection(_ favorite: FavoriteRoute) -> some View {
        Section("已载入收藏路线") {
            Label(favorite.title, systemImage: "star.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.primary)
            LabeledContent("距离", value: formatDistance(favorite.route.distanceMeters))
            LabeledContent("路线类型", value: detourDescription(favorite.route.detourRatio))
            Button("返回路线规划") { model.clearPlan() }
        }
    }

    private var primaryActionBar: some View {
        primaryAction
            .padding(.horizontal)
            .padding(.vertical, 8)
    }

    private var primaryAction: some View {
        Group {
            if let context = model.navigationContext {
                Button {
                    focusedField = nil
                    navigation.start(context: context, currentLocation: origin)
                } label: {
                    Label("开始语音导航", systemImage: "location.north.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                .disabled(origin == nil)
                .accessibilityHint("需要位于路线起点 200 米范围内")
            } else {
                Button {
                    focusedField = nil
                    Task { await model.createPlan(from: origin) }
                } label: {
                    HStack {
                        if model.isPlanning { ProgressView() }
                        Text(model.isPlanning ? "正在规划路线" : "规划路线")
                            .contentTransition(.opacity)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.accentColor)
                .disabled(!model.canPlan || origin == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
        .animation(motion, value: model.isPlanning)
        .animation(motion, value: model.navigationContext == nil)
    }

    // MARK: - Favorites

    private var favoritesSheet: some View {
        NavigationStack {
            Group {
                if model.favorites.isEmpty {
                    ContentUnavailableView(
                        "还没有收藏路线",
                        systemImage: "star",
                        description: Text("规划路线后，点按星标即可收藏。")
                    )
                } else {
                    List {
                        ForEach(model.favorites) { favorite in
                            Button {
                                model.showFavorite(favorite)
                                showingFavorites = false
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(favorite.title)
                                        .foregroundStyle(.primary)
                                    Text(favorite.savedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("删除", systemImage: "trash", role: .destructive) {
                                    favoritePendingDeletion = favorite
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("收藏路线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showingFavorites = false }
                }
            }
            .confirmationDialog(
                "删除这条收藏路线？",
                isPresented: Binding(
                    get: { favoritePendingDeletion != nil },
                    set: { if !$0 { favoritePendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let favorite = favoritePendingDeletion {
                    Button("删除", role: .destructive) {
                        model.deleteFavorite(favorite)
                        favoritePendingDeletion = nil
                    }
                }
                Button("取消", role: .cancel) { favoritePendingDeletion = nil }
            }
        }
    }

    // MARK: - Actions

    private var errorText: String {
        model.errorMessage ?? location.errorMessage ?? navigation.errorMessage ?? "未知错误"
    }

    private func clearErrors() {
        model.errorMessage = nil
        location.clearError()
        navigation.clearError()
    }

    private func selectCoordinate(_ coordinate: Coordinate) {
        switch mapSelectionTarget {
        case .origin:
            manualOrigin = coordinate
            model.clearPlan()
        case .destination:
            model.choose(Place(
                id: "map-\(coordinate.latitude)-\(coordinate.longitude)",
                name: "地图选点",
                subtitle: String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude),
                coordinate: coordinate
            ))
        case nil:
            return
        }
        mapPickCount += 1
        mapSelectionTarget = nil
    }

    private func selectRouteOnMap(_ id: UUID) {
        guard !navigation.isActive, model.displayedFavorite == nil,
              let route = model.plan?.routes.first(where: { $0.id == id }) else { return }
        model.selectRoute(route)
    }

    // MARK: - Formatting

    private func paces(for activity: Activity) -> [Pace] {
        switch activity {
        case .running:
            return stride(from: 4.0, through: 10.0, by: 0.25).map { Pace(activity: activity, value: $0) }
        case .cycling:
            return stride(from: 10.0, through: 35.0, by: 1.0).map { Pace(activity: activity, value: $0) }
        }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / 60).rounded())) 分钟"
    }

    private func deltaDescription(_ seconds: TimeInterval) -> String {
        guard let target = model.durationMinutes else { return "目标时长未知" }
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

    private func formatDistance(_ meters: Double) -> String {
        meters < 1_000
            ? "\(Int(meters.rounded())) 米"
            : String(format: "%.1f 公里", meters / 1_000)
    }

    private func planExplanation(_ plan: RoutePlan) -> String? {
        guard plan.match == .direct,
              let target = model.durationMinutes.map({ TimeInterval($0 * 60) }) else { return nil }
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
