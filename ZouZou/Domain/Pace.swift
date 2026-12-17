import Foundation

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
