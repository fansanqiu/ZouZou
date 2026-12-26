import CoreHaptics
import Foundation

/// 点「开始」后的鼓点律动：密集轻敲逐渐加重 → 等待期保持 → 波浪起势时炸开 → 快速回拢；
/// 取消或失败时用一小段快速收束。
enum StartTransitionHapticScore {
    /// 聚拢段与视觉 `StartTransition.gatherSeconds`（1.5s）对齐。
    static let rampDuration: TimeInterval = StartTransition.gatherSeconds
    /// 减弱动态效果下的缩短版蓄力时长。
    static let reducedRampDuration: TimeInterval = 0.32
    static let rampTapCount = 16
    static let reducedRampTapCount = 5
    /// 等待算路时的保持节拍周期。
    static let holdCycleDuration: TimeInterval = 0.32
    static let reducedHoldCycleDuration: TimeInterval = 0.2
    /// 聚拢最后一拍略早于 1.5s 到点，给起波爆发留出利落的短促静默收口，放大爆发对比度。
    static let rampTailLead: TimeInterval = 0.11

    // MARK: - 蓄力：密集轻敲逐渐加重

    static func ramp() -> [HapticEvent] {
        ramp(duration: rampDuration, count: rampTapCount)
    }

    static func reducedRamp() -> [HapticEvent] {
        ramp(duration: reducedRampDuration, count: reducedRampTapCount)
    }

    static func ramp(duration: TimeInterval, count: Int) -> [HapticEvent] {
        guard duration > 0, count > 0 else { return [] }
        guard count > 1 else {
            return [HapticEvent(time: 0, intensity: 0.12, sharpness: 0.35)]
        }
        let lead = min(rampTailLead, duration * 0.2)
        let end = duration - lead
        return (0..<count).map { index in
            let x = Double(index) / Double(count - 1)
            // 指数分布：前段敲击密集，越到后面间隔越松，末拍控制在 0.62 为起波满强度爆发留足反差。
            let time = end * pow(x, 1.25)
            let intensity = 0.10 + 0.52 * pow(x, 1.5)
            let sharpness = 0.30 + 0.32 * x
            return HapticEvent(time: time, intensity: intensity, sharpness: sharpness)
        }
    }

    // MARK: - 等待算路：保持节拍

    static func holdCycle() -> [HapticEvent] {
        holdCycle(period: holdCycleDuration)
    }

    static func reducedHoldCycle() -> [HapticEvent] {
        holdCycle(period: reducedHoldCycleDuration)
    }

    static func holdCycle(period: TimeInterval) -> [HapticEvent] {
        [
            HapticEvent(time: 0, intensity: 0.60, sharpness: 0.56),
            HapticEvent(time: period * 0.45, intensity: 0.40, sharpness: 0.42),
        ]
    }

    // MARK: - 起波：炸开 + 快速回拢

    static func burst() -> [HapticEvent] {
        burst(scale: 1.0)
    }

    static func reducedBurst() -> [HapticEvent] {
        burst(scale: 0.55)
    }

    private static func burst(scale: Double) -> [HapticEvent] {
        [
            // 炸开：满强度锐利主击 + 紧贴双连闷重击 + 满强度带持续力的低频轰鸣余震。
            HapticEvent(time: 0, intensity: 1.0, sharpness: 0.96),
            HapticEvent(time: 0, intensity: 1.0, sharpness: 0.22, duration: 0.22 * scale, sustained: 0.45),
            HapticEvent(time: 0.028 * scale, intensity: 1.0, sharpness: 0.35),
            // 快速回拢：在视觉 0.24s 松手窗口内迅速收住的两拍。
            HapticEvent(time: 0.11 * scale, intensity: 0.48, sharpness: 0.28),
            HapticEvent(time: 0.19 * scale, intensity: 0.22, sharpness: 0.14),
        ]
    }

    // MARK: - 取消 / 失败：快速收束的小节拍

    static func closing() -> [HapticEvent] {
        [
            HapticEvent(time: 0, intensity: 0.55, sharpness: 0.45),
            HapticEvent(time: 0.09, intensity: 0.26, sharpness: 0.18),
        ]
    }

    /// 无 Taptic Engine 或 Core Haptics 不可用时，按强度退回到轻 / 中 / 重撞击。
    static func impactWeight(for intensity: Double) -> HapticImpactWeight {
        HapticImpactWeight(intensity: intensity)
    }
}

/// 过场触感播放接缝：默认实现走 Core Haptics，不支持时降级为轻/中/重撞击；测试可注入替身。
@MainActor
protocol StartTransitionHapticPlaying: AnyObject {
    /// 按下开始：播放蓄力鼓点；若在蓄力结束后仍未收到 `burst` / `close`，自动进入等待保持节拍。
    func begin(reduced: Bool)
    /// 起波瞬间：停止蓄力/保持，播放炸开 + 快速回拢。
    func burst()
    /// 取消或失败：停止蓄力/保持，播放快速收束小节拍。
    func close()
    /// 只停止仍在持续的蓄力/保持节拍，不打断已经起播的炸开或收束。
    func stopSustained()
}

/// Core Haptics 不可用时的撞击降级：把同一份时间线映射为轻 / 中 / 重撞击。
@MainActor
final class StartTransitionImpactFallback {
    private let output = HapticImpactOutput()
    private var sustainedTask: Task<Void, Never>?
    private var oneShotTask: Task<Void, Never>?

    func playSustained(_ events: [HapticEvent], loop: Bool, period: TimeInterval) {
        sustainedTask?.cancel()
        output.prepare()
        sustainedTask = schedule(events, loop: loop, period: period)
    }

    func playOneShot(_ events: [HapticEvent]) {
        oneShotTask?.cancel()
        output.prepare()
        oneShotTask = schedule(events, loop: false, period: 0)
    }

    func stopSustained() {
        sustainedTask?.cancel()
        sustainedTask = nil
    }

    func stopAll() {
        sustainedTask?.cancel()
        sustainedTask = nil
        oneShotTask?.cancel()
        oneShotTask = nil
    }

    private func schedule(
        _ events: [HapticEvent],
        loop: Bool,
        period: TimeInterval
    ) -> Task<Void, Never> {
        let sorted = events.sorted { $0.time < $1.time }
        let cycle = max(period, (sorted.last?.time ?? 0) + 0.02)
        return Task { @MainActor [weak self] in
            repeat {
                var elapsed: TimeInterval = 0
                for event in sorted {
                    let wait = max(0, event.time - elapsed)
                    if wait > 0 {
                        do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                    }
                    elapsed = max(elapsed, event.time)
                    self?.output.fire(
                        weight: StartTransitionHapticScore.impactWeight(for: event.intensity),
                        intensity: event.intensity
                    )
                }
                guard loop else { return }
                let remaining = cycle - elapsed
                if remaining > 0 {
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                }
            } while !Task.isCancelled
        }
    }
}

/// 默认触感播放器：优先 Core Haptics；不支持或中途失败时无缝降级为撞击反馈。
@MainActor
final class StartTransitionHapticPlayer: StartTransitionHapticPlaying {
    private enum Phase {
        case idle
        case ramp
        case hold
        case burst
        case closing
    }

    private var coreEngine: HapticCoreEngine?
    private var coreDisabled = false
    private let impacts = StartTransitionImpactFallback()
    private var phase: Phase = .idle
    private var reduced = false
    private var handoffTask: Task<Void, Never>?
    private var sustainedPlayer: CHHapticPatternPlayer?
    private var oneShotPlayers: [CHHapticPatternPlayer] = []

    init() {
        coreEngine = HapticSupport.supportsCoreHaptics
            ? HapticCoreEngine()
            : nil
        coreDisabled = coreEngine == nil
    }

    func begin(reduced: Bool) {
        resetAll()
        self.reduced = reduced
        phase = .ramp
        let events = reduced ? StartTransitionHapticScore.reducedRamp() : StartTransitionHapticScore.ramp()
        let duration = reduced ? StartTransitionHapticScore.reducedRampDuration : StartTransitionHapticScore.rampDuration
        playSustained(events, loop: false, period: duration)
        handoffTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            guard let self, self.phase == .ramp else { return }
            self.phase = .hold
            let holdEvents = self.reduced
                ? StartTransitionHapticScore.reducedHoldCycle()
                : StartTransitionHapticScore.holdCycle()
            let period = self.reduced
                ? StartTransitionHapticScore.reducedHoldCycleDuration
                : StartTransitionHapticScore.holdCycleDuration
            self.playSustained(holdEvents, loop: true, period: period)
        }
    }

    func burst() {
        guard phase != .burst else { return }
        handoffTask?.cancel()
        handoffTask = nil
        stopSustainedPlayers()
        phase = .burst
        let events = reduced ? StartTransitionHapticScore.reducedBurst() : StartTransitionHapticScore.burst()
        playOneShot(events)
    }

    func close() {
        handoffTask?.cancel()
        handoffTask = nil
        stopSustainedPlayers()
        phase = .closing
        playOneShot(StartTransitionHapticScore.closing())
    }

    func stopSustained() {
        handoffTask?.cancel()
        handoffTask = nil
        if phase == .ramp || phase == .hold {
            phase = .idle
        }
        stopSustainedPlayers()
    }

    // MARK: - Playback

    private func playSustained(_ events: [HapticEvent], loop: Bool, period: TimeInterval) {
        stopSustainedPlayers()
        if let player = playCore(events, loop: loop) {
            sustainedPlayer = player
        } else {
            impacts.playSustained(events, loop: loop, period: period)
        }
    }

    private func playOneShot(_ events: [HapticEvent]) {
        stopOneShotPlayers()
        if let player = playCore(events, loop: false) {
            oneShotPlayers = [player]
        } else {
            impacts.playOneShot(events)
        }
    }

    private func playCore(_ events: [HapticEvent], loop: Bool) -> CHHapticPatternPlayer? {
        guard !coreDisabled, let engine = coreEngine else { return nil }
        do {
            return try engine.play(events: events, loop: loop)
        } catch {
            coreDisabled = true
            return nil
        }
    }

    private func stopSustainedPlayers() {
        if let player = sustainedPlayer {
            try? player.stop(atTime: CHHapticTimeImmediate)
            sustainedPlayer = nil
        }
        impacts.stopSustained()
    }

    private func stopOneShotPlayers() {
        for player in oneShotPlayers {
            try? player.stop(atTime: CHHapticTimeImmediate)
        }
        oneShotPlayers = []
    }

    private func resetAll() {
        handoffTask?.cancel()
        handoffTask = nil
        stopSustainedPlayers()
        stopOneShotPlayers()
        impacts.stopAll()
        phase = .idle
    }
}
