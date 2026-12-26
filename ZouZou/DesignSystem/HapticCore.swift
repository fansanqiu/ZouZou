import CoreHaptics
import Foundation
import UIKit

/// 单个触感事件：`duration == 0` 为瞬态敲击，`duration > 0` 为连续震动（`sustained` 控制衰减前的持续力度）。
struct HapticEvent: Equatable, Sendable {
    let time: TimeInterval
    let intensity: Double
    let sharpness: Double
    let duration: TimeInterval
    let sustained: Double

    init(
        time: TimeInterval = 0,
        intensity: Double,
        sharpness: Double,
        duration: TimeInterval = 0,
        sustained: Double = 0
    ) {
        self.time = time
        self.intensity = min(1, max(0, intensity))
        self.sharpness = min(1, max(0, sharpness))
        self.duration = max(0, duration)
        self.sustained = min(1, max(0, sustained))
    }
}

/// 无 Core Haptics 时的撞击降级档位。
enum HapticImpactWeight: Equatable, Sendable {
    case light
    case medium
    case heavy

    init(intensity: Double) {
        if intensity >= 0.72 { self = .heavy }
        else if intensity >= 0.36 { self = .medium }
        else { self = .light }
    }
}

/// 平台能力判断：Core Haptics 是否可用。
@MainActor
enum HapticSupport {
    static var supportsCoreHaptics: Bool {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }
}

/// 共用的 Core Haptics 引擎封装：按需启动、预热，并把事件序列转成可播放的 pattern player。
@MainActor
final class HapticCoreEngine {
    private let engine: CHHapticEngine
    private var isRunning = false

    init?() {
        guard let engine = try? CHHapticEngine() else { return nil }
        self.engine = engine
        engine.playsHapticsOnly = true
        engine.isAutoShutdownEnabled = true
    }

    func prepare() {
        try? startIfNeeded()
    }

    func play(events: [HapticEvent], loop: Bool) throws -> CHHapticPatternPlayer {
        configureHandlersIfNeeded()
        try startIfNeeded()
        let pattern = try Self.makePattern(events)
        if loop {
            let player = try engine.makeAdvancedPlayer(with: pattern)
            player.loopEnabled = true
            try player.start(atTime: CHHapticTimeImmediate)
            return player
        }
        let player = try engine.makePlayer(with: pattern)
        try player.start(atTime: CHHapticTimeImmediate)
        return player
    }

    private func configureHandlersIfNeeded() {
        engine.stoppedHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.isRunning = false }
        }
        engine.resetHandler = { [weak self] in
            Task { @MainActor [weak self] in
                self?.isRunning = false
                self?.prepare()
            }
        }
    }

    private func startIfNeeded() throws {
        guard !isRunning else { return }
        try engine.start()
        isRunning = true
    }

    static func makePattern(_ events: [HapticEvent]) throws -> CHHapticPattern {
        let sorted = events.sorted { $0.time < $1.time }
        let chEvents: [CHHapticEvent] = sorted.map { event in
            var parameters = [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(event.intensity)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(event.sharpness)),
            ]
            if event.duration > 0 {
                parameters.append(CHHapticEventParameter(parameterID: .attackTime, value: 0.004))
                let decayRatio = 0.8 - 0.35 * event.sustained
                parameters.append(CHHapticEventParameter(parameterID: .decayTime, value: Float(event.duration * decayRatio)))
                parameters.append(CHHapticEventParameter(parameterID: .sustained, value: Float(event.sustained)))
                return CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: parameters,
                    relativeTime: event.time,
                    duration: event.duration
                )
            }
            return CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: event.time)
        }
        return try CHHapticPattern(events: chEvents, parameters: [])
    }
}

/// Core Haptics 不可用时的轻 / 中 / 重撞击输出。
@MainActor
final class HapticImpactOutput {
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)

    func prepare() {
        light.prepare()
        medium.prepare()
        heavy.prepare()
    }

    func fire(weight: HapticImpactWeight, intensity: Double) {
        let value = CGFloat(min(1, max(0, intensity)))
        switch weight {
        case .light: light.impactOccurred(intensity: value)
        case .medium: medium.impactOccurred(intensity: value)
        case .heavy: heavy.impactOccurred(intensity: value)
        }
    }
}
