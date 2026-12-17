import Foundation

/// 上次出发的完整设置：快速开始条用它直接出发（v25 §1）。
struct LastDeparture: Codable, Equatable {
    var mode: PlannerMode
    var activity: Activity
    var minutes: Int
    var paceValue: Double
    /// 去某地时的终点；绕圈为 nil。
    var place: Place?

    /// 快速开始条第二行：「跑步 30 分钟 · 日常 · 人民公园」。
    var line: String {
        var parts = ["\(activity.title) \(minutes) 分钟"]
        if let name = Pace(activity: activity, value: paceValue).presetName { parts.append(name) }
        switch mode {
        case .loop: parts = ["\(activity.title) \(minutes) 分钟 · 绕圈"]
        case .destination: break
        }
        if let place { parts.append(place.name) }
        return parts.joined(separator: " · ")
    }
}
