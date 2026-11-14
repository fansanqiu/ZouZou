import Foundation
import Observation

/// 页面阶段：选点页（App 打开时的页面）→ 运动设置（弹窗）→ 路线页。
enum PlannerPage: Equatable {
    case picker
    case settings
    case route
}

@MainActor
@Observable
final class PlannerModel {
    /// 视图只读取页面阶段，通过"选择终点""确定运动设置""返回运动设置""关闭"切换。导航开始或停止都不改变它。
    private(set) var page: PlannerPage = .picker
    private(set) var activity: Activity = .cycling
    /// 记住的期望总耗时：只有在运动设置里拨动转盘才改变并写回偏好存储。
    private(set) var rememberedDuration = TargetDuration.initial
    /// 时长下限：直达预计耗时向上取整到 5 分钟一格（不设上限）；尚未得到直达预计耗时时为 nil。
    private(set) var durationFloor: Int?
    private(set) var pace = Pace.initial(for: .cycling)
    /// 最近使用：最新在前，最多 8 个；出发时记录。
    private(set) var recentPlaces: [Place] = []
    var destinationQuery = ""
    var selectedPlace: Place?
    var searchResults: [Place] = []
    /// 附近地点请求的原始结果。
    private var loadedNearby: [Place] = []
    /// 地图最近一次停下时的中心；附近地点还没加载（例如尚未同意地图服务）时，列表仍有一项大头针所在位置可选。
    private var lastMapCenter: Coordinate?

    /// 选点页"附近"列表：第一项是大头针所在位置；大头针离起点不到绕圈半径时第一项改名为"大头针这里"（绕圈）。
    /// 没同意地图服务之前只有这一项：「大头针这里」+ 绕圈，不显示距离、不请求任何地图服务。
    var nearbyPlaces: [Place] {
        guard isMapServiceAllowed else {
            // 坐标只是占位：选中时一律换成用户的位置（见 choose），绝不用地图默认中心。
            return [Place.preConsentPin(at: origin ?? lastMapCenter ?? Coordinate(latitude: 0, longitude: 0))]
        }
        let places = loadedNearby.isEmpty ? (lastMapCenter.map { [Place.pin(at: $0)] } ?? []) : loadedNearby
        guard let first = places.first, first.isPin, isLoopCandidate(first) else { return places }
        let loop = Place.pin(at: first.coordinate, name: Place.pinName, subtitle: first.subtitle)
        return [loop] + places.dropFirst()
    }

    /// 是否绕圈：终点离起点不到绕圈半径（`RoutePlanner.loopRadius`）。
    var isLoop: Bool {
        if isAwaitingOrigin { return true }
        guard let origin, let place = selectedPlace, place.canBeLoop else { return false }
        return RoutePlanner.isLoop(origin: origin, destination: place.coordinate)
    }

    /// 列表项是否算绕圈：离起点不到绕圈半径（200 米）。
    func isLoopCandidate(_ place: Place) -> Bool {
        guard let origin else { return false }
        return RoutePlanner.isLoop(origin: origin, destination: place.coordinate)
    }

    /// 列表项离起点的距离文案，如"离你 1.2 公里"；没有起点时为 nil。
    func distanceDescription(to place: Place) -> String? {
        guard let origin else { return nil }
        return "离你 \(Formatting.distance(place.coordinate.distance(to: origin)))"
    }

    /// 列表项第二行：「大头针这里」（绕圈）只写"跑一圈回到这里"，不显示距离；其余为"离你 1.2 公里 · 地址"。
    func placeDetail(_ place: Place) -> String {
        if place.isPreConsentPin { return place.subtitle }
        if place.isPin, isLoopCandidate(place) {
            return "\(activity == .running ? "跑" : "骑")一圈回到这里"
        }
        return [distanceDescription(to: place), place.subtitle.isEmpty ? nil : place.subtitle]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private(set) var isLoadingNearby = false
    /// 附近地点至少请求完成过一次（成功或失败）。
    private(set) var hasLoadedNearby = false
    /// 附近只有大头针位置、没有别的地点：显示「附近没找到地点，拖动地图试试」。
    var isNearbyEmpty: Bool {
        isMapServiceAllowed && hasLoadedNearby && !isLoadingNearby && nearbyPlaces.count <= 1
    }
    /// 正在查附近地点、列表里还没有别的地点：显示 3 行骨架。
    var showsNearbySkeleton: Bool {
        isMapServiceAllowed && isLoadingNearby && loadedNearby.count <= 1
    }
    /// 地图正在移动（大头针抬起）：从开始移动到下一次附近地点请求开始。
    private(set) var isPinMoving = false
    /// 最近一次请求附近地点的中心。
    private var nearbyCenter: Coordinate?
    /// 大头针所在位置还没确定：地图移动中或附近地点加载中。此时列表第一项显示"正在定位…"。
    /// 没同意地图服务或定位被拒时不显示"正在定位…"（不会有附近地点请求能结束它）。
    var isLocatingPin: Bool {
        guard isMapServiceAllowed, locationPrompt == nil else { return false }
        return isPinMoving || isLoadingNearby
    }

    /// 地图开始移动。只在选点页有意义（别的页面没有大头针，也不会请求附近地点）。
    func mapWillMove() {
        // 没同意地图服务时不会去查附近地点，大头针这一项一直可点。
        guard isMapServiceAllowed, page == .picker else { return }
        isPinMoving = true
        pinMoveGeneration += 1
    }

    /// 地图停下。中心没变（不会再请求附近地点）或还没同意地图服务（不会请求附近地点）时立即结束定位状态；
    /// 否则等附近地点请求开始——但最多等 `pinSettleTimeout`：请求没来（例如镜头移动被打断、停下事件丢了）
    /// 也不让「正在定位…」一直挂着。
    func mapDidStop(at center: Coordinate) {
        lastMapCenter = center
        if center == nearbyCenter || !isMapServiceAllowed || page != .picker {
            isPinMoving = false
            return
        }
        settlePinMoveSoon()
    }

    /// 地图停下之后多久还没有附近地点请求，就结束「正在定位…」。
    static let pinSettleTimeout: Duration = .seconds(1)
    @ObservationIgnored private var pinMoveGeneration = 0
    @ObservationIgnored private var pinSettleTask: Task<Void, Never>?

    private func settlePinMoveSoon() {
        let generation = pinMoveGeneration
        pinSettleTask?.cancel()
        pinSettleTask = Task { [weak self] in
            try? await Task.sleep(for: Self.pinSettleTimeout)
            guard let self, !Task.isCancelled, generation == pinMoveGeneration else { return }
            isPinMoving = false
        }
    }

    /// 离开或回到选点页：清掉移动/定位中的残留状态。
    private func resetPinMotion() {
        pinSettleTask?.cancel()
        pinSettleTask = nil
        pinMoveGeneration += 1
        isPinMoving = false
    }

    /// 是否已同意地图服务；没同意之前不请求附近地点，列表第一项直接是可点的大头针位置（点了先出同意卡）。
    var isMapServiceAllowed = true {
        didSet { if !isMapServiceAllowed { isPinMoving = false } }
    }
    var plan: RoutePlan?
    var selectedRouteID: UUID?
    private(set) var planOrigin: Coordinate?
    private(set) var planDestination: Place?
    var isSearching = false
    var isPlanning = false
    var errorMessage: String? {
        didSet { if errorMessage == nil { isLoopUnavailable = false } }
    }
    /// 当前失败是「服务正常、但附近绕不出合适的圈」（区别于网络或服务出错）。
    private(set) var isLoopUnavailable = false

    /// 定位状态作为输入，由视图层根据定位适配器写入。授权种类变化时清空批次；精确位置下的坐标更新不算变化。
    var locationState: LocationState {
        didSet {
            if !locationState.isSameCase(as: oldValue) {
                cancelPlanning()
                clearPlan()
            }
            // 先选了「大头针这里」/绕圈记录、位置还没到：位置一到就把终点放到用户的位置。
            if isAwaitingOrigin, let origin, let place = selectedPlace {
                selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
                isAwaitingOrigin = false
            }
            if origin == nil, page == .picker { isAwaitingOrigin = false }
            // 在路线页等到了当前位置（或授权恢复后有了位置）时开始规划；运动设置里只在点"好"时规划。
            if page == .route, oldValue.preciseCoordinate == nil, origin != nil { startPlanning() }
        }
    }

    private let placeSearch: any PlaceSearching
    private let nearbySearch: any NearbyPlaceSearching
    private let planner: RoutePlanner
    /// 偏好存储；测试时传入独立的 suite。
    let preferences: UserDefaults
    private var recentRouteSignatures: [String] = []
    private var nearbyGeneration = 0
    /// 每次规划的代号；结果返回时代号不是最新的就丢弃。
    private var planGeneration = 0
    /// 当前（或最近一次）规划任务；新规划开始或关闭路线页时取消。测试可等待它完成。
    @ObservationIgnored private(set) var planning: Task<Void, Never>?

    init(
        planner: RoutePlanner = RoutePlanner(),
        placeSearch: any PlaceSearching = MapKitPlaceService(),
        nearbySearch: any NearbyPlaceSearching = MapKitPlaceService(),
        preferences: UserDefaults = .standard,
        locationState: LocationState = .notDetermined
    ) {
        self.planner = planner
        self.placeSearch = placeSearch
        self.nearbySearch = nearbySearch
        self.preferences = preferences
        self.locationState = locationState
        let storedActivity = preferences.string(forKey: PreferenceKey.activity).flatMap(Activity.init(rawValue:))
        activity = storedActivity ?? .cycling
        pace = Self.rememberedPace(for: activity, in: preferences)
        let storedDuration = preferences.object(forKey: PreferenceKey.duration) as? Int
        rememberedDuration = storedDuration.map(TargetDuration.sanitized) ?? TargetDuration.initial
        recentPlaces = RecentPlaces.load(from: preferences)
    }

    /// 有效期望总耗时 = max(记住的期望总耗时, 时长下限)。
    var durationMinutes: Int { max(rememberedDuration, durationFloor ?? 0) }

    /// 设定的时长走不到终点、按直达时长调高了：路线页只给一条"直达"路线。
    var isDurationAdjusted: Bool {
        guard let floor = durationFloor else { return false }
        return floor > rememberedDuration
    }

    /// 记忆值低于下限、被自动调高时的提示。
    var durationAdjustmentNotice: String? {
        guard isDurationAdjusted, let floor = durationFloor else { return nil }
        return "你设的 \(rememberedDuration) 分钟走不到这里，已按直达时长调整为 \(floor) 分钟。"
    }

    /// 转盘档位：10–90 分钟每 5 分钟一档。
    var durationOptions: [Int] { TargetDuration.options }

    /// 记住的时长按当前配速能跑/骑到的距离（米），用于运动设置地图上的浅绿圈。
    var reachMeters: Double {
        pace.distance(for: TimeInterval(rememberedDuration * 60))
    }

    /// 终点是否在浅绿圈里。
    var isDestinationReachable: Bool {
        guard !isAwaitingOrigin, let origin, let place = selectedPlace else { return false }
        return place.coordinate.distance(to: origin) <= reachMeters
    }

    /// 终点离起点的直线距离（米）；没有起点或终点时为 nil。
    var destinationDistance: Double? {
        guard !isAwaitingOrigin, let origin, let place = selectedPlace else { return nil }
        return place.coordinate.distance(to: origin)
    }

    var selectedRoute: RouteCandidate? {
        guard let plan else { return nil }
        return plan.routes.first(where: { $0.id == selectedRouteID }) ?? plan.recommended
    }

    var navigationContext: NavigationContext? {
        selectedRoute.flatMap(navigationContext(for:))
    }

    /// 从某张路线卡片出发时的导航上下文。
    func navigationContext(for route: RouteCandidate) -> NavigationContext? {
        guard let origin = planOrigin,
              let destination = planDestination else { return nil }
        return NavigationContext(
            route: route,
            origin: origin,
            destination: destination,
            activity: activity,
            pace: pace,
            targetDurationSeconds: TimeInterval(durationMinutes * 60)
        )
    }

    /// "出发"不可用的原因；可用时为 nil。规则与导航控制器的开始半径一致。
    func departureUnavailableReason(for route: RouteCandidate) -> String? {
        guard let current = origin else { return locationPrompt ?? AppError.locationUnavailable.localizedDescription }
        guard let start = planOrigin ?? route.coordinates.first else { return AppError.noRoute.localizedDescription }
        return NavigationGeometry.canStart(at: current, routeOrigin: start) ? nil : "离路线起点超过 \(Int(NavigationGeometry.maximumStartDistance)) 米"
    }

    /// 切换跑步/骑行：配速重置为该方式的「日常」。点已选中的方式不变。
    func chooseActivity(_ value: Activity) {
        guard value != activity else { return }
        activity = value
        durationFloor = nil
        pace = Pace.initial(for: value)
        preferences.set(value.rawValue, forKey: PreferenceKey.activity)
        preferences.set(pace.value, forKey: PreferenceKey.pace(for: value))
        parametersChanged()
    }

    /// 选配速：只接受三档预设，其它值取最近的预设。
    func choosePace(_ value: Pace) {
        let preset = Pace.nearest(to: value.value, for: value.activity)
        guard preset.activity == activity else { return }
        pace = preset
        durationFloor = nil
        preferences.set(preset.value, forKey: PreferenceKey.pace(for: preset.activity))
        parametersChanged()
    }

    /// 拨动转盘：写回偏好存储。不在 10–90 分钟档位里的值不可选。
    func chooseDuration(_ minutes: Int) {
        guard TargetDuration.options.contains(minutes), minutes != rememberedDuration else { return }
        rememberedDuration = minutes
        preferences.set(minutes, forKey: PreferenceKey.duration)
        durationFloor = nil
        parametersChanged()
    }

    /// 选择终点：设置终点并弹出运动设置（此时还不规划）；搜索词保留。没有精确定位时不响应。
    func choose(_ place: Place) {
        guard canChooseDestination else { return }
        cancelPlanning()
        clearPlan()
        errorMessage = nil
        // 最近使用里的绕圈记录、同意前的「大头针这里」：在用户现在的位置绕圈。
        // 位置还没到时先记下，等位置到了再定坐标（不用占位坐标算距离）。
        isAwaitingOrigin = false
        if place.isLoopRecord || place.isPreConsentPin {
            if let origin {
                selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
            } else {
                selectedPlace = place
                isAwaitingOrigin = true
            }
        } else {
            selectedPlace = place
        }
        isPinMoving = false
        snapLoopDestination()
        durationFloor = nil
        page = .settings
    }

    /// 运动设置里点"好"：进入路线页并开始规划。
    func confirmSettings() {
        // 界面上「好」在等位置时不可点（canConfirmSettings）；模型层仍允许先进路线页、位置到了再规划。
        guard page == .settings, selectedPlace != nil else { return }
        snapLoopDestination()
        durationFloor = nil
        page = .route
        startPlanning()
    }

    /// 绕圈地点在等用户的位置：终点坐标还不能用。
    private(set) var isAwaitingOrigin = false

    /// 运动设置里「好」可点：有终点且有用户的位置。
    var canConfirmSettings: Bool {
        page == .settings && selectedPlace != nil && origin != nil && !isAwaitingOrigin
    }

    /// 运动设置标题旁的小字：等位置时「正在找你的位置…」，绕圈「家门口绕圈」，否则「去人民公园 · 1.2 公里」。
    var settingsSubtitle: String {
        if origin == nil || isAwaitingOrigin { return "正在找你的位置…" }
        if isLoop { return "家门口绕圈" }
        let name = selectedPlace?.name ?? "终点"
        guard let distance = destinationDistance else { return "去\(name)" }
        return "去\(name) · \(Formatting.distance(distance))"
    }

    /// 路线页点 ✕：取消规划、清空批次，回到运动设置；终点保留。
    func backToSettings() {
        guard page == .route else { return }
        cancelPlanning()
        clearPlan()
        errorMessage = nil
        durationFloor = nil
        page = .settings
    }

    /// 关闭运动设置或路线页（下滑、✕、小结点完成）：取消进行中的规划，清空批次，回到选点页并取消选中的地点。
    func closeRoutePage() {
        cancelPlanning()
        clearPlan()
        // 路线页的失败提示只属于路线页：回到选点页时不再弹出。
        errorMessage = nil
        durationFloor = nil
        selectedPlace = nil
        isAwaitingOrigin = false
        page = .picker
        resetPinMotion()
    }

    // MARK: - 最近使用

    /// 出发时记下终点：最新在前，去重（同一编号或相距不到 30 米），最多 8 个。绕圈记为「我的位置附近 · 绕圈」。
    func recordRecent(_ place: Place) {
        var entry = place
        if place.isLoopRecord {
            entry = Place.loopRecord(at: place.coordinate)
        } else if place.canBeLoop, let origin, RoutePlanner.isLoop(origin: origin, destination: place.coordinate) {
            entry = Place.loopRecord(at: origin)
        }
        recentPlaces = RecentPlaces.inserting(entry, into: recentPlaces)
        RecentPlaces.save(recentPlaces, to: preferences)
    }

    func removeRecent(_ place: Place) {
        recentPlaces.removeAll { $0.id == place.id }
        RecentPlaces.save(recentPlaces, to: preferences)
    }

    /// 换一批：在相同输入下再次规划，避开最近十条路线的签名。
    func changeBatch() {
        startPlanning(changingBatch: true)
    }

    /// 规划失败后重试：用相同参数做一次普通规划，不避开最近的路线签名。
    func retry() {
        startPlanning()
    }

    /// 参数变化：清空旧批次；在路线页时取消旧规划并再次规划。
    private func parametersChanged() {
        if page == .route {
            startPlanning()
        } else {
            clearPlan()
        }
    }

    /// 取消旧规划，清空批次，开始一次新的规划。没有当前位置时只清空批次，等位置到达后再规划。
    private func startPlanning(changingBatch: Bool = false) {
        cancelPlanning()
        if !changingBatch { clearPlan() }
        errorMessage = nil
        guard origin != nil else { return }
        let generation = planGeneration
        isPlanning = true
        planning = Task { await runPlan(generation: generation, changingBatch: changingBatch) }
    }

    /// 让进行中的规划失效：取消任务并推进代号，晚到的结果会被丢弃。
    private func cancelPlanning() {
        planning?.cancel()
        planGeneration += 1
        isPlanning = false
    }

    /// 选点页列表项是否可选：只有授权了精确定位才可选（坐标可以尚未取得）。
    var canChooseDestination: Bool {
        if case .precise = locationState { return true }
        return false
    }

    /// 地图停止拖动后调用：防抖后请求附近地点。调用方取消任务时丢弃结果。
    func loadNearby(around center: Coordinate) async {
        nearbyGeneration += 1
        let generation = nearbyGeneration
        isLoadingNearby = true
        isPinMoving = false
        nearbyCenter = center
        defer {
            if generation == nearbyGeneration {
                isLoadingNearby = false
                isPinMoving = false
                if !Task.isCancelled { hasLoadedNearby = true }
            }
        }
        do {
            try await Task.sleep(for: .milliseconds(400))
            let places = try await nearbySearch.places(near: center)
            try Task.checkCancellation()
            // 有更新的请求时，旧结果不改写列表。
            if generation == nearbyGeneration { loadedNearby = places }
        } catch is CancellationError {
        } catch {
            // 附近列表失败时只保留大头针所在位置，不弹错误。
            if !Task.isCancelled, generation == nearbyGeneration {
                loadedNearby = [Place.pin(at: center)]
            }
        }
    }

    func search() async {
        let query = destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 1 else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            try await Task.sleep(for: .milliseconds(350))
            try Task.checkCancellation()
            searchResults = try await placeSearch.search(query, near: origin)
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 绕圈时终点吸附为起点坐标。
    private func snapLoopDestination() {
        guard !isAwaitingOrigin, isLoop, let origin, let place = selectedPlace, place.coordinate != origin else { return }
        selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
    }

    private func runPlan(generation: Int, changingBatch: Bool) async {
        snapLoopDestination()
        guard let origin, let place = selectedPlace else { return }
        do {
            // 先得到规划依据（是否绕圈、时长下限），再按有效期望总耗时完整规划（复用其中的直达请求）。
            let basis = try await planner.basis(for: request(from: origin, to: place, changingBatch: changingBatch))
            guard generation == planGeneration else { return }
            durationFloor = basis.durationFloorMinutes
            // 设定的时长走不到终点：只给直达路线，不绕行。
            let result = isDurationAdjusted
                ? try planner.directPlan(request(from: origin, to: place, changingBatch: false), basis: basis)
                : try await planner.plan(request(from: origin, to: place, changingBatch: changingBatch), basis: basis)
            guard generation == planGeneration else { return }
            apply(result, origin: origin, destination: place)
        } catch {
            guard generation == planGeneration else { return }
            isPlanning = false
            // 失败时保留参数和终点，只给出提示。
            errorMessage = error.localizedDescription
            if case AppError.loopUnavailable = error { isLoopUnavailable = true } else { isLoopUnavailable = false }
        }
    }

    /// 按当前输入组成规划请求；换一批时避开最近十条路线的签名。
    private func request(from origin: Coordinate, to place: Place, changingBatch: Bool) -> RoutePlanRequest {
        RoutePlanRequest(
            origin: origin,
            destination: place.coordinate,
            activity: activity,
            pace: pace,
            targetDuration: TimeInterval(durationMinutes * 60),
            excludingSignatures: changingBatch ? Set(recentRouteSignatures) : [],
            forcesPointToPoint: !place.canBeLoop
        )
    }

    private func apply(_ result: RoutePlan, origin: Coordinate, destination place: Place) {
        isPlanning = false
        plan = result
        planOrigin = origin
        planDestination = place
        selectedRouteID = result.recommendedRouteID
        for route in result.routes {
            let signature = RoutePlanner.routeSignature(for: route)
            recentRouteSignatures.removeAll { $0 == signature }
            recentRouteSignatures.append(signature)
        }
        if recentRouteSignatures.count > 10 {
            recentRouteSignatures.removeFirst(recentRouteSignatures.count - 10)
        }
    }

    /// 偏好存储的键。读到的时长规整到最近的档位，配速取最近的预设。
    private enum PreferenceKey {
        static let activity = "activity"
        static let duration = "duration"
        static func pace(for activity: Activity) -> String { "pace.\(activity.rawValue)" }
    }

    private static func rememberedPace(for activity: Activity, in preferences: UserDefaults) -> Pace {
        guard let stored = preferences.object(forKey: PreferenceKey.pace(for: activity)) as? Double else {
            return Pace.initial(for: activity)
        }
        return Pace.nearest(to: stored, for: activity)
    }

    func selectRoute(_ route: RouteCandidate) {
        selectedRouteID = route.id
    }

    func clearPlan() {
        plan = nil
        planOrigin = nil
        planDestination = nil
    }

    // MARK: - 定位与起点

    /// 起点：只取当前精确定位。
    var origin: Coordinate? {
        if case .precise(let coordinate) = locationState { return coordinate }
        return nil
    }

    /// 起点区提示；未决定和精确位置时不显示。
    var locationPrompt: String? {
        switch locationState {
        case .denied, .restricted: "打开定位后才能规划路线"
        case .approximate: "需要开启精确位置"
        case .notDetermined, .precise: nil
        }
    }

    /// 起点行文字；有提示（locationPrompt）时不显示。
    var originStatus: String {
        switch locationState {
        case .notDetermined: "等待定位授权"
        case .precise(.none): "正在获取当前位置"
        default: "当前位置"
        }
    }

    /// 是否显示"前往设置"按钮。
    var offersLocationSettings: Bool { locationPrompt != nil }
}

private extension LocationState {
    var preciseCoordinate: Coordinate? {
        if case .precise(let coordinate) = self { return coordinate }
        return nil
    }

    /// 只比较授权种类，忽略坐标。
    func isSameCase(as other: LocationState) -> Bool {
        switch (self, other) {
        case (.notDetermined, .notDetermined), (.denied, .denied), (.restricted, .restricted),
             (.approximate, .approximate), (.precise, .precise): true
        default: false
        }
    }
}

/// 最近使用的地点：存在偏好存储里的 JSON，键为 "recentPlaces"。
enum RecentPlaces {
    static let key = "recentPlaces"
    static let limit = 8

    static func load(from preferences: UserDefaults) -> [Place] {
        guard let data = preferences.data(forKey: key),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return Array(places.prefix(limit))
    }

    static func save(_ places: [Place], to preferences: UserDefaults) {
        guard let data = try? JSONEncoder().encode(places) else { return }
        preferences.set(data, forKey: key)
    }

    /// 放到最前；去掉同一个地方的旧记录，超出 8 个时丢掉最旧的。大头针位置换成按坐标的编号，避免互相冲突。
    static func inserting(_ place: Place, into places: [Place]) -> [Place] {
        let entry = place.isPin
            ? Place(id: "recent-\(place.coordinate.latitude),\(place.coordinate.longitude)", name: place.name,
                    subtitle: place.subtitle, coordinate: place.coordinate, category: place.category)
            : place
        // 绕圈记录只留一条（写的都是「我的位置附近 · 绕圈」）；地点之间按同一个地方去重。
        let rest = places.filter { other in
            if entry.isLoopRecord || other.isLoopRecord { return entry.isLoopRecord != other.isLoopRecord }
            return !other.isSamePlace(as: entry) && other.id != entry.id
        }
        return Array(([entry] + rest).prefix(limit))
    }
}

/// 旧版本把收藏写在 Application Support 下；启动时清理掉这份个人位置数据。
enum LegacyFavorites {
    static func remove(at url: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "ZouZou/favorites.json")) {
        try? FileManager.default.removeItem(at: url)
    }
}
