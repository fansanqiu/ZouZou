import Foundation

/// 导航底部面板的纯逻辑：三列读数、收起/展开、长按结束。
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

    /// 一位小数的公里数，如「3.7」。
    static func kilometersText(meters: Double) -> String {
        String(format: "%.1f", max(0, meters) / 1_000)
    }

    static func arrivalLabel(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> String {
        "预计 \(arrivalText(now: now, remainingSeconds: remainingSeconds, calendar: calendar)) 到达"
    }

    static func minutesLabel(seconds: TimeInterval) -> String {
        "\(remainingMinutes(seconds: seconds)) 分钟"
    }

    static func kilometersLabel(meters: Double) -> String {
        "\(kilometersText(meters: meters)) 公里"
    }

    /// 剩余时长：按剩余距离占全程的比例换算；数据缺失时为 0。
    static func remainingSeconds(
        routeDuration: TimeInterval,
        distanceRemaining: Double,
        routeDistance: Double
    ) -> TimeInterval {
        guard routeDuration > 0, routeDistance > 0 else { return 0 }
        return routeDuration * min(1, max(0, distanceRemaining / routeDistance))
    }
}

/// 导航面板的收起 / 展开：点抓手切换，拖动够远或甩得够快才切换。
enum NavigationPanelState: Equatable, Sendable {
    case collapsed
    case expanded

    /// 拖过 40pt 才算方向明确；更短的拖动按原状态。
    static let dragThreshold: Double = 40

    var isExpanded: Bool { self == .expanded }

    mutating func toggle() {
        self = isExpanded ? .collapsed : .expanded
    }

    /// 松手时的目标状态。有预测终点时以它为准（覆盖快速轻拂）。
    static func afterDrag(
        from state: NavigationPanelState,
        translation: Double,
        predictedEnd: Double? = nil
    ) -> NavigationPanelState {
        let distance = predictedEnd ?? translation
        if distance <= -dragThreshold { return .expanded }
        if distance >= dragThreshold { return .collapsed }
        return state
    }
}

/// 长按结束的状态机：按下 → 2.5 秒完成；不到 0.3 秒松手算单击。
struct HoldToEndMachine: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case pressing(startedAt: Date)
        case completed
    }

    enum Event: Equatable, Sendable {
        case began
        /// 按满 2.5 秒：给一次成功触感并结束。
        case completed
        /// 松手但没到 2.5 秒：填充回退，不结束。
        case cancelled
        /// 单击（不到 0.3 秒）：浮提示，不结束、不触感。
        case tap
        case ignored
    }

    static let holdSeconds: TimeInterval = 2.5
    static let tapSeconds: TimeInterval = 0.3
    static let releaseSeconds: TimeInterval = 0.15

    private(set) var phase: Phase = .idle

    var isPressing: Bool {
        if case .pressing = phase { return true }
        return false
    }

    var isCompleted: Bool { phase == .completed }

    mutating func press(at date: Date) -> Event {
        guard phase == .idle else { return .ignored }
        phase = .pressing(startedAt: date)
        return .began
    }

    mutating func update(at date: Date) -> Event {
        guard case let .pressing(startedAt) = phase else { return .ignored }
        guard date.timeIntervalSince(startedAt) >= Self.holdSeconds else { return .ignored }
        phase = .completed
        return .completed
    }

    mutating func release(at date: Date) -> Event {
        guard case let .pressing(startedAt) = phase else { return .ignored }
        guard date.timeIntervalSince(startedAt) < Self.holdSeconds else {
            phase = .completed
            return .completed
        }
        phase = .idle
        return date.timeIntervalSince(startedAt) < Self.tapSeconds ? .tap : .cancelled
    }

    mutating func reset() {
        phase = .idle
    }
}
