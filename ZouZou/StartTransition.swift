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
    struct WaveFrame: Equatable, Sendable {
        /// 全局蓄力，从 0 到 1；揭幕时保持峰值，让着色器只在波前附近释放。
        let gather: Double
        /// 波前从原点到尾迹完全离场的缓动进度，从 0 到 1。
        let travel: Double
    }

    enum Phase: Equatable, Sendable {
        /// 蓄力 / 融成色块 / 淡入。
        case opening
        /// 等待算路、导航面板就位或最后一段蓄力。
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
    static let waveTravelSeconds: TimeInterval = 0.48
    static let waveStrikeSeconds: TimeInterval = 0.17
    /// 最快的路线也可以在初始开场结束前让底下的实时导航挂载。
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
        return navigationPresentedAt.timeIntervalSince(startedAt) + Self.waveStrikeSeconds
    }

    /// 从 `startedAt` 算起几秒后撤掉过场。晚于截止的路线不播放波浪。
    var enterAt: TimeInterval? {
        guard !isCancelled, let routeReadyAt else { return nil }
        if let waveStartElapsed { return waveStartElapsed + Self.waveTravelSeconds }
        if let navigationPresentationDeadline { return navigationPresentationDeadline }
        let shortest = usesFade ? Self.fadeSeconds : style == .liquid ? Self.liquidShortestSeconds : 0
        return max(shortest, routeReadyAt.timeIntervalSince(startedAt))
    }

    /// 持续蓄力，面板就位后从当前值冲到峰值，再把局部释放交给着色器。
    func waveFrame(at now: Date, navigationMounted: Bool) -> WaveFrame {
        guard usesWave, !isCancelled else { return WaveFrame(gather: 0, travel: 0) }
        // 面板需要已经就位，且导航仍在快照底下，才能蓄到峰值并打开快照。
        guard navigationMounted, let waveStartElapsed, let strikeAt = navigationPresentedAt, now >= strikeAt else {
            return WaveFrame(gather: waitingGather(at: now), travel: 0)
        }
        let launchAt = startedAt.addingTimeInterval(waveStartElapsed)
        if now < launchAt {
            let progress = now.timeIntervalSince(strikeAt) / launchAt.timeIntervalSince(strikeAt)
            let initial = waitingGather(at: strikeAt)
            return WaveFrame(gather: initial + (1 - initial) * Self.smoothstep(progress), travel: 0)
        }
        // 和相位使用同一个结束点；只有快照完全透明的终帧才清空全局蓄力。
        let waveEndsAt = startedAt.addingTimeInterval(waveStartElapsed + Self.waveTravelSeconds)
        if now >= waveEndsAt { return WaveFrame(gather: 0, travel: 1) }
        let progress = now.timeIntervalSince(launchAt) / waveEndsAt.timeIntervalSince(launchAt)
        return WaveFrame(gather: 1, travel: Self.smoothstep(progress))
    }

    private func waitingGather(at now: Date) -> Double {
        let time = max(0, now.timeIntervalSince(startedAt))
        let routeGather = 0.54 * (1 - exp(-time / 0.55)) * (1 - exp(-time / 0.045))
        guard let navigationStart else { return routeGather }
        // 允许挂载后平滑加力，仍留超过 0.22 给面板就位后的最后一击。
        let mountedTime = max(0, now.timeIntervalSince(startedAt.addingTimeInterval(navigationStart)))
        let presentationGather = 0.24 * (1 - exp(-mountedTime / 0.47)) * (1 - exp(-mountedTime / 0.065))
        return routeGather + presentationGather
    }

    private static func smoothstep(_ progress: Double) -> Double {
        progress * progress * (3 - 2 * progress)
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
