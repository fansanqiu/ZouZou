import Foundation
import MapKit

/// 点「开始」到进入导航之间的两套过场。
enum StartTransitionStyle: String, CaseIterable, Sendable {
    /// A：DistortionWave 从「开始」按钮卷过整屏（追加六），暗场里路线从起点长到终点。
    case ripple
    /// B：整屏糊成色块，中间浮出「正在为你规划」，算完从模糊里凝出导航页。
    case liquid

    /// 去掉调试切换后用这一套；改成 `.liquid` 即以 B 为默认。
    static let standard: StartTransitionStyle = .ripple
}

/// 过场的时序：给出「过场开始时刻、算路完成时刻、现在」，回答现在处在哪一段、该不该进导航。
/// 动画曲线由视图按经过的秒数自己算；这里只管每段什么时候开始和结束。
struct StartTransition: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// A 波纹扩散 / B 融成色块 / 减弱动态效果时的淡入。
        case opening
        /// 开场已完，算路还没回来（或 B 还没到最短时长）：保持暗场或模糊。
        case waiting
        /// A：路线从起点长到终点。
        case growing
        /// 该进导航了：视图进入导航并撤掉过场。
        case entering
        /// 过了 2.5 秒还没算完：撤掉过场、回到算路卡片，算完立即进导航。
        case fallback
        /// 用户点了取消：不进导航。
        case cancelled
    }

    /// 两套过场最长都只占 2.5 秒，到点就不再等动画。
    static let capSeconds: TimeInterval = 2.5
    /// A（追加六）：波浪开场——蓄力 0.12 秒 + 行程 0.55 秒，约 0.67 秒盖屏（与 Colo 规格一致）。
    static let waveAnticipationSeconds: TimeInterval = 0.12
    static let waveTravelSeconds: TimeInterval = 0.55
    /// 波浪盖满整屏的时刻，也是「盖住屏幕、撤面板」的开关点（#72）。
    static let waveCoverSeconds: TimeInterval = waveAnticipationSeconds + waveTravelSeconds
    /// A：路线生长 0.8 秒。
    static let growSeconds: TimeInterval = 0.8
    /// B：整屏融成色块 0.6 秒。
    static let meltSeconds: TimeInterval = 0.6
    /// B：最短 1.2 秒，「正在为你规划」至少停留 0.6 秒，读得完。
    static let liquidShortestSeconds: TimeInterval = 1.2
    /// 减弱动态效果：两套都只做 0.2 秒淡入淡出。
    static let fadeSeconds: TimeInterval = 0.2

    let style: StartTransitionStyle
    let reduceMotion: Bool
    let startedAt: Date
    private(set) var routeReadyAt: Date?
    private(set) var isCancelled = false

    init(style: StartTransitionStyle, reduceMotion: Bool, startedAt: Date) {
        self.style = style
        self.reduceMotion = reduceMotion
        self.startedAt = startedAt
    }

    mutating func routeReady(at time: Date) {
        if routeReadyAt == nil { routeReadyAt = time }
    }

    mutating func cancel() { isCancelled = true }

    /// 开场那一段的时长。
    var openingSeconds: TimeInterval {
        if reduceMotion { return Self.fadeSeconds }
        return switch style {
        case .ripple: Self.waveCoverSeconds
        case .liquid: Self.meltSeconds
        }
    }

    /// 算路回来的时刻（相对过场开始的秒数）。
    private var readyElapsed: TimeInterval? { routeReadyAt?.timeIntervalSince(startedAt) }

    /// A 路线开始生长的时刻（相对过场开始的秒数）：波浪盖满整屏且算路回来之后。B 与减弱动态效果没有这一段。
    var growStart: TimeInterval? {
        guard style == .ripple, !reduceMotion, let readyElapsed else { return nil }
        return max(Self.waveCoverSeconds, readyElapsed)
    }

    /// 进导航的时刻（相对过场开始的秒数）：动画走完，但不晚于 2.5 秒；2.5 秒后才算完就在算完时进。
    var enterAt: TimeInterval? {
        guard let readyElapsed else { return nil }
        let finished: TimeInterval
        if let growStart {
            finished = growStart + Self.growSeconds
        } else {
            let shortest = reduceMotion ? Self.fadeSeconds : Self.liquidShortestSeconds
            finished = max(shortest, readyElapsed)
        }
        return min(finished, max(Self.capSeconds, readyElapsed))
    }

    func phase(at now: Date) -> Phase {
        if isCancelled { return .cancelled }
        let elapsed = now.timeIntervalSince(startedAt)
        if let enterAt, elapsed >= enterAt { return .entering }
        if elapsed >= Self.capSeconds { return .fallback }
        if elapsed < openingSeconds { return .opening }
        guard let growStart, elapsed >= growStart else { return .waiting }
        return .growing
    }

    func entersNavigation(at now: Date) -> Bool { phase(at: now) == .entering }

    /// 波浪盖满整屏之后整屏才被盖住：盖住之前不动面板、不清候选路线，取消后永远不算盖住。
    func coversScreen(at now: Date) -> Bool {
        guard !isCancelled else { return false }
        return now.timeIntervalSince(startedAt) >= openingSeconds
    }
}

/// 点「开始」那一刻的地图现场：波浪开场要卷走的旧屏（相机、候选路线、起终点与终点针）。
/// 在 `confirmSettings` 改变页面状态之前截取，保证画面和用户刚看到的一致。
struct StartTransitionScene {
    /// 「开始」按钮的屏幕坐标（全局）；拿不到时波浪从屏幕下方中央默认位置起。
    var source: CGRect?
    /// 当时的主地图相机；拿不到时用 `centerFallback` 配默认缩放。
    var camera: MKMapCamera?
    var routes: [RouteCandidate]
    var selectedRouteID: UUID?
    var origin: Coordinate?
    var destination: Coordinate?
    var destinationPin: Coordinate?
    /// 主地图最后停下的中心（相机缺失时的兜底）。
    var centerFallback: Coordinate?
}
