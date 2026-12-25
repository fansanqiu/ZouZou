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

        // 1.5s 满：单段连续聚拢直接到位（hold == strike == 1.55，无二次突缩），立即通知无动画挂载底层导航。
        #expect(transition.shouldMountNavigation(at: at(1.5)))
        #expect(transition.snapDurationSeconds == 0)
        #expect(transition.phase(at: at(1.5)) == .awaitingNavigation)

        // 底层导航无动画挂载就位（~32ms）：立即无缝起波。
        transition.navigationPresented(at: at(1.53))
        #expect(transition.phase(at: at(1.5301)) == .runningWave)

        // +0.0001s 避开 Date(timeIntervalSince1970: 1.8e9) 的浮点尾数量化误差。
        let waveStartFrame = transition.frame(at: at(1.5301))
        #expect(waveStartFrame.mode == .wave)
        #expect(waveStartFrame.triggersButtonPulse)
        // 起波首帧的旧屏聚拢值与聚拢终点 1.55 连续衔接，随后在 0.24s 内松开。
        #expect(abs(waveStartFrame.gather - StartTransition.strikeStrength) < 2e-3)
        #expect(transition.frame(at: at(1.5301 + 0.25)).gather == 0)

        // 波浪走完（3.93s）后进入 entering 撤掉覆盖层。
        let end = 1.53 + StartTransition.waveDurationSeconds
        #expect(transition.phase(at: at(end - 0.02)) == .runningWave)
        #expect(transition.phase(at: at(end + 0.01)) == .entering)
    }

    @Test func slowRouteHoldsGatherBeyondOneAndAHalfSecondsUntilRouteArrives() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)

        // 超过 2.5s 也不退回旧算路卡片，继续保持单段聚拢终点等待路线返回。
        #expect(transition.phase(at: at(2.8)) == .waiting)
        let held = transition.frame(at: at(2.8))
        #expect(held.mode == .gather)
        #expect(abs(held.gather - StartTransition.holdStrength) < 1e-6)
        #expect(!transition.shouldMountNavigation(at: at(2.8)))

        // 3.2s 路线到达：不产生二次突缩，立即通知挂载导航并起波。
        transition.routeReady(at: at(3.2))
        #expect(transition.shouldMountNavigation(at: at(3.21)))
        transition.navigationPresented(at: at(3.23))
        #expect(transition.phase(at: at(3.24)) == .runningWave)
    }

    @Test func awaitingNavigationCapsWaitAndStartsWaveEvenWithoutSheetCallback() {
        var transition = StartTransition(reduceMotion: false, captureAvailable: true, startedAt: start)
        transition.routeReady(at: at(0.4))

        // 1.5s 聚拢到位但尚未收到 navigationPresented：进入 awaitingNavigation 平滑保持聚拢终点。
        #expect(transition.phase(at: at(1.52)) == .awaitingNavigation)
        #expect(abs(transition.frame(at: at(1.52)).gather - StartTransition.strikeStrength) < 1e-6)

        // 超过 navigationMountCapSeconds (0.5s) 后自动起波兜底，绝不无限卡住。
        let cappedStart = 1.5 + StartTransition.navigationMountCapSeconds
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

    @Test func colorfulWaveModelMatchesDistortionWavesDefaultsAndParticleCount() {
        let (style, k) = LiquidGlassWaveModel.Style.colorfulCenter(viewportSize: CGSize(width: 393, height: 852))
        #expect(abs(k - 1.0) < 1e-6)
        #expect(style.particleCount == 64)
        #expect(abs(style.duration - 3.93) < 1e-6)
        #expect(style.palette.ahead == SIMD3<Double>(255, 122, 182))
        #expect(style.palette.behind == SIMD3<Double>(90, 190, 255))
        #expect(abs(style.gatherDuration - StartTransition.gatherSeconds) < 1e-9)

        let particles = LiquidGlassWaveModel.makeParticles(style: style)
        #expect(particles.count == 64)

        let src = CGRect(x: 20, y: 760, width: 353, height: 54)
        let front = LiquidGlassWaveModel.waveFront(
            progress: 0.25,
            source: src,
            width: 393,
            height: 852,
            style: style,
            timeOffset: style.gatherDuration
        )
        #expect(front.launched)
        #expect(front.radius > 27.0)
        #expect(front.time > style.gatherDuration)
        let visibleParticles = particles.filter {
            LiquidGlassWaveModel.particleAt($0, front: front, source: src, style: style).a > 0.01
        }
        #expect(!visibleParticles.isEmpty)
    }

    @Test func lightAppearanceUsesLightPaletteAndSofterMetrics() {
        let (dark, _) = LiquidGlassWaveModel.Style.colorfulCenter(viewportSize: CGSize(width: 393, height: 852))
        let (light, _) = LiquidGlassWaveModel.Style.colorfulCenter(
            viewportSize: CGSize(width: 393, height: 852),
            isLight: true
        )
        #expect(light.palette == .lightColorful)
        #expect(abs(light.strength - dark.strength * 0.6) < 1e-9)
        #expect(abs(light.rimStrength - dark.rimStrength * 0.6) < 1e-9)
        #expect(abs(light.hairlineOpacity - dark.hairlineOpacity * 0.6) < 1e-9)
        #expect(abs(light.gatherGlow - dark.gatherGlow * 0.6) < 1e-9)
        #expect(abs(light.blur - dark.blur * 0.35) < 1e-9)
        #expect(abs(light.blurBehind - dark.blurBehind * 0.5) < 1e-9)
        #expect(abs(light.duration - 3.93) < 1e-6)
    }

    @Test func gatherFrontPullsInhalesColorAndGathersDotsIntoTheSource() {
        let (style, _) = LiquidGlassWaveModel.Style.colorfulCenter(viewportSize: CGSize(width: 393, height: 852))
        let src = CGRect(x: 20, y: 760, width: 353, height: 54)
        let startRadius = min(src.width, src.height) * 0.5

        let start = LiquidGlassWaveModel.gatherFront(
            progress: 0,
            source: src,
            width: 393,
            height: 852,
            style: style
        )
        #expect(start.gravity == 0)
        #expect(start.glow == 0)
        #expect(start.rim == 0)
        #expect(start.energy == 0)
        #expect(abs(start.radius - (startRadius + style.inhale)) < 1e-9)
        #expect(!start.launched)

        let mid = LiquidGlassWaveModel.gatherFront(
            progress: 0.35,
            source: src,
            width: 393,
            height: 852,
            style: style
        )
        #expect(mid.radius < start.radius && mid.radius > startRadius)
        #expect(mid.gravity > 0 && mid.gravity < style.pull)
        #expect(mid.glow > 0)
        #expect(mid.time > 0 && mid.time < style.gatherDuration)

        let end = LiquidGlassWaveModel.gatherFront(
            progress: 1,
            source: src,
            width: 393,
            height: 852,
            style: style
        )
        #expect(abs(end.radius - startRadius) < 1e-9)
        #expect(abs(end.gravity - style.pull) < 1e-9)
        #expect(abs(end.glow - min(0.5 * style.gatherGlow, 1)) < 1e-9)

        // 起波首帧与聚拢终点连续：引力、光晕与动画时间不跳变。
        let waveStart = LiquidGlassWaveModel.waveFront(
            progress: 0.001,
            source: src,
            width: 393,
            height: 852,
            style: style,
            timeOffset: style.gatherDuration
        )
        #expect(abs(waveStart.gravity - end.gravity) < 0.1)
        #expect(abs(waveStart.glow - end.glow) < 0.01)
        #expect(abs(waveStart.time - end.time) < 0.01)

        let particles = LiquidGlassWaveModel.makeParticles(style: style)
        let visibleMid = particles.filter {
            LiquidGlassWaveModel.particleAt($0, front: mid, source: src, style: style).a > 0.01
        }
        #expect(!visibleMid.isEmpty)
        let visibleEnd = particles.filter {
            LiquidGlassWaveModel.particleAt($0, front: end, source: src, style: style).a > 0.01
        }
        #expect(visibleEnd.isEmpty)
    }

    @Test func screenCornerRadiusUsesReportedValueWithSafeFallbackAndClamp() {
        #expect(TransitionScreenCornerRadius.resolve(
            reported: 62,
            viewport: CGSize(width: 402, height: 874),
            bottomSafeArea: 34
        ) == 62)
        #expect(TransitionScreenCornerRadius.resolve(
            reported: 80,
            viewport: CGSize(width: 120, height: 120),
            bottomSafeArea: 0
        ) == 60)
        #expect(TransitionScreenCornerRadius.resolve(
            reported: nil,
            viewport: CGSize(width: 402, height: 874),
            bottomSafeArea: 34
        ) == 55)
        #expect(TransitionScreenCornerRadius.resolve(
            reported: nil,
            viewport: CGSize(width: 375, height: 667),
            bottomSafeArea: 0
        ) == 0)
        #expect(TransitionScreenCornerRadius.resolve(
            reported: 0,
            viewport: CGSize(width: 402, height: 874),
            bottomSafeArea: 34
        ) == 55)
    }

    @Test func focusPointMovesGatherAndWaveOriginInsideTheSourceButton() {
        let (style, _) = LiquidGlassWaveModel.Style.colorfulCenter(viewportSize: CGSize(width: 393, height: 852))
        let src = CGRect(x: 20, y: 760, width: 353, height: 54)
        let focus = CGPoint(x: 60, y: 770)
        let center = CGPoint(x: src.midX, y: src.midY)

        let centerGather = LiquidGlassWaveModel.gatherFront(progress: 0.5, source: src, width: 393, height: 852, style: style)
        let focusGather = LiquidGlassWaveModel.gatherFront(
            progress: 0.5, source: src, width: 393, height: 852, style: style, focus: focus
        )
        #expect(centerGather.ox == Double(center.x) && centerGather.oy == Double(center.y))
        #expect(focusGather.ox == Double(focus.x) && focusGather.oy == Double(focus.y))
        #expect(focusGather.radius == centerGather.radius)
        #expect(focusGather.gravity == centerGather.gravity)

        let centerWave = LiquidGlassWaveModel.waveFront(progress: 0.2, source: src, width: 393, height: 852, style: style)
        let focusWave = LiquidGlassWaveModel.waveFront(
            progress: 0.2, source: src, width: 393, height: 852, style: style, focus: focus
        )
        #expect(centerWave.ox == Double(center.x) && centerWave.oy == Double(center.y))
        #expect(focusWave.ox == Double(focus.x) && focusWave.oy == Double(focus.y))
        // 焦点偏左后离右下角更远，覆盖全屏所需半径相应增大。
        #expect(focusWave.radius > centerWave.radius)

        // 粒子围绕同一个原点发射：相对位移保持一致，只整体平移。
        let particle = LiquidGlassWaveModel.makeParticles(style: style)[0]
        let centerSpot = LiquidGlassWaveModel.particleAt(particle, front: centerGather, source: src, style: style)
        let focusSpot = LiquidGlassWaveModel.particleAt(particle, front: focusGather, source: src, style: style)
        #expect(abs((focusSpot.x - Double(focus.x)) - (centerSpot.x - Double(center.x))) < 1e-9)
        #expect(abs((focusSpot.y - Double(focus.y)) - (centerSpot.y - Double(center.y))) < 1e-9)
    }

    @MainActor
    @Test func sweepPressTrackerTakesLatestLocationOnce() {
        let tracker = SweepPressLocationTracker()
        #expect(tracker.take() == nil)
        tracker.record(CGPoint(x: 12, y: 34))
        #expect(tracker.take() == CGPoint(x: 12, y: 34))
        #expect(tracker.take() == nil)
    }

    @Test func clampedFocusStaysInsideSourceAndFallsBackWhenNil() {
        let src = CGRect(x: 20, y: 760, width: 353, height: 54)
        #expect(LiquidGlassWaveModel.clampedFocus(nil, in: src) == nil)
        #expect(LiquidGlassWaveModel.clampedFocus(CGPoint(x: -10, y: 900), in: src) == CGPoint(x: 20, y: 814))
        #expect(LiquidGlassWaveModel.clampedFocus(CGPoint(x: 100, y: 780), in: src) == CGPoint(x: 100, y: 780))
        #expect(LiquidGlassWaveModel.clampedFocus(CGPoint(x: 500, y: 700), in: src) == CGPoint(x: 373, y: 760))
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
        t.navigationPresented(at: at(1.53))

        // 起点静息无偏移
        let idleEnd = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: t.frame(at: start).gather,
            viewportSize: viewport
        )
        #expect(idleEnd == .zero)

        // 中段 (0.75s) -> 终点 (1.5s)：单段连续平滑内吸，左右两端与上下中腰明显向内收缩
        let midGather = t.frame(at: at(0.75)).gather
        let midRight = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: midGather,
            viewportSize: viewport
        )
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
        #expect(midRight.dx > 12.0)
        #expect(holdRight.dx > midRight.dx)
        #expect(holdRight.dx > 30.0)
        #expect(abs(holdRight.dx + holdLeft.dx) < 1e-6)

        // 径向透镜特性：中心腰部（x = 0, y = 27）的纵向内吸幅度高于外侧端帽（x = 150, y = 27）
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

        // 起波 240ms letGo 结束后归零
        let settledWaveGather = t.frame(at: at(1.53 + 0.25)).gather
        let releasedEnd = StartTransition.buttonGatherSampleOffset(
            at: CGPoint(x: 176.5, y: 0),
            gather: settledWaveGather,
            viewportSize: viewport
        )
        #expect(releasedEnd == .zero)
    }

    @Test func gatherCurveHasNoDiscontinuousLateContractionOrVelocitySpike() {
        var fast = StartTransition(reduceMotion: false, startedAt: start)
        fast.routeReady(at: at(0.35))
        fast.navigationPresented(at: at(1.53))

        let dt = 1.0 / 120.0
        var prevGather = 0.0
        var prevVel = 0.0
        var step = 1
        while Double(step) * dt <= 1.525 {
            let time = Double(step) * dt
            let g = fast.frame(at: at(time)).gather
            let vel = (g - prevGather) / dt
            // 全程单调不回退
            #expect(g >= prevGather - 1e-9)
            // 后半程（0.76s .. 起波前）速度只能平滑衰减到 0，绝不允许在尾段再次突然加速收缩
            if time >= 0.76 {
                #expect(vel <= prevVel + 1e-4)
            }
            prevGather = g
            prevVel = vel
            step += 1
        }

        // 慢算路（> 1.5s）在路线返回后同样绝不出现二次突缩跳变
        var slow = StartTransition(reduceMotion: false, startedAt: start)
        slow.routeReady(at: at(2.1))
        slow.navigationPresented(at: at(2.13))
        let gBeforeReady = slow.frame(at: at(2.09)).gather
        let gAfterReady = slow.frame(at: at(2.12)).gather
        #expect(abs(gAfterReady - gBeforeReady) < 1e-6)
    }

    // MARK: - Reusable LiquidGlassSweep Encapsulation (Standard Native Buttons vs Hero Button)

    @MainActor
    @Test func reusableSweepStandardModePreservesNativeButtonInSnapshotAndAvoidsWaveCenterHole() {
        let standard = LiquidGlassSweepOverlayOptions.standard
        #expect(!standard.erasesSourceFromSnapshot)
        #expect(!standard.holdsSourceClearOfWave)
        #expect(standard.reducedMotionTitle == nil)

        let driver = LiquidGlassButtonDriver()
        let hero = LiquidGlassSweepOverlayOptions.heroActionButton(
            driver: driver,
            cancelAnchorID: LiquidGlassSweepID.settingsBackCancel
        )
        #expect(hero.erasesSourceFromSnapshot)
        #expect(hero.holdsSourceClearOfWave)
        #expect(hero.reducedMotionTitle == "规划中")

        let (style, _) = LiquidGlassWaveModel.Style.colorfulCenter(viewportSize: CGSize(width: 393, height: 852))
        let refreshRect = CGRect(x: 16, y: 710, width: 361, height: 44)
        let standardFront = LiquidGlassWaveModel.waveFront(
            progress: 0.08,
            source: refreshRect,
            width: 393,
            height: 852,
            style: style,
            holdSourceClear: standard.holdsSourceClearOfWave
        )
        let heroFront = LiquidGlassWaveModel.waveFront(
            progress: 0.08,
            source: refreshRect,
            width: 393,
            height: 852,
            style: style,
            holdSourceClear: hero.holdsSourceClearOfWave
        )
        // 原生毛玻璃按钮（如「换一条」）无独立不透明顶层胶囊遮盖，hold 必须为 0，确保彩色波浪从按钮中心完整涌出无空洞。
        #expect(standardFront.hold == 0.0)
        #expect(heroFront.hold == 22.0)
    }

    @MainActor
    @Test func reusableSweepCoordinatorExecutesInPlaceWorkCleanlyWhenNoWindowSurfaceAttached() async {
        let coordinator = LiquidGlassSweepCoordinator()
        var completions: [LiquidGlassSweepCompletion] = []

        await withCheckedContinuation { continuation in
            coordinator.trigger(
                from: LiquidGlassSweepID.navigationRefresh,
                onComplete: { reason in
                    completions.append(reason)
                    continuation.resume()
                },
                work: { .reveal }
            )
        }
        #expect(completions == [.revealed])
        #expect(!coordinator.isRunning)

        await withCheckedContinuation { continuation in
            coordinator.trigger(
                from: LiquidGlassSweepID.custom("any.button"),
                onComplete: { reason in
                    completions.append(reason)
                    continuation.resume()
                },
                work: { .release }
            )
        }
        #expect(completions == [.revealed, .released])
        #expect(!coordinator.isRunning)
    }
}

private struct FailingRouteProvider: RouteProvider {
    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        throw AppError.noRoute
    }
}
