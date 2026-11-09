import Foundation
import Observation

@MainActor
@Observable
final class PlannerModel {
    var activity: Activity?
    var durationText = "" {
        didSet { if durationText != oldValue { clearPlan() } }
    }
    private(set) var pace: Pace?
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

    private let photon = PhotonService()
    private let planner = RoutePlanner()
    private var recentRouteSignatures: [String] = []

    /// 旧版本把收藏写在 Application Support 下；启动时清理掉这份个人位置数据。
    init(legacyFavoritesURL: URL? = nil) {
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
              let destination = planDestination,
              let activity,
              let pace,
              let durationMinutes else { return nil }
        return NavigationContext(
            route: route,
            origin: origin,
            destination: destination,
            activity: activity,
            pace: pace,
            targetDurationSeconds: TimeInterval(durationMinutes * 60)
        )
    }

    var durationMinutes: Int? {
        guard let value = Int(durationText), (10...240).contains(value) else { return nil }
        return value
    }

    var canPlan: Bool {
        activity != nil && pace != nil && selectedPlace != nil && durationMinutes != nil && !isPlanning
    }

    func chooseActivity(_ value: Activity) {
        activity = value
        pace = nil
        clearPlan()
    }

    func choosePace(_ value: Pace) {
        pace = value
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
            searchResults = try await photon.search(query, near: origin)
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createPlan(from origin: Coordinate?, refreshing: Bool = false) async {
        guard let origin else { errorMessage = AppError.locationUnavailable.localizedDescription; return }
        guard let destination = selectedPlace?.coordinate,
              let activity,
              let pace,
              let durationMinutes else {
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

    func selectRoute(_ route: RouteCandidate) {
        selectedRouteID = route.id
    }

    func clearPlan() {
        plan = nil
        planOrigin = nil
        planDestination = nil
    }
}
