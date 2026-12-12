import CoreGraphics
import Foundation
import Testing
@testable import ZouZou

/// Action Button 液态玻璃按钮物理、逐字模糊动画、全屏聚拢与蓝色粒子折射波浪时序测试。
struct StartTransitionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    // MARK: - 1.5s Gather -> Snap -> Wave Reveal Timing

    @Test func fastRouteStillPlaysFullOneAndAHalfSecondGatherBeforeSnapping() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)
        transition.routeReady(at: at(0.2))

        // 0.2s 算完路线，仍需走满 1.5s 聚拢蓄力（SWEEP.gather = 1500ms）。
        #expect(transition.phase(at: at(0.2)) == .waiting)
        #expect(transition.phase(at: at(1.49)) == .waiting)
        #expect(!transition.shouldMountNavigation(at: at(1.49)))

        // 1.5s 满：进入深吸（hold 1.35 -> strike 1.8，时长 0.7 * (1 - 1.35/1.8) = 0.175s），并通知挂载底层导航。
        #expect(transition.phase(at: at(1.5)) == .snapping)
        #expect(transition.shouldMountNavigation(at: at(1.5)))
        #expect(abs(transition.snapDurationSeconds - 0.175) < 1e-6)

        // 底层导航在深吸期间就位：1.675s 准时起波。
        transition.navigationPresented(at: at(1.58))
        #expect(transition.phase(at: at(1.67)) == .snapping)
        #expect(transition.phase(at: at(1.68)) == .runningWave)

        // +0.0001s 避开 Date(timeIntervalSince1970: 1.8e9) 的浮点尾数量化误差。
        let waveStartFrame = transition.frame(at: at(1.6751))
        #expect(waveStartFrame.mode == .wave)
        #expect(waveStartFrame.triggersButtonPulse)
        // 起波首帧的旧屏聚拢值与深吸终点 1.8 连续衔接，随后在 0.24s 内松开。
        #expect(abs(waveStartFrame.gather - StartTransition.strikeStrength) < 2e-3)
        #expect(transition.frame(at: at(1.6751 + 0.25)).gather == 0)

        // 波浪走完（3.93s）后进入 entering 撤掉覆盖层。
        let end = 1.675 + StartTransition.waveDurationSeconds
        #expect(transition.phase(at: at(end - 0.02)) == .runningWave)
        #expect(transition.phase(at: at(end + 0.01)) == .entering)
    }

    @Test func slowRouteHoldsGatherBeyondOneAndAHalfSecondsUntilRouteArrives() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)

        // 超过 2.5s 也不退回旧算路卡片，继续保持 1.35 聚拢等待路线返回。
        #expect(transition.phase(at: at(2.8)) == .waiting)
        let held = transition.frame(at: at(2.8))
        #expect(held.mode == .gather)
        #expect(abs(held.gather - StartTransition.holdStrength) < 1e-6)
        #expect(!transition.shouldMountNavigation(at: at(2.8)))

        // 3.2s 路线到达：立即进入 0.175s 深吸，随后起波。
        transition.routeReady(at: at(3.2))
        #expect(transition.phase(at: at(3.21)) == .snapping)
        #expect(transition.shouldMountNavigation(at: at(3.21)))
        transition.navigationPresented(at: at(3.3))
        #expect(transition.phase(at: at(3.38)) == .runningWave)
    }

    @Test func awaitingNavigationCapsWaitAndStartsWaveEvenWithoutSheetCallback() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)
        transition.routeReady(at: at(0.4))

        // 1.675s 深吸结束但尚未收到 navigationPresented：进入 awaitingNavigation 保持 1.8 聚拢。
        #expect(transition.phase(at: at(1.70)) == .awaitingNavigation)
        #expect(abs(transition.frame(at: at(1.70)).gather - StartTransition.strikeStrength) < 1e-6)

        // 超过 navigationMountCapSeconds (0.95s) 后自动起波兜底，绝不死等。
        let cappedStart = 1.675 + StartTransition.navigationMountCapSeconds
        #expect(transition.phase(at: at(cappedStart + 0.01)) == .runningWave)
    }

    @Test func touchingScreenDuringWaveSkipsRemainingTailImmediately() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)
        transition.routeReady(at: at(0.3))
        transition.navigationPresented(at: at(1.55))

        #expect(transition.phase(at: at(2.0)) == .runningWave)
        transition.skipWave(at: at(2.0))
        #expect(transition.phase(at: at(2.0)) == .entering)
    }

    // MARK: - Cancel & Failure Smooth 0.22s Release

    @Test func cancellingDuringWaitingSmoothlyReleasesGatherOver220ms() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)
        let beforeCancel = transition.frame(at: at(1.0)).gather
        #expect(beforeCancel > 0.3)

        transition.beginRelease(.cancelled, at: at(1.0))
        #expect(transition.phase(at: at(1.05)) == .releasing(.cancelled))
        let midRelease = transition.frame(at: at(1.11)).gather
        #expect(midRelease > 0 && midRelease < beforeCancel)
        #expect(!transition.shouldMountNavigation(at: at(2.0)))

        #expect(transition.phase(at: at(1.0 + StartTransition.releaseSeconds + 0.01)) == .cancelled)
    }

    @Test func routeFailureSmoothlyReleasesGatherToFailedPhase() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)
        transition.beginRelease(.failed, at: at(0.9))

        #expect(transition.phase(at: at(1.0)) == .releasing(.failed))
        #expect(transition.phase(at: at(0.9 + StartTransition.releaseSeconds + 0.01)) == .failed)
    }

    // MARK: - Reduce Motion & Missing Capture Fallback

    @Test func reduceMotionSkipsGatherAndWaveAndEntersAfterShortFade() {
        var quick = StartTransition(reduceMotion: true, captureAvailable: true, startedAt: start)
        quick.routeReady(at: at(0.05))
        #expect(!quick.usesSweep)
        #expect(quick.frame(at: at(0.1)).mode == .reducedFade)
        #expect(quick.phase(at: at(0.1)) == .waiting)
        #expect(quick.phase(at: at(0.21)) == .entering)

        var slow = StartTransition(reduceMotion: true, captureAvailable: true, startedAt: start)
        slow.routeReady(at: at(1.2))
        #expect(slow.phase(at: at(1.1)) == .waiting)
        #expect(slow.phase(at: at(1.2)) == .entering)
    }

    @Test func keptButtonStaysVisibleUntilWaveRingClearsItsFarthestCorner() {
        let buttonRect = CGRect(x: 20, y: 760, width: 353, height: 54)
        // Farthest corner from center is hypot(176.5, 27) ≈ 178.55pt; fade starts after farthest + 24 ≈ 202.55pt.
        #expect(StartTransition.keptButtonOpacity(frontRadiusPt: 40, buttonRect: buttonRect, viewportHeight: 852) == 1.0)
        #expect(StartTransition.keptButtonOpacity(frontRadiusPt: 200, buttonRect: buttonRect, viewportHeight: 852) == 1.0)
        let midFade = StartTransition.keptButtonOpacity(frontRadiusPt: 330, buttonRect: buttonRect, viewportHeight: 852)
        #expect(midFade > 0.1 && midFade < 0.9)
        #expect(StartTransition.keptButtonOpacity(frontRadiusPt: 500, buttonRect: buttonRect, viewportHeight: 852) == 0.0)
    }

    // MARK: - Liquid Glass Action Button Physics, Letter Morph & Blue Wave Model

    @Test func actionButtonStatesOnlyExposeStartAndPlanningCopy() {
        #expect(LiquidGlassActionState.idle.title == "开始")
        #expect(LiquidGlassActionState.pending.title == "规划中")
    }

    @Test func perCharacterLetterMorphStaggersBlurAndBrightnessByTenMilliseconds() {
        let first = LiquidGlassLetterMotion.sample(characterIndex: 0, elapsed: 0.015, animated: true, reduceMotion: false)
        let third = LiquidGlassLetterMotion.sample(characterIndex: 2, elapsed: 0.015, animated: true, reduceMotion: false)
        #expect(first.opacity > 0)
        #expect(first.blurRadius < 10.0)
        // 第 3 个字在 15ms 时还没到 20ms 延迟起点，保持全糊且透明。
        #expect(third.opacity == 0)
        #expect(third.blurRadius == 10.0)
        #expect(third.brightness == 0)

        let settled = LiquidGlassLetterMotion.sample(characterIndex: 2, elapsed: 0.30, animated: true, reduceMotion: false)
        #expect(settled.opacity == 1.0)
        #expect(settled.blurRadius == 0.0)
        #expect(settled.brightness == 1.0)
    }

    @Test func dampedSpringOvershootsWhenUnderdampedAndSettlesCleanly() {
        var spring = LiquidGlassSpring(x: 0, v: 0)
        var maxReached = 0.0
        for _ in 0..<180 {
            _ = spring.step(to: 1.0, omega: 16.0, zeta: 0.6, dt: 1.0 / 60.0)
            maxReached = max(maxReached, spring.x)
        }
        #expect(maxReached > 1.05)
        #expect(spring.x == 1.0)
        #expect(spring.v == 0.0)
    }

    @Test func centerBlueWaveModelMatchesReferencePaletteAndParticleCount() {
        let (style, k) = LiquidGlassWaveModel.Style.centerBlue(viewportSize: CGSize(width: 393, height: 852))
        #expect(abs(k - 1.0) < 1e-6)
        #expect(style.particleCount == 89)
        #expect(abs(style.duration - 3.93) < 1e-6)
        #expect(style.palette.ahead == SIMD3<Double>(0xD6, 0xE9, 0xFF))
        #expect(style.palette.behind == SIMD3<Double>(0x0B, 0x3F, 0xB8))

        let particles = LiquidGlassWaveModel.makeParticles(style: style)
        #expect(particles.count == 89)

        let src = CGRect(x: 20, y: 760, width: 353, height: 54)
        let front = LiquidGlassWaveModel.waveFront(progress: 0.25, source: src, width: 393, height: 852, style: style)
        #expect(front.launched)
        #expect(front.radius > 27.0)
        let visibleParticles = particles.filter {
            LiquidGlassWaveModel.particleAt($0, front: front, source: src, style: style).a > 0.01
        }
        #expect(!visibleParticles.isEmpty)
    }

    @MainActor
    @Test func returnToSettingsPreservingErrorKeepsFailureMessageForSettingsAlert() async {
        let suiteName = "StartTransitionFailurePreservationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let origin = Coordinate(latitude: 31.223, longitude: 121.445)
        let model = PlannerModel(
            planner: RoutePlanner(routing: FailingRouteProvider()),
            preferences: defaults,
            locationState: .precise(origin)
        )
        model.choose(Place(id: "dest", name: "静安寺", subtitle: "", coordinate: Coordinate(latitude: 31.23, longitude: 121.45)))
        #expect(model.page == .settings)

        model.confirmSettings()
        await model.planning?.value
        #expect(model.page == .failed)
        #expect(model.errorMessage != nil)

        model.returnToSettingsPreservingError()
        #expect(model.page == .settings)
        #expect(model.errorMessage != nil)
    }

    @Test func buttonGatherSampleOffsetPullsButtonInwardWithRadialLensAndReleases() {
        let viewport = CGSize(width: 393, height: 852)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

        var t = StartTransition(reduceMotion: false, startedAt: start)
        t.routeReady(at: at(0.4))
        t.navigationPresented(at: at(1.68))

        // 起点静息无偏移
        let idleEnd = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: t.frame(at: start).gather,
            viewportSize: viewport
        )
        #expect(idleEnd == .zero)

        // 1.5s hold (gather = 1.35)：按钮左右两端与上下中腰均明显向内吸入（正采样偏移对应画面向中心收缩）
        let holdGather = t.frame(at: at(1.5)).gather
        let holdRight = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: holdGather,
            viewportSize: viewport
        )
        let holdLeft = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: -176.5, y: 0),
            gather: holdGather,
            viewportSize: viewport
        )
        #expect(holdRight.dx > 25.0)
        #expect(abs(holdRight.dx + holdLeft.dx) < 1e-6)

        // 径向透镜特性：中心腰部（x = 0, y = 27）的纵向内吸比例高于外侧端帽（x = 150, y = 27）
        let holdCenterWaist = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 0, y: 27),
            gather: holdGather,
            viewportSize: viewport
        )
        let holdCapWaist = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 150, y: 27),
            gather: holdGather,
            viewportSize: viewport
        )
        #expect(holdCenterWaist.dy > holdCapWaist.dy)

        // 1.675s strike (gather = 1.8)：深吸阶段内聚幅度进一步加大
        let strikeGather = t.frame(at: at(1.6751)).gather
        let strikeRight = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: strikeGather,
            viewportSize: viewport
        )
        #expect(strikeRight.dx > holdRight.dx)

        // 起波 240ms letGo 结束后归零
        let settledWaveGather = t.frame(at: at(1.68 + 0.25)).gather
        let releasedEnd = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: settledWaveGather,
            viewportSize: viewport
        )
        #expect(releasedEnd == .zero)
    }
}

private struct FailingRouteProvider: RouteProvider {
    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        throw AppError.noRoute
    }
}
