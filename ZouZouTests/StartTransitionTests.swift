import Foundation
import Testing
@testable import ZouZou

/// 点「开始」到进导航的过场：只断言阶段与「该不该进导航」，时间全部由测试给出。
struct StartTransitionTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    @Test func rippleWaitsForItsShortestRunWhenTheRouteIsAlreadyReady() {
        var transition = StartTransition(style: .ripple, reduceMotion: false, startedAt: start)
        transition.routeReady(at: at(0.2))

        // 波浪开场 0.67 秒：路线就算马上回来也要等波浪盖满才开始生长（追加六）。
        #expect(transition.phase(at: at(0.1)) == .opening)
        #expect(transition.phase(at: at(1.0)) == .growing)
        #expect(!transition.entersNavigation(at: at(1.45)))
        #expect(transition.entersNavigation(at: at(1.49)))
    }

    @Test func rippleHoldsTheDarkSceneUntilTheRouteArrivesThenGrowsIt() {
        var transition = StartTransition(style: .ripple, reduceMotion: false, startedAt: start)

        #expect(transition.phase(at: at(1.0)) == .waiting)
        #expect(!transition.entersNavigation(at: at(1.5)))

        transition.routeReady(at: at(1.0))
        #expect(transition.phase(at: at(1.5)) == .growing)
        #expect(!transition.entersNavigation(at: at(1.79)))
        #expect(transition.entersNavigation(at: at(1.81)))
    }

    @Test func rippleCutsStraightToNavigationAtTwoAndAHalfSeconds() {
        var transition = StartTransition(style: .ripple, reduceMotion: false, startedAt: start)
        transition.routeReady(at: at(2.0))

        #expect(transition.phase(at: at(2.4)) == .growing)
        #expect(transition.entersNavigation(at: at(2.5)))
    }

    @Test func liquidMeltsThenHoldsTheWordsForItsShortestRun() {
        var transition = StartTransition(style: .liquid, reduceMotion: false, startedAt: start)
        transition.routeReady(at: at(0.3))

        #expect(transition.phase(at: at(0.5)) == .opening)
        #expect(transition.phase(at: at(0.8)) == .waiting)
        #expect(!transition.entersNavigation(at: at(1.19)))
        #expect(transition.entersNavigation(at: at(1.21)))
    }

    @Test func liquidCondensesAsSoonAsASlowRouteArrives() {
        var transition = StartTransition(style: .liquid, reduceMotion: false, startedAt: start)
        transition.routeReady(at: at(2.0))

        #expect(transition.phase(at: at(1.99)) == .waiting)
        #expect(transition.entersNavigation(at: at(2.0)))
    }

    @Test func reduceMotionFadesForAFifthOfASecondInBothStyles() {
        for style in StartTransitionStyle.allCases {
            var quick = StartTransition(style: style, reduceMotion: true, startedAt: start)
            quick.routeReady(at: at(0.05))
            #expect(quick.phase(at: at(0.1)) == .opening)
            #expect(quick.entersNavigation(at: at(0.21)))

            var slow = StartTransition(style: style, reduceMotion: true, startedAt: start)
            slow.routeReady(at: at(1.0))
            #expect(slow.phase(at: at(0.9)) == .waiting)
            #expect(slow.entersNavigation(at: at(1.0)))
        }
    }

    @Test func cancelledTransitionNeverEntersNavigation() {
        for style in StartTransitionStyle.allCases {
            var waiting = StartTransition(style: style, reduceMotion: false, startedAt: start)
            waiting.cancel()
            waiting.routeReady(at: at(0.4))
            #expect(waiting.phase(at: at(0.5)) == .cancelled)
            #expect(!waiting.entersNavigation(at: at(3.0)))

            var readyButNotDone = StartTransition(style: style, reduceMotion: false, startedAt: start)
            readyButNotDone.routeReady(at: at(0.2))
            readyButNotDone.cancel()
            #expect(!readyButNotDone.entersNavigation(at: at(3.0)))
        }
    }

    @Test func routeSlowerThanTwoAndAHalfSecondsDropsTheTransitionThenEntersAsSoonAsReady() {
        for style in StartTransitionStyle.allCases {
            var transition = StartTransition(style: style, reduceMotion: false, startedAt: start)

            #expect(transition.phase(at: at(2.49)) == .waiting)
            #expect(transition.phase(at: at(2.5)) == .fallback)
            #expect(!transition.entersNavigation(at: at(4.0)))

            transition.routeReady(at: at(4.0))
            #expect(transition.entersNavigation(at: at(4.0)))
        }
    }
}

/// #72：过场盖住屏幕之前，面板与候选路线都不动；盖住之后才撤。取消后永远不算盖住。
extension StartTransitionTests {
    @Test func theScreenIsNotCoveredTheMomentTheTransitionStarts() {
        for style in StartTransitionStyle.allCases {
            let transition = StartTransition(style: style, reduceMotion: false, startedAt: start)
            // 刚开始那一拍：波纹还没扩满 / 模糊还没成形，面板与候选路线都还在。
            #expect(!transition.coversScreen(at: at(0)))
            #expect(!transition.coversScreen(at: at(transition.openingSeconds - 0.01)))
            // 开场走完（波浪盖满、模糊成形）才算盖住；+0.01 避开 Date 在大数上的量化误差。
            #expect(transition.coversScreen(at: at(transition.openingSeconds + 0.01)))
        }
    }

    @Test func cancelledTransitionNeverCoversTheScreen() {
        for style in StartTransitionStyle.allCases {
            var transition = StartTransition(style: style, reduceMotion: false, startedAt: start)
            transition.cancel()
            #expect(!transition.coversScreen(at: at(0.5)))
            #expect(!transition.coversScreen(at: at(3)))
        }
    }
}
