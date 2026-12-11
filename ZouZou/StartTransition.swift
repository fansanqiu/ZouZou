import Foundation

/// 点「开始」到进入导航之间的两套过场。
enum StartTransitionStyle: String, CaseIterable, Sendable {
    /// A：先蓄力，再从「开始」扩散一圈波浪，露出完整导航。
    case ripple
    /// B：整屏糊成色块，中间浮出「正在为你规划」，算完从模糊里凝出导航页。
    case liquid

    static let standard: StartTransitionStyle = .ripple
}

/// 开始过场的纯时序；由视图负责盖住旧界面、在下面挂载导航，再用波浪揭开。
struct StartTransition: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// 蓄力 / 融成色块 / 淡入。
        case opening
        /// 保持开场结束的画面；等待算路或让底下的导航先挂载。
        case waiting
        /// 导航已在底下挂载，径向波浪揭开画面。
        case sweeping
        /// 撤掉过场；尚未开始导航时，现在直接进入。
        case entering
        /// 到时仍未算完：回到算路卡片，算完直接进入，不播放波浪。
        case fallback
        /// 取消或失败：不进入导航，也不播放波浪。
        case cancelled
    }

    /// 算路截止时间，不截断已经排定的成功波浪。
    static let capSeconds: TimeInterval = 2.5
    static let waveAnticipationSeconds: TimeInterval = 0.26
    static let waveTravelSeconds: TimeInterval = 0.60
    /// 成功波浪开始前，留一点时间让底下的实时导航挂载；可以和最后一段蓄力重叠。
    static let wavePreparationSeconds: TimeInterval = 0.15
    /// 若系统面板一直未就位，淡出而不揭露未就绪的导航。
    static let navigationPresentationLimit: TimeInterval = 1.4
    static let meltSeconds: TimeInterval = 0.6
    static let liquidShortestSeconds: TimeInterval = 1.2
    static let fadeSeconds: TimeInterval = 0.2

    let style: StartTransitionStyle
    let reduceMotion: Bool
    let captureIsStable: Bool
    let startedAt: Date
    private(set) var routeReadyAt: Date?
    private(set) var navigationPresentedAt: Date?
    private(set) var isCancelled = false

    init(style: StartTransitionStyle, reduceMotion: Bool, startedAt: Date, captureIsStable: Bool = true) {
        self.style = style
        self.reduceMotion = reduceMotion
        self.captureIsStable = captureIsStable
        self.startedAt = startedAt
    }

    mutating func routeReady(at time: Date) {
        guard !isCancelled else { return }
        routeReadyAt = routeReadyAt.map { min($0, time) } ?? time
    }

    mutating func navigationPresented(at time: Date) {
        guard navigationPresentedAt == nil, shouldMountNavigation(at: time),
              let deadline = navigationPresentationDeadline,
              time < startedAt.addingTimeInterval(deadline) else { return }
        navigationPresentedAt = time
    }

    /// 取消和算路失败都丢弃过场。
    mutating func cancel() { isCancelled = true }

    var usesFade: Bool { reduceMotion || !captureIsStable }
    var usesWave: Bool { style == .ripple && !usesFade }

    var openingSeconds: TimeInterval {
        if usesFade { return Self.fadeSeconds }
        return switch style {
        case .ripple: Self.waveAnticipationSeconds
        case .liquid: Self.meltSeconds
        }
    }

    private var timeoutAt: Date { startedAt.addingTimeInterval(Self.capSeconds) }
    private var openingEndsAt: Date { startedAt.addingTimeInterval(openingSeconds) }

    /// 从 `startedAt` 算起几秒后在过场下挂载导航；此时还不播放波浪。
    /// 超时、取消或不走波浪的过场没有预挂载阶段。
    var navigationStart: TimeInterval? {
        guard usesWave, !isCancelled, let routeReadyAt, routeReadyAt < timeoutAt else { return nil }
        return max(Self.waveAnticipationSeconds - Self.wavePreparationSeconds,
                   routeReadyAt.timeIntervalSince(startedAt))
    }

    func shouldMountNavigation(at now: Date) -> Bool {
        guard let navigationStart else { return false }
        return now >= startedAt.addingTimeInterval(navigationStart)
    }

    var navigationPresentationDeadline: TimeInterval? {
        navigationStart.map { $0 + Self.navigationPresentationLimit }
    }

    /// 导航画面实际就位，且收拢走完之后，才开始揭幕。
    var waveStartElapsed: TimeInterval? {
        guard navigationStart != nil, let navigationPresentedAt else { return nil }
        return max(Self.waveAnticipationSeconds, navigationPresentedAt.timeIntervalSince(startedAt))
    }

    /// 从 `startedAt` 算起几秒后撤掉过场。晚于截止的路线不播放波浪。
    var enterAt: TimeInterval? {
        guard !isCancelled, let routeReadyAt else { return nil }
        if let waveStartElapsed { return waveStartElapsed + Self.waveTravelSeconds }
        if let navigationPresentationDeadline { return navigationPresentationDeadline }
        let shortest = usesFade ? Self.fadeSeconds : style == .liquid ? Self.liquidShortestSeconds : 0
        return max(shortest, routeReadyAt.timeIntervalSince(startedAt))
    }

    /// 给波浪着色器的本地时钟：先蓄力一次，再保持在蓄力终点，最后只播放一次行程。
    func waveElapsed(at now: Date) -> TimeInterval {
        guard usesWave, !isCancelled else { return 0 }
        if now < openingEndsAt { return max(0, now.timeIntervalSince(startedAt)) }
        let anticipation = Self.waveAnticipationSeconds
        guard let waveStartElapsed else { return anticipation }
        let waveStartsAt = startedAt.addingTimeInterval(waveStartElapsed)
        if now >= startedAt.addingTimeInterval(waveStartElapsed + Self.waveTravelSeconds) {
            return anticipation + Self.waveTravelSeconds
        }
        return anticipation + max(0, now.timeIntervalSince(waveStartsAt))
    }

    func phase(at now: Date) -> Phase {
        if isCancelled { return .cancelled }
        if let enterAt, now >= startedAt.addingTimeInterval(enterAt) { return .entering }
        if let waveStartElapsed {
            if now >= startedAt.addingTimeInterval(waveStartElapsed) { return .sweeping }
        } else if navigationStart == nil, now >= timeoutAt {
            return .fallback
        }
        return now < openingEndsAt ? .opening : .waiting
    }

    func entersNavigation(at now: Date) -> Bool { phase(at: now) == .entering }

    /// 开场结束后可撤掉旧界面；能预挂载导航的波浪过场也可提前在快照下换场。
    func coversScreen(at now: Date) -> Bool {
        guard !isCancelled else { return false }
        return now >= openingEndsAt || shouldMountNavigation(at: now)
    }
}
