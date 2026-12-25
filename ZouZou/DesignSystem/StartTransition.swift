import CoreGraphics
import Foundation

/// 点「开始」后的 Action Button 液态聚拢与蓝色折射粒子波浪过场时序（1:1 对齐 `glass-sweep.ts`）。
struct StartTransition: Equatable, Sendable {
    enum ReleaseReason: Equatable, Sendable {
        case cancelled
        case failed
    }

    enum Phase: Equatable, Sendable {
        /// 算路进行中或尚未满 1.5s 最短聚拢蓄力：画面向按钮中心聚拢（`hold = 1.35`），按钮保持「规划中」。
        case waiting
        /// 路线已就绪且满 1.5s：深吸一段（`strike = 1.8`），同时在遮罩下挂载实时导航。
        case snapping
        /// 深吸到位后等待底层导航面板就位（已在深吸期间就位时耗时为 0）。
        case awaitingNavigation
        /// 彩色折射粒子波浪从按钮背后径向扩开，揭开实时导航；按钮触发中心高光膨胀并在波圈越过后渐隐。
        case runningWave
        /// 用户点左上角返回取消或算路失败：画面在 0.22s 内平滑回弹释放聚拢，按钮切回「开始」。
        case releasing(ReleaseReason)
        /// 过场全部完成（或用户在波浪扩散中轻触屏幕提前放行）：撤掉覆盖层，留在实时导航。
        case entering
        /// 取消回弹走完：撤掉覆盖层，留在运动设置。
        case cancelled
        /// 失败回弹走完：撤掉覆盖层，留在运动设置并提示失败原因。
        case failed
    }

    struct FrameState: Equatable, Sendable {
        enum Mode: Equatable, Sendable {
            case gather
            case wave
            case reducedFade
        }

        let mode: Mode
        let gather: Double
        let haze: Double
        let waveProgress: Double
        let fadeOpacity: Double
        let triggersButtonPulse: Bool
        /// 过场开始以来的真实经过时间（秒），用于让聚拢粒子在等待算路期间持续循环。
        var elapsed: TimeInterval = 0
    }

    /// `SWEEP.gather = 1500ms`：最短聚拢时长。
    static let gatherSeconds: TimeInterval = 1.5
    /// 单段连续内聚终点深度（对齐 `glass-sweep.ts` 的 `whole: hold == strike` 无二次突缩模式，避免 1.5s 末段速度突变产生不连贯的二次抽缩）。
    static let holdStrength: Double = 1.55
    static let strikeStrength: Double = 1.55
    /// `SWEEP.snap = 700ms`：当 `holdStrength == strikeStrength` 时 `snapDurationSeconds == 0`，聚拢一段到底后无缝衔接起波。
    static let snapFullSeconds: TimeInterval = 0.7
    /// `SWEEP.letGo = 240ms`：起波后旧画面聚拢松开的时长。
    static let letGoSeconds: TimeInterval = 0.24
    /// `GATHER.release = 220ms`：取消或失败时聚拢平滑回弹的时长。
    static let releaseSeconds: TimeInterval = 0.22
    /// 全宽胶囊按钮随全局聚拢场一同向中心内聚吸入的 `sinking` 混合系数（与径向指数场 `near` 叠加，保留凹透镜内吸弧度同时让两端明显向内收拢）。
    static let buttonSinkStrength: Double = 0.58
    /// 底层导航无动画挂载后的最长等待上限，确保导航底部面板完整就位后再截屏起波，避免揭幕后短暂缺面板。
    static let navigationMountCapSeconds: TimeInterval = 0.5
    /// 彩色中心折射粒子波浪总时长（保持现有 3.93s）。
    static let waveDurationSeconds: TimeInterval = LiquidGlassWaveModel.Style().duration
    /// 减弱动态效果：只做 0.2 秒淡入淡出。
    static let fadeSeconds: TimeInterval = 0.2

    let reduceMotion: Bool
    let captureAvailable: Bool
    let startedAt: Date

    private(set) var routeReadyAt: Date?
    private(set) var navigationPresentedAt: Date?
    private(set) var skippedWaveAt: Date?
    private(set) var releaseStartedAt: Date?
    private(set) var releaseFromGather: Double = 0
    private(set) var releaseFromHaze: Double = 0
    private(set) var releaseReason: ReleaseReason?

    var usesSweep: Bool { !reduceMotion && captureAvailable }

    init(reduceMotion: Bool, captureAvailable: Bool = true, startedAt: Date) {
        self.reduceMotion = reduceMotion
        self.captureAvailable = captureAvailable
        self.startedAt = startedAt
    }

    mutating func routeReady(at time: Date) {
        guard releaseReason == nil, routeReadyAt == nil else { return }
        routeReadyAt = max(startedAt, time)
    }

    mutating func navigationPresented(at time: Date) {
        guard releaseReason == nil, navigationPresentedAt == nil else { return }
        navigationPresentedAt = max(startedAt, time)
    }

    /// 波浪扩散中用户轻触屏幕：与参考页 `INPUT -> release_` 一致，立即收尾放行导航手势。
    mutating func skipWave(at time: Date) {
        guard usesSweep, releaseReason == nil, phase(at: time) == .runningWave else { return }
        skippedWaveAt = time
    }

    /// 等待期间用户点左上角返回取消，或算路失败：从当前聚拢深度平滑回弹到 0。
    mutating func beginRelease(_ reason: ReleaseReason, at time: Date) {
        guard releaseReason == nil else { return }
        // 一旦进入深吸或起波（导航已挂载），不再退回运动设置。
        if usesSweep, let snapStart = snapStartElapsed, time.timeIntervalSince(startedAt) >= snapStart {
            if reason == .cancelled { return }
        }
        releaseReason = reason
        releaseStartedAt = max(startedAt, time)
        if usesSweep {
            let current = waitingOrSnapGather(at: time.timeIntervalSince(startedAt))
            releaseFromGather = current.gather
            releaseFromHaze = current.haze
        } else {
            releaseFromGather = 0
            releaseFromHaze = 0
        }
    }

    // MARK: - Derived Timestamps (seconds since startedAt)

    private var readyElapsed: TimeInterval? {
        routeReadyAt?.timeIntervalSince(startedAt)
    }

    /// `Promise.all([work, wait(S.gather)])` 完成时刻。
    var snapStartElapsed: TimeInterval? {
        guard usesSweep, releaseReason == nil, let readyElapsed else { return nil }
        return max(Self.gatherSeconds, readyElapsed)
    }

    private var snapFromGather: Double {
        guard let snapStart = snapStartElapsed else { return 0 }
        let pull = Self.clamp01(snapStart / Self.gatherSeconds)
        return Self.holdStrength * Self.ease(pull)
    }

    var snapDurationSeconds: TimeInterval {
        let top = max(Self.strikeStrength, snapFromGather)
        guard top > 0 else { return 0 }
        return Self.snapFullSeconds * max(0, 1.0 - snapFromGather / top)
    }

    var snapEndElapsed: TimeInterval? {
        guard let snapStart = snapStartElapsed else { return nil }
        return snapStart + snapDurationSeconds
    }

    var waveStartElapsed: TimeInterval? {
        guard let snapEnd = snapEndElapsed else { return nil }
        if let navReady = navigationPresentedAt?.timeIntervalSince(startedAt) {
            return min(max(snapEnd, navReady), snapEnd + Self.navigationMountCapSeconds)
        }
        return nil
    }

    /// 实际起波时刻（含底层面板超时保底）。
    private func resolvedWaveStart(at elapsed: TimeInterval) -> TimeInterval? {
        guard let snapEnd = snapEndElapsed else { return nil }
        if let explicit = waveStartElapsed {
            return explicit
        }
        if elapsed >= snapEnd + Self.navigationMountCapSeconds {
            return snapEnd + Self.navigationMountCapSeconds
        }
        return nil
    }

    /// 何时在覆盖层底下挂载实时导航：全屏过场在进入 `snapping` 时立即挂载（覆盖层完全不透明），减弱动态在到点时挂载。
    func shouldMountNavigation(at now: Date) -> Bool {
        guard releaseReason == nil else { return false }
        let elapsed = now.timeIntervalSince(startedAt)
        if usesSweep {
            guard let snapStart = snapStartElapsed else { return false }
            return elapsed >= snapStart
        } else {
            guard let readyElapsed else { return false }
            return elapsed >= max(Self.fadeSeconds, readyElapsed)
        }
    }

    func phase(at now: Date) -> Phase {
        let elapsed = max(0, now.timeIntervalSince(startedAt))

        if let reason = releaseReason, let relStart = releaseStartedAt?.timeIntervalSince(startedAt) {
            if !usesSweep || releaseFromGather <= 0.001 || (elapsed - relStart) >= Self.releaseSeconds {
                return reason == .cancelled ? .cancelled : .failed
            }
            return .releasing(reason)
        }

        if !usesSweep {
            if let readyElapsed, elapsed >= max(Self.fadeSeconds, readyElapsed) {
                return .entering
            }
            return .waiting
        }

        if let skipped = skippedWaveAt?.timeIntervalSince(startedAt), elapsed >= skipped {
            return .entering
        }

        guard let snapStart = snapStartElapsed, let snapEnd = snapEndElapsed else {
            return .waiting
        }

        if elapsed < snapStart {
            return .waiting
        }
        if elapsed < snapEnd {
            return .snapping
        }
        guard let waveStart = resolvedWaveStart(at: elapsed) else {
            return .awaitingNavigation
        }
        if elapsed >= waveStart + Self.waveDurationSeconds {
            return .entering
        }
        return .runningWave
    }

    func frame(at now: Date) -> FrameState {
        let elapsed = max(0, now.timeIntervalSince(startedAt))

        if !usesSweep {
            let fadeIn = Self.clamp01(elapsed / Self.fadeSeconds)
            return FrameState(
                mode: .reducedFade,
                gather: 0,
                haze: 0,
                waveProgress: 0,
                fadeOpacity: fadeIn,
                triggersButtonPulse: false,
                elapsed: elapsed
            )
        }

        if let relStart = releaseStartedAt?.timeIntervalSince(startedAt), releaseReason != nil {
            let since = max(0, elapsed - relStart)
            let k = max(0, 1.0 - since / Self.releaseSeconds)
            let go = k * k
            return FrameState(
                mode: .gather,
                gather: releaseFromGather * go,
                haze: releaseFromHaze * go,
                waveProgress: 0,
                fadeOpacity: 1,
                triggersButtonPulse: false,
                elapsed: elapsed
            )
        }

        if let waveStart = resolvedWaveStart(at: elapsed), elapsed >= waveStart {
            let since = max(0, elapsed - waveStart)
            let progress = Self.clamp01(since / Self.waveDurationSeconds)
            let k = max(0, 1.0 - since / Self.letGoSeconds)
            let go = k * k
            return FrameState(
                mode: .wave,
                gather: Self.strikeStrength * go,
                haze: 1.0 * go,
                waveProgress: progress,
                fadeOpacity: 1,
                triggersButtonPulse: true,
                elapsed: elapsed
            )
        }

        let current = waitingOrSnapGather(at: elapsed)
        return FrameState(
            mode: .gather,
            gather: current.gather,
            haze: current.haze,
            waveProgress: 0,
            fadeOpacity: 1,
            triggersButtonPulse: false,
            elapsed: elapsed
        )
    }

    /// `keptFade` from `glass-sweep.ts`: kept button stays crisp in front until the wave ring passes its corners.
    static func keptButtonOpacity(frontRadiusPt: Double, buttonRect: CGRect, viewportHeight: Double) -> Double {
        let midX = Double(buttonRect.midX)
        let midY = Double(buttonRect.midY)
        let corners = [
            (Double(buttonRect.minX), Double(buttonRect.minY)),
            (Double(buttonRect.maxX), Double(buttonRect.minY)),
            (Double(buttonRect.minX), Double(buttonRect.maxY)),
            (Double(buttonRect.maxX), Double(buttonRect.maxY)),
        ]
        let farthest = corners.map { hypot($0.0 - midX, $0.1 - midY) }.max() ?? 0
        let raw = (frontRadiusPt - farthest - 24.0) / max(0.3 * viewportHeight, 1.0)
        return 1.0 - ease(clamp01(raw))
    }

    /// 与 `liquidGlassButtonGather` 完全同源的按钮采样偏移计算（供单测校验按钮在聚拢、深吸、起波释放与取消回弹中的内聚形变量）。
    static func buttonGatherSampleOffset(
        at offsetFromButtonCenter: CGPoint,
        gather: Double,
        viewportSize: CGSize,
        sink: Double = buttonSinkStrength
    ) -> CGVector {
        guard gather > 0.0005 else { return .zero }
        let span = max(120.0, Double(min(viewportSize.width, viewportSize.height)))
        let reach = span * 1.15
        let dx = Double(offsetFromButtonCenter.x)
        let dy = Double(offsetFromButtonCenter.y)
        let dist = hypot(dx, dy)
        let within: Double = {
            let a = 0.6 * reach
            let b = reach
            if dist <= a { return 1.0 }
            if dist >= b { return 0.0 }
            return 1.0 - ease((dist - a) / max(b - a, 1e-6))
        }()
        let near = exp(-dist / max(0.45 * span, 1.0))
        let pullFactor = near + (1.0 - near) * clamp01(sink)
        let factor = gather * 0.16 * pullFactor * within
        return CGVector(dx: dx * factor, dy: dy * factor)
    }

    private func waitingOrSnapGather(at elapsed: TimeInterval) -> (gather: Double, haze: Double) {
        let pull = Self.clamp01(elapsed / Self.gatherSeconds)
        let smooth = Self.ease(pull)
        var gather = Self.holdStrength * smooth
        var haze = smooth * pull
        if let snapStart = snapStartElapsed, elapsed >= snapStart {
            let from = snapFromGather
            let top = max(Self.strikeStrength, from)
            let duration = snapDurationSeconds
            let blow = duration > 0 ? Self.clamp01((elapsed - snapStart) / duration) : 1.0
            let smoothBlow = Self.ease(blow)
            gather = from + (top - from) * smoothBlow
            haze = max(haze, smoothBlow)
        }
        return (gather, haze)
    }

    static func clamp01(_ x: Double) -> Double {
        min(1.0, max(0.0, x))
    }

    static func ease(_ t: Double) -> Double {
        let x = clamp01(t)
        return x * x * (3.0 - 2.0 * x)
    }

    static func land(_ t: Double) -> Double {
        let x = clamp01(t)
        return 1.0 - pow(1.0 - x, 3.0)
    }
}
