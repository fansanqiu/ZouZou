import SwiftUI

struct ContentView: View {
    let provider: MapProvider
    let changeProvider: (MapProvider) -> Void
    /// 最低高度：选点页露出搜索框和第一项，路线页露出起终点卡片。
    private static let peekDetent = PresentationDetent.height(200)
    /// 选点页和路线页共用同一组档位，在两页之间切换时高度保持不变。
    private static let sheetDetents: Set<PresentationDetent> = [peekDetent, .medium, .large]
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

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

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
        .alert("使用\(provider.title)", isPresented: $showingConsent) {
            Button("允许") {
                hasConsent = true
                location.request()
            }
            Button("稍后", role: .cancel) {}
        } message: {
            Text(provider.consentMessage)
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
            RoutePageView(
                model: model,
                isWideLayout: isWideLayout,
                isDurationWheelExpanded: $isDurationWheelExpanded,
                detailRouteID: $detailRouteID,
                depart: depart(on:),
                changeDestination: closeRoutePage
            )
            // 起终点显示在内容顶部的卡片里，导航栏只保留关闭按钮。
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", systemImage: "xmark", action: closeRoutePage)
                }
            }
            .navigationDestination(item: $detailRouteID) { id in
                routeDetail(id)
            }
            // 再次规划后详情页里的路线不在新的批次中时，回到路线页。
            .onChange(of: model.plan?.routes.map(\.id)) { _, ids in
                if let detailRouteID, ids?.contains(detailRouteID) != true { self.detailRouteID = nil }
            }
        } else {
            DestinationPickerView(
                model: model,
                isDestinationFocused: $isDestinationFocused,
                isWideLayout: isWideLayout,
                choose: chooseDestination
            )
            .overlay(alignment: .bottomTrailing) {
                providerMenu.padding(.trailing, 16).padding(.bottom, 8)
            }
            // 选点页没有标题，搜索框固定在顶部。
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var plannerSheet: some View {
        NavigationStack {
            panel
                .navigationBarTitleDisplayMode(.inline)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheetHeight = $0 }
        .presentationDetents(Self.sheetDetents, selection: $sheetDetent)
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
            VStack(spacing: 12) {
                Text(provider.consentMessage)
                if provider == .amap {
                    Link("高德地图开放平台隐私政策", destination: URL(string: "https://lbs.amap.com/pages/privacy/")!)
                }
            }
        } actions: {
            Button("查看说明") { showingConsent = true }
                .buttonStyle(.borderedProminent)
            providerMenu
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
        mapView
        .accessibilityLabel("路线地图")
        .accessibilityHint(isPickingDestination ? "拖动地图，把大头针移到终点" : "显示起点、终点和路线")
        .ignoresSafeArea(edges: isWideLayout ? [] : .all)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                if navigation.isActive {
                    NavigationCard(navigation: navigation)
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
                    isFollowingUser: $isFollowingUser,
                    recenterRequest: $recenterRequest
                )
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

    private var providerMenu: some View {
        Menu {
            ForEach(MapProvider.allCases) { option in
                Button { changeProvider(option) } label: {
                    Label(option.title, systemImage: option == provider ? "checkmark" : "map")
                }
                .disabled(!option.isSupported)
            }
        } label: {
            Label(provider.title, systemImage: "map")
                .font(.caption)
                .padding(8)
                .background(.regularMaterial, in: .capsule)
        }
        .accessibilityLabel("切换地图方案，当前\(provider.title)")
    }

    @ViewBuilder private var mapView: some View {
        if provider == .amap {
            #if targetEnvironment(simulator)
            Text("高德地图 SDK 请使用 iPhone 真机运行。")
            #else
            AMapRouteMapView(
                routes: mapRoutes, selectedRouteID: mapSelectedRouteID,
                origin: mapOrigin, destination: mapDestination,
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
        // 搜索时升到了全高：收起键盘后回到中等高度，露出地图上的终点；其余高度保持不变。
        if sheetDetent == .large { sheetDetent = .medium }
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
