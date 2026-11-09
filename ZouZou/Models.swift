import CoreLocation
import Foundation

struct Coordinate: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
    case running
    case cycling

    var id: Self { self }
    var title: String { self == .running ? "跑步" : "骑行" }
    var symbol: String { self == .running ? "figure.run" : "bicycle" }
    var costing: String { self == .running ? "pedestrian" : "bicycle" }
}

struct Pace: Codable, Equatable, Sendable {
    let activity: Activity
    let value: Double

    func duration(for distanceMeters: Double) -> TimeInterval {
        switch activity {
        case .running:
            return distanceMeters / 1_000 * value * 60
        case .cycling:
            return distanceMeters / 1_000 / value * 3_600
        }
    }

    var label: String {
        switch activity {
        case .running:
            let minutes = Int(value)
            let seconds = Int((value - Double(minutes)) * 60)
            return String(format: "%d:%02d 分/公里", minutes, seconds)
        case .cycling:
            return String(format: "%.0f 公里/小时", value)
        }
    }
}

struct Place: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let coordinate: Coordinate
}

struct NavigationStep: Codable, Equatable, Sendable {
    let shapeIndex: Int
    let instruction: String

    static func localized(type: Int, streetNames: [String]?, activity: Activity, isRouteStart: Bool = false) -> String {
        let road = streetNames?.first.map { "，进入\($0)" } ?? ""
        switch type {
        case 1...3: return isRouteStart ? "开始\(activity.title)导航，沿路线前进\(road)" : "继续沿路线前进\(road)"
        case 4...6: return "已到达目的地"
        case 9: return "向右前方行进\(road)"
        case 10: return "右转\(road)"
        case 11: return "向右后方转弯\(road)"
        case 12, 13: return "掉头\(road)"
        case 14: return "向左后方转弯\(road)"
        case 15: return "左转\(road)"
        case 16: return "向左前方行进\(road)"
        case 18, 20, 23: return "靠右行进\(road)"
        case 19, 21, 24: return "靠左行进\(road)"
        case 26: return "进入环岛\(road)"
        case 27: return "驶出环岛\(road)"
        default: return "继续沿路线前进\(road)"
        }
    }
}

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

struct FavoriteRoute: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let savedAt: Date
    let route: RouteCandidate
    let origin: Coordinate
    let destination: Place
    let activity: Activity
    let pace: Pace
    let targetDurationSeconds: TimeInterval

    init(
        id: UUID = UUID(),
        savedAt: Date = .now,
        route: RouteCandidate,
        origin: Coordinate,
        destination: Place,
        activity: Activity,
        pace: Pace,
        targetDurationSeconds: TimeInterval
    ) {
        self.id = id
        self.savedAt = savedAt
        self.route = route
        self.origin = origin
        self.destination = destination
        self.activity = activity
        self.pace = pace
        self.targetDurationSeconds = targetDurationSeconds
    }

    var title: String {
        "\(activity.title) · \(Int((route.durationSeconds / 60).rounded())) 分钟 · \(destination.name)"
    }
}

struct NavigationContext: Sendable {
    let route: RouteCandidate
    let origin: Coordinate
    let destination: Place
    let activity: Activity
    let pace: Pace
    let targetDurationSeconds: TimeInterval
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

enum AppError: LocalizedError {
    case invalidInput(String)
    case invalidResponse
    case service(Int)
    case noRoute
    case locationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message): message
        case .invalidResponse: "公共服务返回了无法识别的数据。"
        case .service(let code): "公共服务暂时不可用（HTTP \(code)）。"
        case .noRoute: "当前条件下没有可用路线。"
        case .locationUnavailable: "正在等待当前位置。"
        }
    }
}
