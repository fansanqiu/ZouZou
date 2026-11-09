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

    private var origin: Coordinate? { manualOrigin ?? location.coordinate }
    private var mapOrigin: Coordinate? {
        navigation.origin ?? model.displayedFavorite?.origin ?? (model.plan == nil ? origin : model.planOrigin)
    }
    private var mapDestination: Coordinate? {
        navigation.destination?.coordinate ?? model.displayedFavorite?.destination.coordinate
            ?? (model.plan == nil ? model.selectedPlace?.coordinate : model.planDestination?.coordinate)
    }
    private var adaptiveLayout: AnyLayout {
        isWideLayout ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    }

    var body: some View {
        NavigationStack {
            Group {
                if hasConsent {
                    adaptiveLayout {
                        mapPanel
                            .frame(
                                minWidth: isWideLayout ? 360 : nil,
                                maxWidth: .infinity,
                                minHeight: isWideLayout ? nil : 240,
                                idealHeight: isWideLayout ? nil : 300,
                                maxHeight: isWideLayout ? .infinity : 320
                            )
                            .layoutPriority(isWideLayout ? 1 : 0)

                        plannerForm
                            .frame(
                                minWidth: isWideLayout ? 360 : nil,
                                maxWidth: isWideLayout ? 480 : .infinity,
                                maxHeight: .infinity
                            )
                    }
                } else {
                    consentPlaceholder
                }
            }
            // 720pt is the minimum useful side-by-side width: 360pt map + 360pt form.
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width >= 720
            } action: { isWideLayout = $0 }
            .navigationTitle("走走")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        showingFavorites = true
                    } label: {
                        Label("收藏路线", systemImage: model.favorites.isEmpty ? "star" : "star.fill")
                    }
                    .disabled(navigation.isActive)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if hasConsent && !navigation.isActive {
                    primaryAction
                        .frame(maxWidth: isWideLayout ? 480 : .infinity)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }
            }
        }
        .task {
            if hasConsent { location.request() } else { showingConsent = true }
        }
        .task(id: model.destinationQuery) {
            guard hasConsent else { return }
            await model.search(near: origin)
        }
        .sheet(isPresented: $showingFavorites) {
            favoritesSheet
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
        .alert("提示", isPresented: Binding(
            get: { model.errorMessage != nil || location.errorMessage != nil || navigation.errorMessage != nil },
            set: {
                if !$0 {
                    model.errorMessage = nil
                    location.clearError()
                    navigation.clearError()
                }
            }
        )) {
            Button("好") {
                model.errorMessage = nil
                location.clearError()
                navigation.clearError()
            }
        } message: {
            Text(model.errorMessage ?? location.errorMessage ?? navigation.errorMessage ?? "未知错误")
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

    private var mapPanel: some View {
        ZStack(alignment: .bottom) {
            RouteMapView(
                route: navigation.route ?? model.selectedRoute,
                origin: mapOrigin,
                destination: mapDestination,
                isSelectingCoordinate: mapSelectionTarget != nil,
                onSelectCoordinate: selectCoordinate
            )
            .accessibilityLabel("路线地图")
            .accessibilityHint(mapSelectionTarget == nil ? "显示起点、终点和路线" : mapSelectionTarget?.instruction ?? "")

            if let mapSelectionTarget {
                HStack {
                    Label(mapSelectionTarget.instruction, systemImage: "hand.tap")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button {
                        self.mapSelectionTarget = nil
                    } label: {
                        Image(systemName: "xmark")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消地图选点")
                }
                .padding(.leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .padding()
            }
        }
    }

    private var plannerForm: some View {
        Form {
            if navigation.isActive {
                Section("导航") {
                    activeNavigationSection
                }
            } else {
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
        }
        .formStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
    }

    private var originSection: some View {
        Section("起点") {
            Label(manualOrigin == nil ? originLabel : "地图选点", systemImage: manualOrigin == nil ? "location.fill" : "mappin.and.ellipse")
                .foregroundStyle(origin == nil ? .secondary : .primary)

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
                HStack(alignment: .center) {
                    Button { model.selectRoute(route) } label: {
                        HStack(alignment: .top) {
                            Image(systemName: model.selectedRouteID == route.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.selectedRouteID == route.id ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading) {
                                Text(route.id == plan.recommendedRouteID ? "推荐路线" : "备选路线")
                                    .font(.headline)
                                Text("\(duration(route.durationSeconds)) · \(formatDistance(route.distanceMeters))")
                                    .font(.subheadline)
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

                    Button {
                        model.toggleFavorite(route)
                    } label: {
                        Image(systemName: model.isFavorite(route) ? "star.fill" : "star")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(model.isFavorite(route) ? .yellow : .secondary)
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

    private var activeNavigationSection: some View {
        VStack(alignment: .leading) {
            HStack {
                Label(navigationTitle, systemImage: "location.north.fill")
                    .font(.headline)
                Spacer()
                if navigation.state == .rerouting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在重新规划路线")
                }
            }

            Text(navigation.currentInstruction)
                .font(.title3.weight(.semibold))

            HStack {
                if let distance = navigation.distanceToNextStep {
                    Text("下一步 \(formatDistance(distance))")
                }
                Spacer()
                Text("剩余 \(formatDistance(navigation.distanceRemaining))")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
                navigationActions
                VStack { navigationActions }
            }
        }
    }

    private var navigationActions: some View {
        HStack {
            if navigation.state == .navigating {
                Button("暂停", systemImage: "pause.fill") { navigation.pause() }
                    .buttonStyle(.bordered)
            } else if navigation.state == .paused {
                Button("继续", systemImage: "play.fill") { navigation.resume() }
                    .buttonStyle(.borderedProminent)
            }
            Button("结束导航", systemImage: "xmark", role: .destructive) { navigation.stop() }
                .buttonStyle(.bordered)
        }
    }

    private var navigationTitle: String {
        switch navigation.state {
        case .idle: "导航"
        case .navigating: "导航中"
        case .paused: "导航已暂停"
        case .rerouting: "正在重新规划"
        case .arrived: "已到达"
        }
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
    }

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
        mapSelectionTarget = nil
    }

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

#Preview { ContentView() }
