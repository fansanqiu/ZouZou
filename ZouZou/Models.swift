import CoreLocation
import Foundation

struct Coordinate: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// 两点间的大地距离（米）。
    func distance(to other: Coordinate) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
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

/// 期望总耗时（分钟）的滚轮档位。
enum TargetDuration {
    /// 首次使用时的期望总耗时。
    static let initial = 30

    /// 共 23 档：10–60 分钟每 5 分钟一档，60–240 分钟每 15 分钟一档。
    static let options: [Int] = Array(stride(from: 10, to: 60, by: 5)) + Array(stride(from: 60, through: 240, by: 15))

    /// 时长下限：直达预计耗时向上取整到最近的档位；超过最大档时取最大档。
    static func floor(directSeconds: TimeInterval) -> Int {
        let minutes = directSeconds / 60
        return options.first { Double($0) >= minutes } ?? options[options.count - 1]
    }
}

struct Pace: Codable, Equatable, Sendable {
    let activity: Activity
    let value: Double

    /// 首次使用时的配速：跑步 6:00 分/公里，骑行 18 公里/小时。
    static func initial(for activity: Activity) -> Pace {
        Pace(activity: activity, value: activity == .running ? 6 : 18)
    }

    /// 可选配速：跑步 4:00–10:00 分/公里，步长 15 秒；骑行 10–35 公里/小时，步长 1。
    static func options(for activity: Activity) -> [Pace] {
        switch activity {
        case .running:
            return stride(from: 4.0, through: 10.0, by: 0.25).map { Pace(activity: activity, value: $0) }
        case .cycling:
            return stride(from: 10.0, through: 35.0, by: 1.0).map { Pace(activity: activity, value: $0) }
        }
    }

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
    /// 地点类别，供列表选图标；适配器给不出时为 nil。
    var category: PlaceCategory? = nil
}

/// 地点类别：附近地点按查找所用的类别词得到，搜索结果按地图服务给出的兴趣点类别得到。
enum PlaceCategory: String, Codable, Hashable, Sendable {
    case subway
    case residential
    case office
    case restaurant
}

extension Place {
    /// 大头针所在位置的标识：附近地点的第一项总是它。
    static let pinID = "pin"
    /// 反向地理编码取不到名称时，大头针所在位置的名称。
    static let unnamedPinName = "地图上的位置"

    /// 大头针所在位置：坐标保持原值，名称来自反向地理编码。
    static func pin(at coordinate: Coordinate, name: String = unnamedPinName, subtitle: String = "") -> Place {
        Place(id: pinID, name: name, subtitle: subtitle, coordinate: coordinate)
    }

    /// 是否为大头针所在位置。
    var isPin: Bool { id == Self.pinID }
}

/// 一次规划的输入：起点、终点、运动方式、配速、期望总耗时，以及换一批时要避开的路线签名。
struct RoutePlanRequest: Sendable {
    let origin: Coordinate
    let destination: Coordinate
    let activity: Activity
    let pace: Pace
    let targetDuration: TimeInterval
    var excludingSignatures: Set<String> = []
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
