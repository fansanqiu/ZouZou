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
    var favorites: [FavoriteRoute] = []
    var displayedFavorite: FavoriteRoute?
    var isSearching = false
    var isPlanning = false
    var errorMessage: String?

    private let photon = PhotonService()
    private let planner = RoutePlanner()
    private let favoritesURL: URL
    private var recentRouteSignatures: [String] = []
    private var favoritesFileIsReadable = true

    init(favoritesURL: URL? = nil) {
        self.favoritesURL = favoritesURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "ZouZou/favorites.json")
        loadFavorites()
    }

    var selectedRoute: RouteCandidate? {
        if let displayedFavorite { return displayedFavorite.route }
        guard let plan else { return nil }
        return plan.routes.first(where: { $0.id == selectedRouteID }) ?? plan.recommended
    }

    var navigationContext: NavigationContext? {
        if let favorite = displayedFavorite {
            return NavigationContext(
                route: favorite.route,
                origin: favorite.origin,
                destination: favorite.destination,
                activity: favorite.activity,
                pace: favorite.pace,
                targetDurationSeconds: favorite.targetDurationSeconds
            )
        }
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
            displayedFavorite = nil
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

    func isFavorite(_ route: RouteCandidate) -> Bool {
        favorites.contains { $0.route.id == route.id }
    }

    func selectRoute(_ route: RouteCandidate) {
        displayedFavorite = nil
        selectedRouteID = route.id
    }

    func clearPlan() {
        plan = nil
        planOrigin = nil
        planDestination = nil
        displayedFavorite = nil
    }

    func toggleFavorite(_ route: RouteCandidate) {
        if let index = favorites.firstIndex(where: { $0.route.id == route.id }) {
            favorites.remove(at: index)
            saveFavorites()
            return
        }
        guard let origin = planOrigin,
              let destination = planDestination,
              let activity,
              let pace,
              let durationMinutes else {
            errorMessage = "缺少这条路线的起终点或配速信息。"
            return
        }
        favorites.insert(FavoriteRoute(
            route: route,
            origin: origin,
            destination: destination,
            activity: activity,
            pace: pace,
            targetDurationSeconds: TimeInterval(durationMinutes * 60)
        ), at: 0)
        saveFavorites()
    }

    func showFavorite(_ favorite: FavoriteRoute) {
        displayedFavorite = favorite
        selectedRouteID = favorite.route.id
    }

    func deleteFavorite(_ favorite: FavoriteRoute) {
        favorites.removeAll { $0.id == favorite.id }
        if displayedFavorite?.id == favorite.id { displayedFavorite = nil }
        saveFavorites()
    }

    private func loadFavorites() {
        guard FileManager.default.fileExists(atPath: favoritesURL.path) else { return }
        do {
            favorites = try JSONDecoder().decode([FavoriteRoute].self, from: Data(contentsOf: favoritesURL))
        } catch {
            favoritesFileIsReadable = false
            errorMessage = "收藏文件无法读取，原文件已保留。"
        }
    }

    private func saveFavorites() {
        guard favoritesFileIsReadable else {
            errorMessage = "收藏文件无法读取，本次更改未写入磁盘。"
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: favoritesURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try JSONEncoder().encode(favorites).write(to: favoritesURL, options: .atomic)
        } catch {
            errorMessage = "收藏保存失败：\(error.localizedDescription)"
        }
    }
}
