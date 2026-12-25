import CoreHaptics
import Foundation

/// 时长刻度滚轮的触感档位：单数（每 1 分钟）、整数（每 10 分钟，含整小时）、边界。
/// 松手落位不单独成档，固定复用单数档。
enum DurationRulerHapticTier: Equatable, Sendable {
    /// 单数刻度：每 1 分钟。
    case minute
    /// 整数刻度：每 10 分钟（含整小时）。
    case tenMinutes
    /// 拖到或撞到上下限。
    case boundary
}

struct DurationRulerHapticTuning: Equatable, Sendable {
    let intensity: Double
    let sharpness: Double
    let fallbackWeight: HapticImpactWeight
    let fallbackIntensity: Double
}

/// 刻度滚轮的触感参数，默认值即当前固化参数。
struct DurationRulerHapticSettings: Equatable, Codable, Sendable {
    struct Tier: Equatable, Codable, Sendable {
        var intensity: Double
        var sharpness: Double
    }

    var minute = Tier(intensity: 0.30, sharpness: 0.60)
    var tenMinutes = Tier(intensity: 0.80, sharpness: 1.0)
    var boundary = Tier(intensity: 1.0, sharpness: 1.0)
    /// 普通刻度的最小触发间隔（秒）。
    var minimumTickInterval: Double = 0.036
    /// 快滑时强度缩放到的比例。
    var fastScale: Double = 0.7
    /// 单个触感事件时长（秒）；0 为瞬态敲击，大于 0 为带衰减的连续震动。
    var eventDuration: Double = 0

    static let current = DurationRulerHapticSettings()

    subscript(tier: DurationRulerHapticTier) -> Tier {
        get {
            switch tier {
            case .minute: minute
            case .tenMinutes: tenMinutes
            case .boundary: boundary
            }
        }
        set {
            switch tier {
            case .minute: minute = newValue
            case .tenMinutes: tenMinutes = newValue
            case .boundary: boundary = newValue
            }
        }
    }
}

/// 刻度滚轮的触感参数与纯逻辑：分档、速度缩放、限频。
enum DurationRulerHapticScore {
    /// 普通刻度的最小触发间隔。
    static let minimumTickInterval: TimeInterval = DurationRulerHapticSettings.current.minimumTickInterval
    /// 低于该速度（分钟/秒）使用满强度。
    static let slowSpeed: Double = 2.0
    /// 高于该速度时强度缩放；默认缩到 0.7。
    static let fastSpeed: Double = 10.0

    static func tuning(for tier: DurationRulerHapticTier, settings: DurationRulerHapticSettings = .current) -> DurationRulerHapticTuning {
        let value = settings[tier]
        return switch tier {
        case .minute:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .light, fallbackIntensity: 0.6)
        case .tenMinutes:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .medium, fallbackIntensity: 0.85)
        case .boundary:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .heavy, fallbackIntensity: 1.0)
        }
    }

    /// 速度越快，刻度触感越轻；边界不随速度变化。
    static func speedScale(for speed: Double, settings: DurationRulerHapticSettings = .current) -> Double {
        let x = min(1, max(0, (abs(speed) - slowSpeed) / (fastSpeed - slowSpeed)))
        return 1.0 - (1.0 - settings.fastScale) * x
    }

    static func scale(for tier: DurationRulerHapticTier, speed: Double, settings: DurationRulerHapticSettings = .current) -> Double {
        switch tier {
        case .boundary: 1.0
        case .minute, .tenMinutes: speedScale(for: speed, settings: settings)
        }
    }

    /// 一帧跨过多格时取跨过的最高档位。
    static func highestTier(from previous: Int, to current: Int) -> DurationRulerHapticTier? {
        guard previous != current else { return nil }
        let crossed = current > previous ? (previous + 1)...current : current...(previous - 1)
        if crossed.contains(where: { $0 > 0 && $0.isMultiple(of: 10) }) { return .tenMinutes }
        return .minute
    }

    static func events(
        for tier: DurationRulerHapticTier,
        speed: Double = 0,
        settings: DurationRulerHapticSettings = .current
    ) -> [HapticEvent] {
        let tuning = tuning(for: tier, settings: settings)
        return [
            HapticEvent(
                time: 0,
                intensity: tuning.intensity * scale(for: tier, speed: speed, settings: settings),
                sharpness: tuning.sharpness,
                duration: settings.eventDuration
            ),
        ]
    }
}

/// 普通刻度限频：整数档位和边界不受限，避免快滑时漏掉重要刻度。
struct DurationRulerHapticThrottle: Equatable, Sendable {
    var minimumInterval: TimeInterval = DurationRulerHapticScore.minimumTickInterval
    private var lastTickTime: TimeInterval = -.infinity

    mutating func admit(_ tier: DurationRulerHapticTier, at time: TimeInterval) -> Bool {
        switch tier {
        case .minute:
            guard time - lastTickTime >= minimumInterval else { return false }
            lastTickTime = time
            return true
        case .tenMinutes:
            lastTickTime = time
            return true
        case .boundary:
            return true
        }
    }
}

/// 刻度滚轮触感播放接缝：默认走 Core Haptics，不支持时降级为轻/中/重撞击。
@MainActor
protocol DurationRulerHapticPlaying: AnyObject {
    func prepare()
    func play(_ tier: DurationRulerHapticTier, speed: Double)
}

@MainActor
final class DurationRulerHapticPlayer: DurationRulerHapticPlaying {
    private var coreEngine: HapticCoreEngine?
    private var coreDisabled = false
    private let impacts = HapticImpactOutput()
    private var lastPlayer: CHHapticPatternPlayer?

    init() {
        coreEngine = HapticSupport.supportsCoreHaptics ? HapticCoreEngine() : nil
        coreDisabled = coreEngine == nil
    }

    func prepare() {
        if !coreDisabled, let coreEngine {
            coreEngine.prepare()
        } else {
            impacts.prepare()
        }
    }

    func play(_ tier: DurationRulerHapticTier, speed: Double) {
        let settings = DurationRulerHapticSettings.current
        let tuning = DurationRulerHapticScore.tuning(for: tier, settings: settings)
        let events = DurationRulerHapticScore.events(for: tier, speed: speed, settings: settings)
        if !coreDisabled, let coreEngine {
            do {
                lastPlayer = try coreEngine.play(events: events, loop: false)
                return
            } catch {
                coreDisabled = true
            }
        }
        impacts.fire(
            weight: tuning.fallbackWeight,
            intensity: tuning.fallbackIntensity * DurationRulerHapticScore.scale(for: tier, speed: speed, settings: settings)
        )
    }
}
