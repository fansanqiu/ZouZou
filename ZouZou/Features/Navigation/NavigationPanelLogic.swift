import Foundation

/// 导航底部面板的纯逻辑：三列读数、收起/展开。
/// 不依赖 SwiftUI，命令行工具链下也能直接跑测试。
enum NavigationPanelMetrics {
    /// 剩余分钟：四舍五入到整分钟，最少 0。
    static func remainingMinutes(seconds: TimeInterval) -> Int {
        max(0, Int((seconds / 60).rounded()))
    }

    /// 到达时刻 = 现在 + 取整后的剩余分钟，保证中间一列与到达时刻一致。
    static func arrivalDate(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> Date {
        calendar.date(byAdding: .minute, value: remainingMinutes(seconds: remainingSeconds), to: now) ?? now
    }

    /// 24 小时制「17:14」。
    static func arrivalText(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> String {
        let date = arrivalDate(now: now, remainingSeconds: remainingSeconds, calendar: calendar)
        return String(format: "%02d:%02d",
                      calendar.component(.hour, from: date),
                      calendar.component(.minute, from: date))
    }

    /// 一位小数的公里数，如「3.7」；数值格式沿用 `Formatting`。
    static func kilometersText(meters: Double) -> String {
        Formatting.kilometers(meters: meters)
    }

    static func arrivalLabel(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> String {
        "预计 \(arrivalText(now: now, remainingSeconds: remainingSeconds, calendar: calendar)) 到达"
    }

    static func minutesLabel(seconds: TimeInterval) -> String {
        Formatting.minutes(remainingMinutes(seconds: seconds))
    }

    static func kilometersLabel(meters: Double) -> String {
        "\(kilometersText(meters: meters)) 公里"
    }

    /// 读数里的剩余距离只算路线内那一段：
    /// 偏航后人离路线越来越远，`distanceRemaining` 会涨过全程，
    /// 公里继续涨、分钟却封在全程时长，读数就成了「32 分钟走 12.9 公里」。
    /// 离线多出来的那段交给「请返回原路线」那张卡说，不进读数。
    /// 没有路线时按实际剩余报，不凭空归零。
    static func remainingDistance(routeDistance: Double, distanceRemaining: Double) -> Double {
        let remaining = max(0, distanceRemaining)
        guard routeDistance > 0 else { return remaining }
        return min(routeDistance, remaining)
    }

    /// 剩余时长：按路线内的剩余距离占全程的比例换算；数据缺失时为 0。
    static func remainingSeconds(
        routeDuration: TimeInterval,
        distanceRemaining: Double,
        routeDistance: Double
    ) -> TimeInterval {
        guard routeDuration > 0, routeDistance > 0 else { return 0 }
        let share = remainingDistance(routeDistance: routeDistance, distanceRemaining: distanceRemaining)
            / routeDistance
        return routeDuration * min(1, share)
    }
}
