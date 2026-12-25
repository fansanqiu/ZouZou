import CoreHaptics
import Foundation

/// 时长刻度滚轮的触感档位。
enum DurationRulerHapticTier: Equatable, Sendable {
    /// 1 分钟普通刻度。
    case minute
    /// 5 分钟中刻度。
    case fiveMinutes
    /// 10 分钟整十刻度。
    case tenMinutes
    /// 整小时刻度。
    case hour
    /// 拖到或撞到上下限。
    case boundary
    /// 松手吸附到整分钟的落位。
    case settle
}

struct DurationRulerHapticTuning: Equatable, Sendable {
    let intensity: Double
    let sharpness: Double
    let fallbackWeight: HapticImpactWeight
    let fallbackIntensity: Double
}

/// 刻度滚轮的可调参数。默认值即当前固化参数；Debug 构建下可由 `DurationRulerHapticTuner` 覆盖。
struct DurationRulerHapticSettings: Equatable, Codable, Sendable {
    struct Tier: Equatable, Codable, Sendable {
        var intensity: Double
        var sharpness: Double
    }

    var minute = Tier(intensity: 0.32, sharpness: 0.55)
    var fiveMinutes = Tier(intensity: 0.50, sharpness: 0.65)
    var tenMinutes = Tier(intensity: 0.70, sharpness: 0.75)
    var hour = Tier(intensity: 0.85, sharpness: 0.80)
    var boundary = Tier(intensity: 0.80, sharpness: 0.25)
    var settle = Tier(intensity: 0.22, sharpness: 0.35)
    /// 普通刻度的最小触发间隔（秒）。
    var minimumTickInterval: Double = 0.036
    /// 快滑时强度缩放到的比例。
    var fastScale: Double = 0.7
    /// 单个触感事件时长（秒）；0 为瞬态敲击，大于 0 为带衰减的连续震动。
    var eventDuration: Double = 0

    static let current = DurationRulerHapticSettings()

    /// B 预设：更轻、更脆、分档对比更强，用于和 A 做明显对比。
    static let alternative: DurationRulerHapticSettings = {
        var settings = DurationRulerHapticSettings()
        settings.minute = Tier(intensity: 0.18, sharpness: 0.85)
        settings.fiveMinutes = Tier(intensity: 0.38, sharpness: 0.88)
        settings.tenMinutes = Tier(intensity: 0.62, sharpness: 0.92)
        settings.hour = Tier(intensity: 0.92, sharpness: 0.90)
        settings.boundary = Tier(intensity: 0.95, sharpness: 0.35)
        settings.settle = Tier(intensity: 0.12, sharpness: 0.20)
        settings.minimumTickInterval = 0.025
        settings.fastScale = 0.50
        return settings
    }()

    subscript(tier: DurationRulerHapticTier) -> Tier {
        get {
            switch tier {
            case .minute: minute
            case .fiveMinutes: fiveMinutes
            case .tenMinutes: tenMinutes
            case .hour: hour
            case .boundary: boundary
            case .settle: settle
            }
        }
        set {
            switch tier {
            case .minute: minute = newValue
            case .fiveMinutes: fiveMinutes = newValue
            case .tenMinutes: tenMinutes = newValue
            case .hour: hour = newValue
            case .boundary: boundary = newValue
            case .settle: settle = newValue
            }
        }
    }

    /// 运行时生效的参数：Debug 构建读调试调节器，Release 构建固定为默认参数。
    @MainActor
    static var active: DurationRulerHapticSettings {
        #if DEBUG
        DurationRulerHapticTuner.shared.settings
        #else
        .current
        #endif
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
        case .fiveMinutes:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .medium, fallbackIntensity: 0.55)
        case .tenMinutes:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .medium, fallbackIntensity: 0.85)
        case .hour:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .heavy, fallbackIntensity: 0.7)
        case .boundary:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .heavy, fallbackIntensity: 1.0)
        case .settle:
            DurationRulerHapticTuning(intensity: value.intensity, sharpness: value.sharpness, fallbackWeight: .light, fallbackIntensity: 0.4)
        }
    }

    /// 速度越快，刻度触感越轻；边界与落位不随速度变化。
    static func speedScale(for speed: Double, settings: DurationRulerHapticSettings = .current) -> Double {
        let x = min(1, max(0, (abs(speed) - slowSpeed) / (fastSpeed - slowSpeed)))
        return 1.0 - (1.0 - settings.fastScale) * x
    }

    static func scale(for tier: DurationRulerHapticTier, speed: Double, settings: DurationRulerHapticSettings = .current) -> Double {
        switch tier {
        case .boundary, .settle: 1.0
        case .minute, .fiveMinutes, .tenMinutes, .hour: speedScale(for: speed, settings: settings)
        }
    }

    /// 一帧跨过多格时取跨过的最高档位。
    static func highestTier(from previous: Int, to current: Int) -> DurationRulerHapticTier? {
        guard previous != current else { return nil }
        let crossed = current > previous ? (previous + 1)...current : current...(previous - 1)
        if crossed.contains(where: { $0 > 0 && $0.isMultiple(of: 60) }) { return .hour }
        if crossed.contains(where: { $0.isMultiple(of: 10) }) { return .tenMinutes }
        if crossed.contains(where: { $0.isMultiple(of: 5) }) { return .fiveMinutes }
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

/// 普通刻度限频：5 分钟及以上档位、边界和落位不受限，避免快滑时漏掉重要刻度。
struct DurationRulerHapticThrottle: Equatable, Sendable {
    var minimumInterval: TimeInterval = DurationRulerHapticScore.minimumTickInterval
    private var lastTickTime: TimeInterval = -.infinity

    mutating func admit(_ tier: DurationRulerHapticTier, at time: TimeInterval) -> Bool {
        switch tier {
        case .minute:
            guard time - lastTickTime >= minimumInterval else { return false }
            lastTickTime = time
            return true
        case .fiveMinutes, .tenMinutes, .hour:
            lastTickTime = time
            return true
        case .boundary, .settle:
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
        let settings = DurationRulerHapticSettings.active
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
