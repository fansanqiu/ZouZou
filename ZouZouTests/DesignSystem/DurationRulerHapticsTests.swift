import Foundation
import Testing
@testable import ZouZou

/// 时长刻度滚轮的触感分档、速度缩放与普通刻度限频。
struct DurationRulerHapticsTests {
    // MARK: - 分档

    @Test func highestTierPrefersHighestCrossedMark() {
        #expect(DurationRulerHapticScore.highestTier(from: 5, to: 5) == nil)
        #expect(DurationRulerHapticScore.highestTier(from: 3, to: 4) == .minute)
        #expect(DurationRulerHapticScore.highestTier(from: 4, to: 5) == .fiveMinutes)
        #expect(DurationRulerHapticScore.highestTier(from: 8, to: 10) == .tenMinutes)
        #expect(DurationRulerHapticScore.highestTier(from: 55, to: 60) == .hour)
        #expect(DurationRulerHapticScore.highestTier(from: 58, to: 62) == .hour)
        #expect(DurationRulerHapticScore.highestTier(from: 65, to: 55) == .hour)

        // 反向滑动与单帧跨多格。
        #expect(DurationRulerHapticScore.highestTier(from: 12, to: 2) == .tenMinutes)
        #expect(DurationRulerHapticScore.highestTier(from: 2, to: 12) == .tenMinutes)
        #expect(DurationRulerHapticScore.highestTier(from: 2, to: 7) == .fiveMinutes)
    }

    @Test func tuningKeepsDistinctTiersAndFallbackWeights() {
        let minute = DurationRulerHapticScore.tuning(for: .minute)
        let five = DurationRulerHapticScore.tuning(for: .fiveMinutes)
        let ten = DurationRulerHapticScore.tuning(for: .tenMinutes)
        let hour = DurationRulerHapticScore.tuning(for: .hour)
        let boundary = DurationRulerHapticScore.tuning(for: .boundary)
        let settle = DurationRulerHapticScore.tuning(for: .settle)

        #expect(minute.intensity < five.intensity)
        #expect(five.intensity < ten.intensity)
        #expect(ten.intensity < hour.intensity)
        #expect(boundary.sharpness < minute.sharpness)
        #expect(settle.intensity < minute.intensity)

        #expect(minute.fallbackWeight == .light)
        #expect(five.fallbackWeight == .medium)
        #expect(ten.fallbackWeight == .medium)
        #expect(ten.fallbackIntensity > five.fallbackIntensity)
        #expect(hour.fallbackWeight == .heavy)
        #expect(boundary.fallbackWeight == .heavy)
        #expect(settle.fallbackWeight == .light)
    }

    // MARK: - 速度自适应

    @Test func speedScalesTicksDownButNotBoundaryOrSettle() {
        #expect(DurationRulerHapticScore.speedScale(for: 0) == 1.0)
        #expect(DurationRulerHapticScore.speedScale(for: 2) == 1.0)
        #expect(DurationRulerHapticScore.speedScale(for: -2) == 1.0)
        #expect(abs(DurationRulerHapticScore.speedScale(for: 6) - 0.85) < 1e-9)
        #expect(abs(DurationRulerHapticScore.speedScale(for: 10) - 0.7) < 1e-9)
        #expect(DurationRulerHapticScore.speedScale(for: 100) == 0.7)

        let fastMinute = DurationRulerHapticScore.events(for: .minute, speed: 10)[0]
        #expect(abs(fastMinute.intensity - 0.32 * 0.7) < 1e-9)
        #expect(fastMinute.sharpness == DurationRulerHapticScore.tuning(for: .minute).sharpness)

        let fastBoundary = DurationRulerHapticScore.events(for: .boundary, speed: 10)[0]
        #expect(fastBoundary.intensity == DurationRulerHapticScore.tuning(for: .boundary).intensity)
        let fastSettle = DurationRulerHapticScore.events(for: .settle, speed: 10)[0]
        #expect(fastSettle.intensity == DurationRulerHapticScore.tuning(for: .settle).intensity)
    }

    // MARK: - 限频

    @Test func minuteTicksThrottleButMajorTiersAndBoundaryBypass() {
        var throttle = DurationRulerHapticThrottle()
        func admit(_ tier: DurationRulerHapticTier, at time: TimeInterval) -> Bool {
            throttle.admit(tier, at: time)
        }
        #expect(admit(.minute, at: 1.000))
        #expect(!admit(.minute, at: 1.020))
        #expect(admit(.minute, at: 1.036))

        // 5 分钟及以上档位不受最短间隔限制，并重置普通刻度的冷却。
        #expect(admit(.tenMinutes, at: 1.040))
        #expect(!admit(.minute, at: 1.050))
        #expect(admit(.minute, at: 1.076))

        // 边界与落位永远放行，且不影响普通刻度冷却。
        #expect(admit(.boundary, at: 1.077))
        #expect(admit(.boundary, at: 1.078))
        #expect(admit(.settle, at: 1.079))
        #expect(!admit(.minute, at: 1.080))
        #expect(admit(.minute, at: 1.113))
    }
}
