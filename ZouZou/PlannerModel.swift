import Foundation
import Observation

/// 页面阶段：选点页（首页）与路线页。路线详情页属于路线页内部，不是单独的阶段。
enum PlannerPage: Equatable {
    case picker
    case route
}

@MainActor
@Observable
final class PlannerModel {
    /// 视图只读取页面阶段，通过"选择终点""关闭路线页"切换。导航开始或停止都不改变它，因此导航停止后仍停留在路线页。
    private(set) var page: PlannerPage = .picker
    private(set) var activity: Activity = .cycling
    /// 记住的期望总耗时：只有手动拨动滚轮才改变并写回偏好存储。
    private(set) var rememberedDuration = TargetDuration.initial
    /// 时长下限：直达预计耗时向上取整到档位；尚未得到直达预计耗时时为 nil。
    private(set) var durationFloor: Int?
    private(set) var pace = Pace.initial(for: .cycling)
    var destinationQuery = ""
    var selectedPlace: Place?
    var searchResults: [Place] = []
    /// 附近地点请求的原始结果。
    private var loadedNearby: [Place] = []
    /// 选点页列表：大头针附近的地点，第一项是大头针所在位置；大头针离起点不到 200 米时第一项为"回到起点（绕圈）"。
    var nearbyPlaces: [Place] {
        guard let first = loadedNearby.first, first.id == MapKitPlaceService.pinPlaceID,
              let origin, RoutePlanner.isLoop(origin: origin, destination: first.coordinate) else { return loadedNearby }
        let loop = Place(id: first.id, name: "回到起点（绕圈）", subtitle: "", coordinate: origin)
        return [loop] + loadedNearby.dropFirst()
    }

    /// 是否绕圈：终点离起点不到 200 米。
    var isLoop: Bool {
        guard let origin, let place = selectedPlace else { return false }
        return RoutePlanner.isLoop(origin: origin, destination: place.coordinate)
    }
    private(set) var isLoadingNearby = false
    var plan: RoutePlan?
    var selectedRouteID: UUID?
    private(set) var planOrigin: Coordinate?
    private(set) var planDestination: Place?
    var isSearching = false
    var isPlanning = false
    var errorMessage: String?

    /// 定位状态作为输入，由视图层根据定位适配器写入。授权种类变化时清空批次；精确位置下的坐标更新不算变化。
    var locationState: LocationState {
        didSet {
            if !locationState.isSameCase(as: oldValue) {
                cancelPlanning()
                clearPlan()
            }
            // 在路线页等到了当前位置（或授权恢复后有了位置）时开始规划。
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
        rememberedDuration = TargetDuration.options.first { $0 == storedDuration } ?? TargetDuration.initial
    }

    /// 有效期望总耗时 = max(记住的期望总耗时, 时长下限)。
    var durationMinutes: Int { max(rememberedDuration, durationFloor ?? 0) }

    /// 记忆值低于下限、被自动调高时的提示。
    var durationAdjustmentNotice: String? {
        guard let floor = durationFloor, floor > rememberedDuration else { return nil }
        return "已调整为至少 \(floor) 分钟"
    }

    /// 滚轮档位：只列出不低于时长下限的档位。
    var durationOptions: [Int] {
        TargetDuration.options.filter { $0 >= durationFloor ?? 0 }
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
        return NavigationGeometry.canStart(at: current, routeOrigin: start) ? nil : "离路线起点超过 200 米"
    }

    func chooseActivity(_ value: Activity) {
        activity = value
        durationFloor = nil
        pace = Self.rememberedPace(for: value, in: preferences)
        preferences.set(value.rawValue, forKey: PreferenceKey.activity)
        parametersChanged()
    }

    func choosePace(_ value: Pace) {
        pace = value
        durationFloor = nil
        preferences.set(value.value, forKey: PreferenceKey.pace(for: value.activity))
        parametersChanged()
    }

    /// 手动拨动滚轮：写回偏好存储。低于时长下限的档位不可选；有效期望总耗时变化时才重新规划。
    func chooseDuration(_ minutes: Int) {
        guard durationOptions.contains(minutes) else { return }
        let previous = durationMinutes
        rememberedDuration = minutes
        preferences.set(minutes, forKey: PreferenceKey.duration)
        if durationMinutes != previous { parametersChanged() }
    }

    /// 选择终点：设置终点并进入路线页；搜索词保留，以便返回选点页时继续使用。没有精确定位时不响应。
    func choose(_ place: Place) {
        guard canChooseDestination else { return }
        selectedPlace = place
        snapLoopDestination()
        durationFloor = nil
        page = .route
        startPlanning()
    }

    /// 关闭路线页：取消进行中的规划，清空批次，回到选点页。终点保留，供地图回到原位。
    func closeRoutePage() {
        cancelPlanning()
        clearPlan()
        durationFloor = nil
        page = .picker
    }

    /// 换一批：排除最近见过的路线后重新规划。
    func refresh() {
        startPlanning(refreshing: true)
    }

    /// 参数变化：清空旧批次；在路线页时取消旧规划并重新规划。
    private func parametersChanged() {
        if page == .route {
            startPlanning()
        } else {
            clearPlan()
        }
    }

    /// 取消旧规划，清空批次，开始一次新的规划。没有当前位置时只清空批次，等位置到达后再规划。
    private func startPlanning(refreshing: Bool = false) {
        cancelPlanning()
        if !refreshing { clearPlan() }
        errorMessage = nil
        guard origin != nil else { return }
        let generation = planGeneration
        isPlanning = true
        planning = Task { await runPlan(generation: generation, refreshing: refreshing) }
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
        defer { if generation == nearbyGeneration { isLoadingNearby = false } }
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
                loadedNearby = [Place(id: MapKitPlaceService.pinPlaceID, name: "地图上的位置", subtitle: "", coordinate: center)]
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
        guard isLoop, let origin, let place = selectedPlace, place.coordinate != origin else { return }
        selectedPlace = Place(id: place.id, name: place.name, subtitle: place.subtitle, coordinate: origin)
    }

    private func runPlan(generation: Int, refreshing: Bool) async {
        snapLoopDestination()
        guard let origin, let place = selectedPlace else { return }
        do {
            if isLoop {
                // 绕圈：时长下限为 10 分钟，不发直达请求。
                durationFloor = RoutePlanner.loopMinimumMinutes
                let result = try await planner.plan(
                    origin: origin,
                    destination: place.coordinate,
                    activity: activity,
                    pace: pace,
                    targetDuration: TimeInterval(durationMinutes * 60),
                    excludingSignatures: refreshing ? Set(recentRouteSignatures) : []
                )
                guard generation == planGeneration else { return }
                apply(result, origin: origin, destination: place)
                return
            }
            // 先得到直达预计耗时，计算时长下限，再按有效期望总耗时完整规划（复用这次直达请求）。
            let direct = try await planner.directRoute(origin: origin, destination: place.coordinate, activity: activity)
            guard generation == planGeneration else { return }
            durationFloor = TargetDuration.floor(directSeconds: pace.duration(for: direct.distanceMeters))
            let result = try await planner.plan(
                origin: origin,
                destination: place.coordinate,
                activity: activity,
                pace: pace,
                targetDuration: TimeInterval(durationMinutes * 60),
                excludingSignatures: refreshing ? Set(recentRouteSignatures) : [],
                direct: direct
            )
            guard generation == planGeneration else { return }
            apply(result, origin: origin, destination: place)
        } catch {
            guard generation == planGeneration else { return }
            isPlanning = false
            // 失败时保留参数和终点，只给出提示。
            errorMessage = error.localizedDescription
        }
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

    /// 偏好存储的键。读到的值不在当前选项内时回落到初始默认值。
    private enum PreferenceKey {
        static let activity = "activity"
        static let duration = "duration"
        static func pace(for activity: Activity) -> String { "pace.\(activity.rawValue)" }
    }

    private static func rememberedPace(for activity: Activity, in preferences: UserDefaults) -> Pace {
        let stored = preferences.object(forKey: PreferenceKey.pace(for: activity)) as? Double
        return Pace.options(for: activity).first { $0.value == stored } ?? Pace.initial(for: activity)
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
        case .denied, .restricted: "需要定位权限才能规划路线"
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

/// 旧版本把收藏写在 Application Support 下；启动时清理掉这份个人位置数据。
enum LegacyFavorites {
    static func remove(at url: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "ZouZou/favorites.json")) {
        try? FileManager.default.removeItem(at: url)
    }
}
