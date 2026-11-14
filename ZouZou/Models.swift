import CoreLocation
import Foundation

struct Coordinate: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// 从本点朝某方位走一段距离后的坐标（米，正北为 0°，顺时针）。
    func point(bearingDegrees: Double, distanceMeters: Double) -> Coordinate {
        let radius = 6_371_000.0
        let angular = distanceMeters / radius
        let bearing = bearingDegrees * .pi / 180
        let latitude = self.latitude * .pi / 180
        let longitude = self.longitude * .pi / 180
        let resultLatitude = asin(sin(latitude) * cos(angular) + cos(latitude) * sin(angular) * cos(bearing))
        let resultLongitude = longitude + atan2(
            sin(bearing) * sin(angular) * cos(latitude),
            cos(angular) - sin(latitude) * sin(resultLatitude)
        )
        return Coordinate(latitude: resultLatitude * 180 / .pi, longitude: resultLongitude * 180 / .pi)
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

/// 期望总耗时（分钟）：运动设置转盘的档位，10–90 分钟每 5 分钟一档。
enum TargetDuration {
    /// 首次使用时的期望总耗时。
    static let initial = 30
    static let minimum = 10
    static let maximum = 90
    static let step = 5

    /// 转盘档位：10、15……90。
    static let options: [Int] = Array(stride(from: minimum, through: maximum, by: step))

    /// 记忆值规整到档位：高于上限取上限，其余取最近的档位（等距时取较大值）。
    static func sanitized(_ minutes: Int) -> Int {
        min(maximum, max(minimum, Int((Double(minutes) / Double(step)).rounded()) * step))
    }

    /// 直达到达下限：直达预计耗时向上取整到 5 分钟一格，不设上限（可以超过 90 分钟）。
    static func floor(directSeconds: TimeInterval) -> Int {
        max(minimum, Int((directSeconds / 60 / Double(step)).rounded(.up)) * step)
    }
}

struct Pace: Codable, Equatable, Sendable {
    let activity: Activity
    /// 跑步为分钟/公里，骑行为公里/小时。
    let value: Double

    /// 首次使用时的配速：跑步 6:00 分/公里，骑行 24 公里/小时。
    static func initial(for activity: Activity) -> Pace {
        activity == .running ? Pace(activity: .running, value: 6) : Pace(activity: .cycling, value: 24)
    }

    /// 三档预设：跑步 7.0/6.0/5.0 分/公里（轻松/日常/快跑），骑行 20/24/30 公里/小时（轻松骑/日常骑/快骑）。
    static func presets(for activity: Activity) -> [Pace] {
        switch activity {
        case .running: [7, 6, 5].map { Pace(activity: .running, value: $0) }
        case .cycling: [20, 24, 30].map { Pace(activity: .cycling, value: $0) }
        }
    }

    /// 不在预设里的记忆值取最近的预设。
    static func nearest(to value: Double, for activity: Activity) -> Pace {
        return Self.presets(for: activity).min { abs($0.value - value) < abs($1.value - value) } ?? initial(for: activity)
    }

    func duration(for distanceMeters: Double) -> TimeInterval {
        switch activity {
        case .running:
            return distanceMeters / 1_000 * value * 60
        case .cycling:
            return distanceMeters / 1_000 / value * 3_600
        }
    }

    /// 这段时间能跑/骑的距离（米）。
    func distance(for duration: TimeInterval) -> Double {
        switch activity {
        case .running:
            return duration / 60 / value * 1_000
        case .cycling:
            return duration / 3_600 * value * 1_000
        }
    }

    /// 配速短标签：都按分:秒/公里显示。骑行 20/24/30 公里/时即「3:00」「2:30」「2:00」。
    var shortLabel: String { Formatting.paceMinutesPerKilometer(self) }

    /// 预设的名字：轻松/日常/快跑，骑行加「骑」。
    var presetName: String? {
        let presets = Self.presets(for: activity)
        guard let index = presets.firstIndex(of: self) else { return nil }
        let names = activity == .running ? ["轻松", "日常", "快跑"] : ["轻松骑", "日常骑", "快骑"]
        return names[index]
    }

    var label: String {
        if let name = presetName { return "\(shortLabel) \(name)" }
        return shortLabel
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
    /// 大头针所在位置现成的名字。
    static let pinName = "大头针这里"

    /// 最近使用里显示的文字：只显示地址，没有地址时用名称；绕圈记录写「我的位置附近 · 绕圈」。
    var recentText: String {
        if isLoopRecord { return "\(name) · \(subtitle)" }
        return subtitle.trimmingCharacters(in: .whitespaces).isEmpty ? name : subtitle
    }

    /// 最近使用胶囊上的文字：超过 14 个字省略。
    var recentChipText: String {
        let text = recentText
        return text.count > 14 ? String(text.prefix(14)) + "…" : text
    }

    /// 绕圈记录的名字。
    static let loopName = "我的位置附近"
    /// 最近使用里的绕圈记录：编号带 recent-loop- 前缀，选中时回到当前位置绕圈。
    static func loopRecord(at coordinate: Coordinate) -> Place {
        Place(id: "recent-loop-\(coordinate.latitude),\(coordinate.longitude)",
              name: loopName, subtitle: "绕圈", coordinate: coordinate)
    }

    /// 是否是一条绕圈记录。
    var isLoopRecord: Bool { id.hasPrefix("recent-loop-") }
    /// 只有「大头针这里」和最近使用里的绕圈记录才可能绕圈；其他地点再近也按「去某地」。
    var canBeLoop: Bool { isPin || isLoopRecord }

    /// 大头针所在位置：坐标保持原值，名称来自反向地理编码。
    static func pin(at coordinate: Coordinate, name: String = unnamedPinName, subtitle: String = "") -> Place {
        Place(id: pinID, name: name, subtitle: subtitle, coordinate: coordinate)
    }

    /// 同意地图服务之前，附近列表里唯一的一项的副标题。
    static let preConsentPinSubtitle = "从这里出发跑一圈"

    /// 同意地图服务之前的唯一一项：「大头针这里」，绕圈。同意并拿到位置后换成当前位置的绕圈。
    static func preConsentPin(at coordinate: Coordinate) -> Place {
        pin(at: coordinate, name: pinName, subtitle: preConsentPinSubtitle)
    }

    var isPreConsentPin: Bool { isPin && subtitle == Self.preConsentPinSubtitle }

    /// 是否为大头针所在位置。
    var isPin: Bool { id == Self.pinID }

    /// 与另一个地点是否是同一个地方：编号相同（大头针位置的编号都一样，不算），或相距不到 30 米。
    func isSamePlace(as other: Place) -> Bool {
        (id == other.id && !isPin) || coordinate.distance(to: other.coordinate) < 30
    }
}

/// 一次规划的输入：起点、终点、运动方式、配速、期望总耗时，以及换一批时要避开的路线签名。
struct RoutePlanRequest: Sendable {
    let origin: Coordinate
    let destination: Coordinate
    let activity: Activity
    let pace: Pace
    let targetDuration: TimeInterval
    var excludingSignatures: Set<String> = []
    /// 终点是具体地点（不是大头针）：再近也按点到点规划。
    var forcesPointToPoint = false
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

enum AppError: LocalizedError, Equatable {
    case invalidInput(String)
    case invalidResponse
    case service(Int)
    case noRoute
    /// 地图服务正常，但附近找不到回头路可接受的绕圈路线。
    case loopUnavailable
    case locationUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message): message
        case .invalidResponse: "公共服务返回了无法识别的数据。"
        case .service(let code): "公共服务暂时不可用（HTTP \(code)）。"
        case .noRoute: "当前条件下没有可用路线。"
        case .loopUnavailable: "这附近不好绕圈。"
        case .locationUnavailable: "正在等待当前位置。"
        }
    }
}

/// 镜头缩放：让可见区域短边约等于给定米数（选点页移到用户位置时约 1 公里见方）。
enum MapZoom {
    static let centerSpanMeters: Double = 1_000

    /// 每升一级缩放，每点代表的米数减半：目标级别 = 当前级别 + log2(当前米每点 ÷ 目标米每点)。
    static func level(
        forSpanMeters span: Double,
        currentZoom: Double,
        currentMetersPerPoint: Double,
        viewportPoints: Double
    ) -> Double {
        guard span > 0, currentMetersPerPoint > 0, viewportPoints > 0 else { return currentZoom }
        let target = span / viewportPoints
        return min(19, max(3, currentZoom + log2(currentMetersPerPoint / target)))
    }
}
