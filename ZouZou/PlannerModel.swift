import Foundation
import Observation

@MainActor
@Observable
final class PlannerModel {
    private(set) var activity: Activity = .cycling
    private(set) var durationMinutes = TargetDuration.initial
    private(set) var pace = Pace.initial(for: .cycling)
    var destinationQuery = ""
    var selectedPlace: Place?
    var searchResults: [Place] = []
    var plan: RoutePlan?
    var selectedRouteID: UUID?
    private(set) var planOrigin: Coordinate?
    private(set) var planDestination: Place?
    var isSearching = false
    var isPlanning = false
    var errorMessage: String?

    /// 定位状态作为输入，由视图层根据定位适配器写入。授权种类变化时清空批次；精确位置下的坐标更新不算变化。
    var locationState: LocationState {
        didSet { if locationState.kind != oldValue.kind { clearPlan() } }
    }

    private let placeSearch: any PlaceSearching
    private let planner: RoutePlanner
    /// 偏好存储；测试时传入独立的 suite。
    let preferences: UserDefaults
    private var recentRouteSignatures: [String] = []

    /// 旧版本把收藏写在 Application Support 下；启动时清理掉这份个人位置数据。
    init(
        planner: RoutePlanner = RoutePlanner(),
        placeSearch: any PlaceSearching = PhotonService(),
        preferences: UserDefaults = .standard,
        locationState: LocationState = .notDetermined,
        legacyFavoritesURL: URL? = nil
    ) {
        self.planner = planner
        self.placeSearch = placeSearch
        self.preferences = preferences
        self.locationState = locationState
        let storedActivity = preferences.string(forKey: PreferenceKey.activity).flatMap(Activity.init(rawValue:))
        activity = storedActivity ?? .cycling
        pace = Self.rememberedPace(for: activity, in: preferences)
        let storedDuration = preferences.object(forKey: PreferenceKey.duration) as? Int
        durationMinutes = TargetDuration.options.first { $0 == storedDuration } ?? TargetDuration.initial
        let url = legacyFavoritesURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ZouZou/favorites.json")
        try? FileManager.default.removeItem(at: url)
    }

    var selectedRoute: RouteCandidate? {
        guard let plan else { return nil }
        return plan.routes.first(where: { $0.id == selectedRouteID }) ?? plan.recommended
    }

    var navigationContext: NavigationContext? {
        guard let route = selectedRoute,
              let origin = planOrigin,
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

    var canPlan: Bool {
        selectedPlace != nil && !isPlanning
            && origin != nil
    }

    func chooseActivity(_ value: Activity) {
        activity = value
        pace = Self.rememberedPace(for: value, in: preferences)
        preferences.set(value.rawValue, forKey: PreferenceKey.activity)
        clearPlan()
    }

    func choosePace(_ value: Pace) {
        pace = value
        preferences.set(value.value, forKey: PreferenceKey.pace(for: value.activity))
        clearPlan()
    }

    func chooseDuration(_ minutes: Int) {
        guard TargetDuration.options.contains(minutes), minutes != durationMinutes else { return }
        durationMinutes = minutes
        preferences.set(minutes, forKey: PreferenceKey.duration)
        clearPlan()
    }

    func choose(_ place: Place) {
        selectedPlace = place
        destinationQuery = place.name
        searchResults = []
        clearPlan()
    }

    func search(near origin: Coordinate?) async {
        let query = destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2, selectedPlace?.name != query else {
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

    func createPlan(refreshing: Bool = false) async {
        guard let origin else { errorMessage = locationPrompt ?? AppError.locationUnavailable.localizedDescription; return }
        guard let destination = selectedPlace?.coordinate else {
            errorMessage = "请完成运动方式、时长、速度和终点。"
            return
        }
        isPlanning = true
        errorMessage = nil
        defer { isPlanning = false }
        do {
            let result = try await planner.plan(
                origin: origin,
                destination: destination,
                activity: activity,
                pace: pace,
                targetDuration: TimeInterval(durationMinutes * 60),
                excludingSignatures: refreshing ? Set(recentRouteSignatures) : []
            )
            plan = result
            planOrigin = origin
            planDestination = selectedPlace
            selectedRouteID = result.recommendedRouteID
            for route in result.routes {
                let signature = RoutePlanner.routeSignature(for: route)
                recentRouteSignatures.removeAll { $0 == signature }
                recentRouteSignatures.append(signature)
            }
            if recentRouteSignatures.count > 10 {
                recentRouteSignatures.removeFirst(recentRouteSignatures.count - 10)
            }
        } catch {
            errorMessage = error.localizedDescription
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

    /// 是否显示"前往设置"按钮。
    var offersLocationSettings: Bool { locationPrompt != nil }
}

private extension LocationState {
    enum Kind { case notDetermined, denied, restricted, approximate, precise }

    var kind: Kind {
        switch self {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .approximate: .approximate
        case .precise: .precise
        }
    }
}
