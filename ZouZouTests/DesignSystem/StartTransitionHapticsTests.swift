import Foundation
import Testing
@testable import ZouZou

/// 点「开始」后的触感鼓点律动：蓄力渐强、等待保持、起波炸开回拢、取消/失败收束与降级映射。
struct StartTransitionHapticsTests {
    // MARK: - 蓄力：密集轻敲逐渐加重

    @Test func rampStartsImmediatelyWithDenseLightTapsAndGrowsHeavier() {
        let events = StartTransitionHapticScore.ramp()
        #expect(events.count == StartTransitionHapticScore.rampTapCount)
        #expect(events.first!.time == 0)
        #expect(events.map(\.time) == events.map(\.time).sorted())

        // 第一拍轻、最后一拍控制在中等偏重，为起波 1.0 满强度爆发留足反差，强度全程单调不减。
        let first = events[0]
        let last = events[events.count - 1]
        #expect(first.intensity < 0.2)
        #expect(last.intensity > 0.55)
        #expect(last.intensity < 0.70)
        #expect(zip(events, events.dropFirst()).allSatisfy { pair in
            pair.0.intensity <= pair.1.intensity
        })
        #expect(zip(events, events.dropFirst()).allSatisfy { pair in
            pair.0.sharpness <= pair.1.sharpness
        })

        // 前段间隔比后段密：像鼓点渐强而不是匀速滴答。
        let gaps = zip(events, events.dropFirst()).map { pair in pair.1.time - pair.0.time }
        #expect(gaps.first! < gaps.last!)

        // 最后一拍落在 1.5s 聚拢结束前，给起波留出收口。
        #expect(last.time < StartTransition.gatherSeconds)
        #expect(last.time > StartTransition.gatherSeconds - StartTransitionHapticScore.rampTailLead - 0.001)
    }

    @Test func reducedRampIsShorterAndSparserThanStandardRamp() {
        let standard = StartTransitionHapticScore.ramp()
        let reduced = StartTransitionHapticScore.reducedRamp()
        #expect(reduced.count < standard.count)
        #expect(reduced.last!.time < standard.last!.time)
        #expect(reduced.last!.time < StartTransitionHapticScore.reducedRampDuration)
    }

    // MARK: - 等待算路：保持节拍

    @Test func holdCycleRepeatsWithinPeriodAndStaysBelowBurst() {
        let cycle = StartTransitionHapticScore.holdCycle()
        #expect(cycle.count == 2)
        #expect(cycle.first!.time == 0)
        #expect(cycle.allSatisfy { $0.time < StartTransitionHapticScore.holdCycleDuration })
        #expect(cycle.allSatisfy { $0.intensity < 0.8 })

        let reduced = StartTransitionHapticScore.reducedHoldCycle()
        #expect(reduced.allSatisfy { $0.time < StartTransitionHapticScore.reducedHoldCycleDuration })
    }

    // MARK: - 起波：炸开 + 快速回拢

    @Test func burstPeaksAtZeroThenRecoilsWithinVisualLetGoWindow() {
        let events = StartTransitionHapticScore.burst()
        let burstAtZero = events.filter { $0.time == 0 }
        #expect(burstAtZero.contains { $0.intensity == 1.0 && $0.duration == 0 })
        #expect(burstAtZero.contains { $0.intensity == 1.0 && $0.duration > 0 && $0.sustained > 0 })

        let doublePunch = events.filter { $0.time > 0 && $0.time <= 0.04 }
        #expect(doublePunch.contains { $0.intensity == 1.0 && $0.duration == 0 })

        let recoil = events.filter { $0.time > 0.04 }
        #expect(!recoil.isEmpty)
        #expect(recoil.allSatisfy { $0.intensity < 1.0 })
        #expect(recoil.last!.time <= StartTransition.letGoSeconds)
        #expect(recoil.map(\.intensity) == recoil.map(\.intensity).sorted(by: >))
    }

    @Test func reducedBurstCompressesRecoilTiming() {
        let standard = StartTransitionHapticScore.burst()
        let reduced = StartTransitionHapticScore.reducedBurst()
        let standardTail = standard.map(\.time).max()!
        let reducedTail = reduced.map(\.time).max()!
        #expect(reducedTail < standardTail)
        #expect(reduced.contains { $0.intensity == 1.0 && $0.duration == 0 })
    }

    // MARK: - 取消 / 失败：快速收束

    @Test func closingBeatFinishesWithinReleaseWindow() {
        let events = StartTransitionHapticScore.closing()
        #expect(events.first!.time == 0)
        #expect(events.last!.time <= StartTransition.releaseSeconds)
        #expect(events.map(\.intensity) == events.map(\.intensity).sorted(by: >))
        #expect(events.allSatisfy { $0.intensity < 1.0 })
    }

    // MARK: - 无 Taptic Engine 降级

    @Test func impactWeightMapsIntensityToLightMediumHeavy() {
        #expect(StartTransitionHapticScore.impactWeight(for: 0.12) == .light)
        #expect(StartTransitionHapticScore.impactWeight(for: 0.35) == .light)
        #expect(StartTransitionHapticScore.impactWeight(for: 0.36) == .medium)
        #expect(StartTransitionHapticScore.impactWeight(for: 0.71) == .medium)
        #expect(StartTransitionHapticScore.impactWeight(for: 0.72) == .heavy)
        #expect(StartTransitionHapticScore.impactWeight(for: 1.0) == .heavy)

        let weights = StartTransitionHapticScore.ramp().map {
            StartTransitionHapticScore.impactWeight(for: $0.intensity)
        }
        #expect(weights.first == .light)
        #expect(weights.last == .medium)
    }

    // MARK: - 协调器接入

    @MainActor
    @Test func inPlaceTransitionPlaysShortenedRhythmAndBurstsOnReveal() async {
        let haptics = FakeHaptics()
        let coordinator = LiquidGlassSweepCoordinator(haptics: haptics)
        let id = LiquidGlassSweepID.custom("start.reveal")
        #expect(!coordinator.ownsHaptics(for: id))

        await withCheckedContinuation { continuation in
            coordinator.trigger(
                from: id,
                onComplete: { _ in continuation.resume() },
                work: { @MainActor in
                    #expect(coordinator.ownsHaptics(for: id))
                    return .reveal
                }
            )
        }
        #expect(haptics.calls == ["begin(true)", "burst"])
    }

    @MainActor
    @Test func inPlaceTransitionPlaysClosingBeatOnRelease() async {
        let haptics = FakeHaptics()
        let coordinator = LiquidGlassSweepCoordinator(haptics: haptics)
        let id = LiquidGlassSweepID.custom("start.release")

        await withCheckedContinuation { continuation in
            coordinator.trigger(
                from: id,
                onComplete: { _ in continuation.resume() },
                work: { .release }
            )
        }
        #expect(haptics.calls == ["begin(true)", "close"])
    }
}

@MainActor
private final class FakeHaptics: StartTransitionHapticPlaying {
    private(set) var calls: [String] = []

    func begin(reduced: Bool) {
        calls.append(reduced ? "begin(true)" : "begin(false)")
    }

    func burst() {
        calls.append("burst")
    }

    func close() {
        calls.append("close")
    }

    func stopSustained() {
        calls.append("stopSustained")
    }
}
