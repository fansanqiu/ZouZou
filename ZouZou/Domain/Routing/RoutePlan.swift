import Foundation

struct RouteCandidate: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let distanceMeters: Double
    let durationSeconds: TimeInterval
    let coordinates: [Coordinate]
    let navigationSteps: [NavigationStep]?
    let detourRatio: Double
    let repeatedSegmentRatio: Double

    init(
        id: UUID = UUID(),
        distanceMeters: Double,
        durationSeconds: TimeInterval,
        coordinates: [Coordinate],
        navigationSteps: [NavigationStep]? = nil,
        detourRatio: Double = 1,
        repeatedSegmentRatio: Double = 0
    ) {
        self.id = id
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.coordinates = coordinates
        self.navigationSteps = navigationSteps
        self.detourRatio = detourRatio
        self.repeatedSegmentRatio = repeatedSegmentRatio
    }
}

enum RouteMatch: String, Sendable {
    case matched
    case closest
    case direct

    var title: String {
        switch self {
        case .matched: "达到目标"
        case .closest: "最接近目标"
        case .direct: "直达路线"
        }
    }
}

struct RoutePlan: Sendable {
    let routes: [RouteCandidate]
    let recommendedRouteID: UUID
    let match: RouteMatch

    var recommended: RouteCandidate {
        routes.first(where: { $0.id == recommendedRouteID }) ?? routes[0]
    }
}
