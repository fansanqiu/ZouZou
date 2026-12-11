import Foundation
import Testing
@testable import ZouZou

struct StartTransitionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let anticipation = StartTransition.waveAnticipationSeconds
    private let travel = StartTransition.waveTravelSeconds
    private let preparation = StartTransition.wavePreparationSeconds

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func ripple() -> StartTransition {
        StartTransition(style: .ripple, reduceMotion: false, startedAt: start)
    }

    @Test func aFastRouteMountsUnderThePullAndSweepsAfterTheMinimum() throws {
        var transition = ripple()
        transition.routeReady(at: at(0.02))
        transition.navigationPresented(at: at(0.20))
        let mount = try #require(transition.navigationStart)
        let sweep = try #require(transition.waveStartElapsed)
        let end = try #require(transition.enterAt)

        #expect(anticipation == 0.26)
        #expect(sweep == anticipation)
        #expect(abs(sweep - mount - preparation) < 0.000_001)
        #expect(!transition.shouldMountNavigation(at: at(mount - 0.01)))
        #expect(transition.shouldMountNavigation(at: at(mount)))
        #expect(transition.phase(at: at(mount)) == .opening)
        #expect(transition.waveElapsed(at: at(0)) == 0)
        #expect(abs(transition.waveElapsed(at: at(0.05)) - 0.05) < 0.000_001)
        #expect(transition.phase(at: at(sweep - 0.01)) == .opening)
        #expect(transition.phase(at: at(sweep)) == .sweeping)
        #expect(transition.waveElapsed(at: at(sweep)) == anticipation)
        #expect(!transition.entersNavigation(at: at(end - 0.01)))
        #expect(transition.entersNavigation(at: at(end)))
        #expect(transition.waveElapsed(at: at(end)) == anticipation + travel)
        #expect(transition.waveElapsed(at: at(end + 2)) == anticipation + travel)
    }

    @Test func aSlowRouteHoldsThePullWhileWaitingAndDuringNavigationPreparation() throws {
        var transition = ripple()
        #expect(transition.phase(at: at(anticipation)) == .waiting)
        #expect(transition.waveElapsed(at: at(anticipation)) == anticipation)
        #expect(transition.waveElapsed(at: at(0.5)) == anticipation)
        #expect(transition.waveElapsed(at: at(0.9)) == anticipation)
        #expect(transition.navigationStart == nil)
        #expect(transition.waveStartElapsed == nil)

        transition.routeReady(at: at(1))
        transition.navigationPresented(at: at(1.34))
        let sweep = try #require(transition.waveStartElapsed)
        #expect(transition.navigationStart == 1)
        #expect(!transition.shouldMountNavigation(at: at(0.99)))
        #expect(transition.shouldMountNavigation(at: at(1)))
        #expect(transition.phase(at: at(sweep - 0.01)) == .waiting)
        #expect(transition.waveElapsed(at: at(sweep - 0.01)) == anticipation)
        #expect(transition.phase(at: at(sweep)) == .sweeping)
        #expect(transition.waveElapsed(at: at(sweep)) == anticipation)
        let halfway = transition.waveElapsed(at: at(sweep + travel / 2))
        #expect(abs(halfway - (anticipation + travel / 2)) < 0.000_001)
        #expect(transition.entersNavigation(at: at(sweep + travel)))
    }

    @Test func readinessJustBeforeTimeoutKeepsPreparationAndTheEntireWave() throws {
        var transition = ripple()
        transition.routeReady(at: at(2.49))
        transition.navigationPresented(at: at(2.82))
        let sweep = try #require(transition.waveStartElapsed)
        let end = try #require(transition.enterAt)

        #expect(transition.shouldMountNavigation(at: at(2.49)))
        #expect(transition.phase(at: at(2.5)) == .waiting)
        #expect(transition.phase(at: at(sweep)) == .sweeping)
        #expect(transition.phase(at: at(end - 0.01)) == .sweeping)
        #expect(transition.entersNavigation(at: at(end)))
    }

    @Test func readinessAtOrAfterTimeoutNeverStartsAWave() {
        for late in [2.5, 4.0] {
            var transition = ripple()
            #expect(transition.phase(at: at(2.49)) == .waiting)
            #expect(transition.phase(at: at(2.5)) == .fallback)
            #expect(!transition.entersNavigation(at: at(late)))
            transition.routeReady(at: at(late))

            #expect(transition.navigationStart == nil)
            #expect(transition.waveStartElapsed == nil)
            #expect(!transition.shouldMountNavigation(at: at(late)))
            #expect(transition.waveElapsed(at: at(late)) == anticipation)
            #expect(transition.entersNavigation(at: at(late)))
        }
    }

    @Test func theEarliestRecordedReadinessDeterminesEligibilityAndTiming() {
        var transition = ripple()
        transition.routeReady(at: at(3))
        transition.routeReady(at: at(2))
        transition.routeReady(at: at(2.25))
        transition.navigationPresented(at: at(2 + preparation))

        #expect(transition.routeReadyAt == at(2))
        #expect(transition.navigationStart == 2)
        #expect(abs((transition.waveStartElapsed ?? 0) - 2 - preparation) < 0.000_001)
        #expect(transition.phase(at: at(2.5)) == .sweeping)
    }

    @Test func neverRevealsAnUnsettledOrLateNavigationSheet() throws {
        var transition = ripple()
        transition.routeReady(at: at(0.02))
        transition.navigationPresented(at: at(0.01))
        #expect(transition.waveStartElapsed == nil)
        #expect(transition.phase(at: at(0.38)) == .waiting)
        #expect(transition.waveElapsed(at: at(0.38)) == anticipation)
        let deadline = try #require(transition.navigationPresentationDeadline)
        transition.navigationPresented(at: at(deadline + 0.1))
        #expect(transition.waveStartElapsed == nil)
        #expect(transition.entersNavigation(at: at(deadline)))
    }

    @Test func reducedMotionAndUnstableCaptureUseTheSameFadeWithoutAWave() {
        for style in StartTransitionStyle.allCases {
            for reduceMotion in [true, false] {
                var quick = StartTransition(style: style, reduceMotion: reduceMotion, startedAt: start,
                                            captureIsStable: reduceMotion)
                var slow = quick
                quick.routeReady(at: at(0.05))
                slow.routeReady(at: at(1))

                #expect(quick.usesFade)
                #expect(quick.phase(at: at(0.19)) == .opening)
                #expect(quick.entersNavigation(at: at(0.2)))
                #expect(slow.phase(at: at(0.2)) == .waiting)
                #expect(slow.entersNavigation(at: at(1)))
                #expect(slow.navigationStart == nil)
                #expect(slow.waveStartElapsed == nil)
                #expect(slow.waveElapsed(at: at(1)) == 0)
            }
        }
    }

    @Test func cancelledOrFailedTransitionNeverEntersOrSweeps() {
        var waiting = ripple()
        waiting.cancel()
        waiting.routeReady(at: at(0.4))
        #expect(waiting.routeReadyAt == nil)
        #expect(waiting.phase(at: at(0.5)) == .cancelled)
        #expect(!waiting.entersNavigation(at: at(3)))

        var ready = ripple()
        ready.routeReady(at: at(0.2))
        ready.cancel()
        #expect(ready.phase(at: at(0.5)) == .cancelled)
        #expect(!ready.coversScreen(at: at(1)))
        #expect(!ready.shouldMountNavigation(at: at(1)))
        #expect(ready.waveStartElapsed == nil)
        #expect(ready.waveElapsed(at: at(1)) == 0)
        #expect(!ready.entersNavigation(at: at(3)))
    }

    @Test func liquidKeepsItsExistingOpeningAndMinimumDuration() {
        var transition = StartTransition(style: .liquid, reduceMotion: false, startedAt: start)
        transition.routeReady(at: at(0.3))
        #expect(transition.phase(at: at(0.5)) == .opening)
        #expect(transition.phase(at: at(0.8)) == .waiting)
        #expect(!transition.entersNavigation(at: at(1.19)))
        #expect(transition.entersNavigation(at: at(1.2)))
        #expect(transition.waveStartElapsed == nil)
    }

    @Test func theOldScreenMayBeTornDownAfterOpeningOrUnderTheSnapshotWhenMounting() {
        for style in StartTransitionStyle.allCases {
            let transition = StartTransition(style: style, reduceMotion: false, startedAt: start)
            #expect(!transition.coversScreen(at: at(0)))
            #expect(!transition.coversScreen(at: at(transition.openingSeconds - 0.01)))
            #expect(transition.coversScreen(at: at(transition.openingSeconds)))
        }
        var fast = ripple()
        fast.routeReady(at: at(0.01))
        #expect(fast.coversScreen(at: at(anticipation - preparation)))
    }
}
