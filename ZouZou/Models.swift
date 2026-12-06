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
    case walking
    case running
    case cycling

    var id: Self { self }
    var title: String {
        switch self {
        case .walking: "散步"
        case .running: "跑步"
        case .cycling: "骑行"
        }
    }
    var symbol: String {
        switch self {
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .cycling: "bicycle"
        }
    }
    var costing: String {
        switch self {
        case .walking, .running: "pedestrian"
        case .cycling: "bicycle"
        }
    }

    /// 界面动词：跑一圈 / 骑一圈 / 走一走。
    var verb: String {
        switch self {
        case .walking: "走"
        case .running: "跑"
        case .cycling: "骑"
        }
    }
}

/// 设置允许精确到分钟；直达算路下限仍按原来的 5 分钟向上取整。
enum TargetDuration {
    static let initial = 30
    static let minimum = 10
    static let maximum = 240

    static func sanitized(_ minutes: Int) -> Int {
        min(maximum, max(minimum, minutes))
    }

    static func floor(directSeconds: TimeInterval) -> Int {
        let routingStep = 5
        return max(minimum, Int((directSeconds / 60 / Double(routingStep)).rounded(.up)) * routingStep)
    }
}

enum DurationDialScale {
    static let stops = Array(stride(from: 10, through: 60, by: 5))
        + Array(stride(from: 70, through: 120, by: 10))
        + Array(stride(from: 135, through: 180, by: 15)) + [210, 240]
    private struct Point { let minutes: Double; let angle: Double
        init(_ minutes: Double, _ angle: Double) { self.minutes = minutes; self.angle = angle }
    }
    private static let points: [Point] = [
        .init(10, 210), .init(60, 360), .init(90, 420), .init(120, 455), .init(180, 490), .init(240, 510)
    ]

    static func angle(for minutes: Double) -> Double { interpolate(minutes, \.minutes, \.angle) }
    static func minutes(at angle: Double) -> Double { interpolate(angle, \.angle, \.minutes) }

    private static func interpolate(
        _ value: Double,
        _ input: KeyPath<Point, Double>,
        _ output: KeyPath<Point, Double>
    ) -> Double {
        if value <= points[0][keyPath: input] { return points[0][keyPath: output] }
        for (lower, upper) in zip(points, points.dropFirst()) where value <= upper[keyPath: input] {
            let t = (value - lower[keyPath: input]) / (upper[keyPath: input] - lower[keyPath: input])
            return lower[keyPath: output] + t * (upper[keyPath: output] - lower[keyPath: output])
        }
        return points[points.count - 1][keyPath: output]
    }

    static func nearest(to minutes: Double) -> Int {
        var best = stops[0]
        for candidate in stops.dropFirst() {
            // 插值会带来浮点舍入误差；在精确的中点仍取较大档。
            if abs(Double(candidate) - minutes) <= abs(Double(best) - minutes) + 1e-9 { best = candidate }
        }
        return best
    }

    static func digits(in text: String) -> String {
        String(text.unicodeScalars.compactMap { scalar in
            switch scalar.value {
            case 48...57: Character(scalar)
            case 0xFF10...0xFF19: UnicodeScalar(scalar.value - 0xFF10 + 48).map(Character.init)
            default: nil
            }
        })
    }

    static func commit(_ text: String, previous: Int) -> Int {
        let digits = digits(in: text)
        guard !digits.isEmpty else { return previous }
        let significant = digits.drop(while: { $0 == "0" })
        if significant.isEmpty { return TargetDuration.minimum }
        guard significant.prefix(4).count <= 3, let value = Int(significant) else { return TargetDuration.maximum }
        return TargetDuration.sanitized(value)
    }
}

struct Pace: Codable, Equatable, Sendable {
    let activity: Activity
    /// 跑步为分钟/公里，骑行为公里/小时。
    let value: Double

    /// 首次使用时的配速：散步 12 分/公里，跑步 6:00 分/公里，骑行 24 公里/小时。
    static func initial(for activity: Activity) -> Pace {
        switch activity {
        case .walking: Pace(activity: .walking, value: 12)
        case .running: Pace(activity: .running, value: 6)
        case .cycling: Pace(activity: .cycling, value: 24)
        }
    }

    /// 三档预设：散步 14/12/10 分/公里（慢走/散步/快走），跑步 7.0/6.0/5.0 分/公里（轻松/日常/快跑），骑行 20/24/30 公里/小时（轻松骑/日常骑/快骑）。
    static func presets(for activity: Activity) -> [Pace] {
        switch activity {
        case .walking: [14, 12, 10].map { Pace(activity: .walking, value: $0) }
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
        case .walking, .running:
            return distanceMeters / 1_000 * value * 60
        case .cycling:
            return distanceMeters / 1_000 / value * 3_600
        }
    }

    /// 这段时间能跑/骑的距离（米）。
    func distance(for duration: TimeInterval) -> Double {
        switch activity {
        case .walking, .running:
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
        let names: [String]
        switch activity {
        case .walking: names = ["慢走", "散步", "快走"]
        case .running: names = ["轻松", "日常", "快跑"]
        case .cycling: names = ["轻松骑", "日常骑", "快骑"]
        }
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
    /// 大头针所在位置的标识：选点页大头针行用它。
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

/// 选点页三选一：去某地、绕圈、定时往返。记住上次选择。
enum PlannerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case destination
    case loop
    case timedTrip

    var id: Self { self }
    var title: String {
        switch self {
        case .destination: "去某地"
        case .loop: "绕圈"
        case .timedTrip: "定时往返"
        }
    }
    var symbol: String {
        switch self {
        case .destination: "mappin.and.ellipse"
        case .loop: "arrow.triangle.capsulepath"
        case .timedTrip: "timer"
        }
    }
}

/// 上次出发的完整设置：快速开始条用它直接出发（v25 §1）。
struct LastDeparture: Codable, Equatable {
    var mode: PlannerMode
    var activity: Activity
    var minutes: Int
    var paceValue: Double
    /// 去某地时的终点；绕圈 / 定时往返为 nil。
    var place: Place?

    /// 快速开始条第二行：「跑步 30 分钟 · 日常 · 人民公园」。
    var line: String {
        var parts = ["\(activity.title) \(minutes) 分钟"]
        if let name = Pace(activity: activity, value: paceValue).presetName { parts.append(name) }
        switch mode {
        case .loop: parts = ["\(activity.title) \(minutes) 分钟 · 绕圈"]
        case .timedTrip: parts = ["定时往返 · \(activity.title) \(minutes) 分钟"]
        case .destination: break
        }
        if let place { parts.append(place.name) }
        return parts.joined(separator: " · ")
    }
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
    /// 定时往返（v25 §6）：不画路线、无转向卡，计时卡顶在转向卡位置。
    var isTimedTrip: Bool = false

    /// 目标配速换成秒/公里（骑行也换算），小结点评用。
    var targetPaceSecondsPerKilometer: Double {
        switch activity {
        case .walking, .running: pace.value * 60
        case .cycling: 3_600 / pace.value
        }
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
