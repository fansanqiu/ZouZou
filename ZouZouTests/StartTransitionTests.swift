import Foundation
import Testing
@testable import ZouZou

struct StartTransitionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func ripple() -> StartTransition {
        StartTransition(style: .ripple, reduceMotion: false, startedAt: start)
    }

    private func frame(_ transition: StartTransition, _ seconds: TimeInterval, mounted: Bool = true) -> StartTransition.WaveFrame {
        transition.waveFrame(at: at(seconds), navigationMounted: mounted)
    }

    @Test func fastRouteStrikesAfterPanelSettlesAndSweeps() throws {
        var transition = ripple()
        transition.routeReady(at: at(0.02))
        let mount = try #require(transition.navigationStart)
        #expect(!transition.shouldMountNavigation(at: at(mount - 0.01)))
        #expect(transition.shouldMountNavigation(at: at(mount)))
        #expect(frame(transition, 0).gather == 0)
        #expect(frame(transition, 0.1).gather > 0.08)
        transition.navigationPresented(at: at(0.20))
        let sweep = try #require(transition.waveStartElapsed)
        let end = try #require(transition.enterAt)
        #expect(abs(sweep - 0.20 - StartTransition.waveStrikeSeconds) < 0.000_001)
        #expect(transition.phase(at: at(0.3)) == .waiting)
        #expect(frame(transition, 0.3).gather > frame(transition, 0.2).gather)
        #expect(frame(transition, 0.3).travel == 0)
        #expect(transition.phase(at: at(sweep)) == .sweeping)
        #expect(frame(transition, sweep) == .init(gather: 1, travel: 0))
        #expect(!transition.entersNavigation(at: at(end - 0.01)))
        #expect(transition.entersNavigation(at: at(end)))
        #expect(frame(transition, end) == .init(gather: 0, travel: 1))
        #expect(frame(transition, end + 1) == .init(gather: 0, travel: 1))
    }

    @Test func slowGatherContinuesUntilPanelReadiness() throws {
        var transition = ripple()
        var previous = frame(transition, 0).gather
        for step in 1...250 {
            let current = frame(transition, Double(step) / 100).gather
            #expect(current > previous)
            #expect(current < 0.67)
            #expect(frame(transition, Double(step) / 100).travel == 0)
            previous = current
        }
        transition.routeReady(at: at(1))
        #expect(transition.navigationStart == 1)
        #expect(frame(transition, 1.3).gather > frame(transition, 1).gather)
        #expect(frame(transition, 1.3).travel == 0)
        transition.navigationPresented(at: at(1.34))
        let sweep = try #require(transition.waveStartElapsed)
        #expect(transition.phase(at: at(1.4)) == .waiting)
        #expect(frame(transition, 1.4).gather > frame(transition, 1.34).gather)
        #expect(transition.phase(at: at(sweep)) == .sweeping)
    }

    @Test func strikeAndSweepAreContinuousAndTravelIsMildlyFrontLoaded() throws {
        var transition = ripple()
        transition.routeReady(at: at(0.3))
        let beforeReady = frame(transition, 0.6).gather
        transition.navigationPresented(at: at(0.6))
        let sweep = try #require(transition.waveStartElapsed)
        #expect(abs(frame(transition, 0.6).gather - beforeReady) < 0.000_001)
        #expect(abs(frame(transition, 0.6 + 0.00001).gather - beforeReady) < 0.001)
        #expect(abs(frame(transition, sweep - 0.00001).gather - frame(transition, sweep).gather) < 0.001)
        #expect(frame(transition, sweep - 0.00001).travel == 0)
        #expect(frame(transition, sweep + 0.00001).travel < 0.001)
        let third = frame(transition, sweep + StartTransition.waveTravelSeconds / 3)
        #expect(third.travel > 0.40 && third.travel < 0.50)
        #expect(third.gather > 0 && third.gather < 0.2)
        #expect(frame(transition, sweep + StartTransition.waveReleaseSeconds).gather == 0)
        #expect(frame(transition, sweep + StartTransition.waveTravelSeconds - 0.01).travel < 1)
    }

    @Test func neverOpensWithoutMountedAndSettledNavigation() throws {
        var transition = ripple()
        transition.routeReady(at: at(0.02))
        transition.navigationPresented(at: at(0.01))
        #expect(transition.waveStartElapsed == nil)
        #expect(frame(transition, 0.5, mounted: true).travel == 0)
        let deadline = try #require(transition.navigationPresentationDeadline)
        transition.navigationPresented(at: at(deadline))
        #expect(transition.waveStartElapsed == nil)
        #expect(transition.entersNavigation(at: at(deadline)))
        #expect(frame(transition, deadline + 1).travel == 0)

        var settled = ripple()
        settled.routeReady(at: at(0.1))
        let settledDeadline = try #require(settled.navigationPresentationDeadline)
        settled.navigationPresented(at: at(settledDeadline - 0.01))
        let sweep = try #require(settled.waveStartElapsed)
        #expect(settled.phase(at: at(settledDeadline)) == .waiting)
        #expect(frame(settled, sweep + 0.1, mounted: false).travel == 0)
        #expect(frame(settled, sweep + 2, mounted: false).travel == 0)
    }

    @Test func readinessAtDeadlineFallsBackAndJustBeforeKeepsEntireWave() throws {
        var early = ripple()
        early.routeReady(at: at(2.49))
        early.navigationPresented(at: at(2.82))
        let sweep = try #require(early.waveStartElapsed)
        let end = try #require(early.enterAt)
        #expect(early.phase(at: at(2.5)) == .waiting)
        #expect(early.phase(at: at(sweep)) == .sweeping)
        #expect(early.phase(at: at(end - 0.01)) == .sweeping)
        #expect(early.entersNavigation(at: at(end)))
        for late in [2.5, 4.0] {
            var transition = ripple()
            #expect(transition.phase(at: at(2.5)) == .fallback)
            transition.routeReady(at: at(late))
            #expect(transition.navigationStart == nil)
            #expect(transition.waveStartElapsed == nil)
            #expect(frame(transition, late).travel == 0)
            #expect(transition.entersNavigation(at: at(late)))
        }
    }

    @Test func earliestReadinessAndCancellationArePreserved() {
        var transition = ripple()
        transition.routeReady(at: at(3))
        transition.routeReady(at: at(2))
        transition.routeReady(at: at(2.25))
        #expect(transition.routeReadyAt == at(2))
        #expect(transition.navigationStart == 2)
        transition.cancel()
        #expect(transition.phase(at: at(3)) == .cancelled)
        #expect(!transition.coversScreen(at: at(3)))
        #expect(!transition.shouldMountNavigation(at: at(3)))
        #expect(frame(transition, 3) == .init(gather: 0, travel: 0))
        #expect(!transition.entersNavigation(at: at(3)))

        var cancelled = ripple()
        cancelled.cancel()
        cancelled.routeReady(at: at(0.4))
        #expect(cancelled.routeReadyAt == nil)
    }

    @Test func fadeAndLiquidKeepTheirTiming() {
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
                #expect(frame(slow, 1) == .init(gather: 0, travel: 0))
            }
        }
        var liquid = StartTransition(style: .liquid, reduceMotion: false, startedAt: start)
        liquid.routeReady(at: at(0.3))
        #expect(liquid.phase(at: at(0.5)) == .opening)
        #expect(liquid.phase(at: at(0.8)) == .waiting)
        #expect(!liquid.entersNavigation(at: at(1.19)))
        #expect(liquid.entersNavigation(at: at(1.2)))
        #expect(liquid.waveStartElapsed == nil)
    }

    @Test func screenCoverageRespectsOpeningAndMounting() {
        for style in StartTransitionStyle.allCases {
            let transition = StartTransition(style: style, reduceMotion: false, startedAt: start)
            #expect(!transition.coversScreen(at: at(0)))
            #expect(!transition.coversScreen(at: at(transition.openingSeconds - 0.01)))
            #expect(transition.coversScreen(at: at(transition.openingSeconds)))
        }
        var fast = ripple()
        fast.routeReady(at: at(0.01))
        #expect(fast.coversScreen(at: at(StartTransition.waveAnticipationSeconds - StartTransition.wavePreparationSeconds)))
    }
}
