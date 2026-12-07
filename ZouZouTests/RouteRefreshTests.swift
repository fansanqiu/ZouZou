import Foundation
import Testing
import CoreLocation
@testable import ZouZou

/// 「换一条」（R2）：导航中换路线，避开最近五条候选，新路线起点必须在当前位置 200 米内；
/// 允许的时间用完则改为回起点（终点变成起点，文案「回到起点了」）。
struct RouteRefreshTests {
    private let origin = Coordinate(latitude: 0, longitude: 0)
    private let destinationPoint = Coordinate(latitude: 0, longitude: 0.01)
    private let startedAt = Date(timeIntervalSince1970: 1_700_000_000)

    private var destination: Place {
        Place(id: "destination", name: "终点", subtitle: "", coordinate: destinationPoint)
    }

    private var pace: Pace { Pace(activity: .running, value: 6) }

    // MARK: - 面板

    /// 规则 1：「换一条」只在展开的面板里出现；收起、定时往返、已到达都没有。
    @Test func refreshOnlyAppearsInTheExpandedPanel() {
        #expect(NavigationPanelPolicy.showsRefresh(
            isExpanded: true, isTimedTrip: false, isReturningToStart: false, state: .navigating
        ))
        #expect(NavigationPanelPolicy.showsRefresh(
            isExpanded: true, isTimedTrip: false, isReturningToStart: false, state: .guidingBack
        ))
        #expect(!NavigationPanelPolicy.showsRefresh(
            isExpanded: false, isTimedTrip: false, isReturningToStart: false, state: .navigating
        ))
        #expect(!NavigationPanelPolicy.showsRefresh(
            isExpanded: true, isTimedTrip: true, isReturningToStart: false, state: .navigating
        ))
        #expect(!NavigationPanelPolicy.showsRefresh(
            isExpanded: true, isTimedTrip: false, isReturningToStart: true, state: .navigating
        ))
        #expect(!NavigationPanelPolicy.showsRefresh(
            isExpanded: true, isTimedTrip: false, isReturningToStart: false, state: .arrived
        ))
        #expect(!NavigationPanelPolicy.showsRefresh(
            isExpanded: true, isTimedTrip: false, isReturningToStart: false, state: .idle
        ))
    }

    // MARK: - 200 米起点上限

    /// 规则 3：起点离当前位置 200 米（含）可用，刚过 200 米不可用。
    @Test func rejectsCandidatesStartingMoreThanTwoHundredMetersAway() {
        // 200 米是含在里面的；浮动误差不该把边界判成不可用。
        #expect(RouteRefresh.isStartUsable(distance: 200))
        #expect(RouteRefresh.isStartUsable(distance: 199.9))
        #expect(!RouteRefresh.isStartUsable(distance: 200.0001))

        // point(bearing:distance:) 量出来比给定值长约 0.22 米，所以 199.5 米稳稳在界内，200.5 米稳稳在界外。
        let onBoundary = origin.point(bearingDegrees: 90, distanceMeters: 199.5)
        let justOver = origin.point(bearingDegrees: 90, distanceMeters: 200.5)
        #expect(origin.distance(to: onBoundary) < 200)
        #expect(origin.distance(to: justOver) > 200)

        let boundaryRoute = RouteCandidate(
            distanceMeters: 200, durationSeconds: 120, coordinates: [onBoundary, destinationPoint]
        )
        let overRoute = RouteCandidate(
            distanceMeters: 200, durationSeconds: 120, coordinates: [justOver, destinationPoint]
        )
        let bareRoute = RouteCandidate(distanceMeters: 0, durationSeconds: 0, coordinates: [onBoundary])

        #expect(RouteRefresh.evaluate(boundaryRoute, from: origin, excluding: []) == .usable)
        #expect(RouteRefresh.evaluate(overRoute, from: origin, excluding: []) == .startTooFar)
        #expect(RouteRefresh.evaluate(bareRoute, from: origin, excluding: []) == .startTooFar)
        #expect(RouteRefresh.evaluate(boundaryRoute, from: origin, excluding: [
            RoutePlanner.routeSignature(for: boundaryRoute)
        ]) == .repeated)
    }

    // MARK: - 避开最近五条候选

    /// 规则 2、7：每次「换一条」都避开当前路线加上最多 5 条之前用过的路线（共 6 条）；
    /// 第 7 次时最初的那条已被挤出窗口。起点附近（200 米内）的换路线同样计入。
    @MainActor
    @Test func refreshAvoidsTheCurrentRouteAndTheLastFiveCandidates() async throws {
        let router = RefreshRouter()
        let (controller, initial) = makeRefreshController(router: router)
        let candidates = (1...7).map { candidate(variant: $0) }
        await router.script(candidates.map { .route($0) })

        for index in 1...7 {
            let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(Double(index) * 30))
            #expect(outcome == .replaced)
            #expect(controller.route?.id == candidates[index - 1].id)
        }

        let requests = await router.requests
        #expect(requests.count == 7)
        let signatures = candidates.map { RoutePlanner.routeSignature(for: $0) }
        let initialSignature = RoutePlanner.routeSignature(for: initial)
        #expect(requests[0].excludingSignatures == [initialSignature])
        #expect(requests[1].excludingSignatures == [initialSignature, signatures[0]])
        #expect(requests[2].excludingSignatures == [initialSignature, signatures[0], signatures[1]])
        // 第 6 次：当前路线（signatures[4]）+ 之前用过的 5 条（最初的路线和 signatures[0...3]）。
        #expect(requests[5].excludingSignatures == Set([initialSignature] + signatures[0...4]))
        #expect(requests[5].excludingSignatures.count == 6)
        // 第 7 次：窗口往前滑，最初的路线被忘掉，可以再次出现。
        #expect(requests[6].excludingSignatures == Set(signatures[0...5]))
        #expect(!requests[6].excludingSignatures.contains(initialSignature))
        #expect(requests[6].excludingSignatures.count == 6)
        for request in requests {
            #expect(request.origin == origin)
            #expect(request.destination == destinationPoint)
            // 离起点不到 200 米：按第一次规划，总耗时还是原来的 600 秒，不减已用时。
            #expect(request.targetDuration == 600)
        }
    }

    /// 规则 2：同一次「换一条」里也不重复；重复的候选直接用下一次机会。
    @MainActor
    @Test func refreshRetriesPastRepeatedCandidatesWithinOneAttempt() async throws {
        let router = RefreshRouter()
        let (controller, initial) = makeRefreshController(router: router)
        let fresh = candidate(variant: 3)
        await router.script([.route(initial), .route(initial), .route(fresh)])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(60))

        #expect(outcome == .replaced)
        #expect(controller.route?.id == fresh.id)
        #expect(await router.requests.count == 3)
    }

    /// 规则 2：五次都拿不到新路线就失败，路线保持不变。
    @MainActor
    @Test func refreshGivesUpAfterFiveAttemptsAndKeepsTheRoute() async throws {
        let router = RefreshRouter()
        let (controller, initial) = makeRefreshController(router: router)
        await router.script(Array(repeating: .route(initial), count: 5))

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(60))

        #expect(outcome == .failed(.noUsableRoute))
        #expect(await router.requests.count == RouteRefresh.maximumAttempts)
        #expect(controller.route?.id == initial.id)
        #expect(controller.state == .navigating)
    }

    /// 规则 3：起点太远的候选跳过，接下来那条可用的直接用上。
    @MainActor
    @Test func refreshSkipsCandidatesWhoseStartIsTooFar() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        let farStart = origin.point(bearingDegrees: 90, distanceMeters: 260)
        let farRoute = candidate(variant: 1, start: farStart)
        let goodRoute = candidate(variant: 2)
        await router.script([.route(farRoute), .route(farRoute), .route(goodRoute)])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(60))

        #expect(outcome == .replaced)
        #expect(controller.route?.id == goodRoute.id)
        #expect(await router.requests.count == 3)

        // 五次都太远：失败。
        let router2 = RefreshRouter()
        let (controller2, initial2) = makeRefreshController(router: router2)
        await router2.script((1...5).map { .route(candidate(variant: $0, start: farStart)) })
        let failed = await controller2.refreshRoute(now: startedAt.addingTimeInterval(60))
        #expect(failed == .failed(.noUsableRoute))
        #expect(await router2.requests.count == 5)
        #expect(controller2.route?.id == initial2.id)
    }

    // MARK: - 结果反馈

    /// 规则 5：成功是震动 + 语音，面板不出现文字。
    @MainActor
    @Test func successfulRefreshSpeaksAndClearsThePanelMessage() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        let fresh = candidate(variant: 1)
        await router.script([.route(fresh)])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(60))

        #expect(outcome == .replaced)
        #expect(outcome.effects.haptic == .success)
        let spoken = try #require(outcome.effects.spokenText)
        #expect(controller.lastSpokenText == spoken)
        #expect(outcome.effects.panelMessage == nil)
        #expect(controller.refreshMessage == nil)
        #expect(controller.refreshFeedbackID == 1)
        #expect(controller.errorMessage == nil)
        #expect(controller.isRefreshingRoute == false)
    }

    /// 规则 5：失败是震动 + 面板里一行字，不弹 Alert（errorMessage 保持为 nil），也不播报。
    @MainActor
    @Test func failedRefreshShowsOneLineInThePanelWithoutAlert() async throws {
        let router = RefreshRouter()
        let (controller, initial) = makeRefreshController(router: router)
        await router.script([.failure])

        let spokenBefore = controller.lastSpokenText
        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(60))

        #expect(outcome == .failed(.serviceFailed))
        #expect(outcome.effects.haptic == .error)
        #expect(outcome.effects.spokenText == nil)
        #expect(controller.lastSpokenText == spokenBefore)
        #expect(controller.refreshMessage == RouteRefreshFailure.serviceFailed.message)
        #expect(controller.errorMessage == nil)
        #expect(controller.state == .navigating)
        #expect(controller.route?.id == initial.id)
    }

    /// 没在导航、或定时往返：换不了，也不去问路线服务。
    @MainActor
    @Test func refreshIsUnavailableOutsideNavigationAndForTimedTrips() async {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        controller.stop()

        let idle = await controller.refreshRoute(now: startedAt)
        #expect(idle == .failed(.unavailable))
        #expect(await router.requests.isEmpty)

        let timedRouter = RefreshRouter()
        let timed = NavigationController(usesSystemServices: false) { request in
            await timedRouter.record(request)
            return try await timedRouter.nextRoute()
        }
        timed.start(
            context: NavigationContext(
                route: RouteCandidate(distanceMeters: 0, durationSeconds: 600, coordinates: [origin, origin]),
                origin: origin,
                destination: Place.pin(at: origin, name: "定时往返"),
                activity: .walking,
                pace: Pace(activity: .walking, value: 12),
                targetDurationSeconds: 600,
                isTimedTrip: true
            ),
            currentLocation: origin,
            now: startedAt
        )
        let timedOutcome = await timed.refreshRoute(now: startedAt.addingTimeInterval(60))
        #expect(timedOutcome == .failed(.unavailable))
        #expect(await timedRouter.requests.isEmpty)
    }

    // MARK: - 时间用完：回起点

    /// 规则 4：允许的时间用完（已用时恰好等于原计划也算）时，目的地改成起点，剩余目标取最少 10 分钟，并提示。
    @MainActor
    @Test func refreshWhenTimeIsUsedUpHeadsBackToTheStart() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        let walked = Coordinate(latitude: 0, longitude: 0.002)
        controller.update(location: walked, now: startedAt.addingTimeInterval(300))
        let back = RouteCandidate(
            distanceMeters: walked.distance(to: origin),
            durationSeconds: 200,
            coordinates: [walked, origin]
        )
        await router.script([.route(back)])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(600))

        #expect(outcome == .returningToStart)
        let request = try #require(await router.requests.first)
        #expect(request.destination == origin)
        #expect(request.origin == walked)
        #expect(request.targetDuration == RouteRefresh.minimumRemainingSeconds)
        #expect(request.forcesPointToPoint)
        #expect(outcome.effects.panelMessage == "已超出计划时间，给你一条回起点的最近路线")
        #expect(controller.refreshMessage == "已超出计划时间，给你一条回起点的最近路线")
        #expect(controller.isReturningToStart)
        #expect(controller.destination?.coordinate == origin)
        #expect(controller.route?.id == back.id)
        #expect(controller.state == .navigating)
    }

    /// 规则 4：回到起点结束导航，文案是「回到起点了」，不是「已到达目的地」。
    @MainActor
    @Test func returningToStartEndsWithItsOwnCopy() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        let walked = Coordinate(latitude: 0, longitude: 0.002)
        controller.update(location: walked, now: startedAt.addingTimeInterval(300))
        await router.script([.route(RouteCandidate(
            distanceMeters: walked.distance(to: origin), durationSeconds: 200, coordinates: [walked, origin]
        ))])
        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(600))
        #expect(outcome == .returningToStart)

        // 走到离起点 20 米处：结束。
        let nearStart = origin.point(bearingDegrees: 90, distanceMeters: 20)
        controller.update(location: nearStart, now: startedAt.addingTimeInterval(660))

        #expect(controller.state == .arrived)
        #expect(controller.currentInstruction == "回到起点了")
        #expect(controller.lastSpokenText == "回到起点了")
        #expect(controller.arrivalCount == 1)
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(660)) == 660)

        // 之后的定位不再重复结束。
        controller.update(location: origin, now: startedAt.addingTimeInterval(700))
        #expect(controller.arrivalCount == 1)
        #expect(controller.currentInstruction == "回到起点了")
    }

    /// 规则 5：走了 200 米以上、时间用完时再换；等路线服务的间隙人已经回到起点 30 米内，
    /// 换完立即结束。结束卡只出现一次，用时是真实值（不清零），而且只有一句语音「回到起点了」。
    @MainActor
    @Test func nearImmediateArrivalAfterRefreshHappensOnceAndKeepsElapsedTime() async throws {
        let gate = RefreshGate()
        let (controller, _) = makeRefreshController(router: RefreshRouter(), gate: gate)
        controller.update(location: Coordinate(latitude: 0, longitude: 0.00225), now: startedAt.addingTimeInterval(500))
        let task = Task { await controller.refreshRoute(now: startedAt.addingTimeInterval(600)) }
        await gate.waitUntilRequested()

        let nearStart = origin.point(bearingDegrees: 90, distanceMeters: 15)
        controller.update(location: nearStart, now: startedAt.addingTimeInterval(605))
        #expect(controller.state == .navigating)
        #expect(controller.arrivalCount == 0)
        await gate.release(RouteCandidate(
            distanceMeters: nearStart.distance(to: origin), durationSeconds: 30, coordinates: [nearStart, origin]
        ))
        let outcome = await task.value

        #expect(outcome == .returningToStart)
        #expect(controller.state == .arrived)
        #expect(controller.arrivalCount == 1)
        #expect(controller.currentInstruction == "回到起点了")
        #expect(controller.lastSpokenText == "回到起点了")
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(600)) == 600)
        #expect(controller.travelledDistance > 200)

        // 结束卡只出现一次：再来的定位不会重新结束，用时也不会清零。
        controller.update(location: origin, now: startedAt.addingTimeInterval(640))
        #expect(controller.arrivalCount == 1)
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(640)) == 640)
        #expect(controller.recentRouteCount == 0)
    }

    /// 规则 5：回起点模式下，走到起点附近后连续多次定位，结束只发生一次。
    @MainActor
    @Test func returningToStartArrivesExactlyOnceAcrossManyUpdates() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        let walked = Coordinate(latitude: 0, longitude: 0.002)
        controller.update(location: walked, now: startedAt.addingTimeInterval(300))
        await router.script([.route(RouteCandidate(
            distanceMeters: walked.distance(to: origin), durationSeconds: 200, coordinates: [walked, origin]
        ))])
        _ = await controller.refreshRoute(now: startedAt.addingTimeInterval(700))

        for (offset, meters) in [(720.0, 25.0), (730, 10), (740, 5)] {
            controller.update(location: origin.point(bearingDegrees: 90, distanceMeters: meters), now: startedAt.addingTimeInterval(offset))
        }
        #expect(controller.state == .arrived)
        #expect(controller.arrivalCount == 1)
        #expect(controller.currentInstruction == "回到起点了")
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(740)) == 740)
        #expect(controller.recentRouteCount == 0)
    }

    /// 换路线不重置计时：已用时和实际走过的距离都保持。
    @MainActor
    @Test func refreshKeepsElapsedTimeAndTravelledDistance() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router)
        controller.update(location: Coordinate(latitude: 0, longitude: 0.002), now: startedAt.addingTimeInterval(120))
        let travelled = controller.travelledDistance
        await router.script([.route(candidate(variant: 1, start: Coordinate(latitude: 0, longitude: 0.002)))])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(120))

        #expect(outcome == .replaced)
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(120)) == 120)
        #expect(controller.travelledDistance == travelled)
        #expect(controller.startedAt == startedAt)
    }

    // MARK: - 剩余目标时长（规则 3、4）

    /// 规则 3、4：以起点 200 米为界。不到 200 米按第一次规划；200 米及以上才用「原计划 − 已用时」；
    /// 已用时不少于原计划则回起点；剩余不足 10 分钟取 10 分钟。
    @Test func refreshPlanPicksTheBranchByDistanceAndElapsedTime() {
        let original: TimeInterval = 3_600
        // 不到 200 米：总耗时和原来一样，已用时多少都不管（包括已超时）。
        #expect(RouteRefresh.plan(distanceFromStart: 0, elapsed: 1_200, originalDuration: original) == .firstPlan(target: 3_600))
        #expect(RouteRefresh.plan(distanceFromStart: 199.99, elapsed: 1_200, originalDuration: original) == .firstPlan(target: 3_600))
        #expect(RouteRefresh.plan(distanceFromStart: 150, elapsed: 4_000, originalDuration: original) == .firstPlan(target: 3_600))
        // 正好 200 米：按规则「200 米及以上」走剩余时长分支（边界只在 RouteRefresh.isNearStart 一处）。
        #expect(!RouteRefresh.isNearStart(distance: 200))
        #expect(RouteRefresh.isNearStart(distance: 199.999))
        #expect(RouteRefresh.plan(distanceFromStart: 200, elapsed: 1_200, originalDuration: original) == .remaining(target: 2_400))
        #expect(RouteRefresh.plan(distanceFromStart: 800, elapsed: 1_200, originalDuration: original) == .remaining(target: 2_400))
        // 剩余不足 10 分钟：取 10 分钟。
        #expect(RouteRefresh.plan(distanceFromStart: 800, elapsed: 3_300, originalDuration: original) == .remaining(target: 600))
        #expect(RouteRefresh.plan(distanceFromStart: 800, elapsed: 3_599, originalDuration: original) == .remaining(target: 600))
        // 剩余正好 10 分钟：不变。
        #expect(RouteRefresh.plan(distanceFromStart: 800, elapsed: 3_000, originalDuration: original) == .remaining(target: 600))
        // 已用时恰好等于原计划：回起点，目标 10 分钟。
        #expect(RouteRefresh.plan(distanceFromStart: 800, elapsed: 3_600, originalDuration: original) == .returnToStart(target: 600))
        #expect(RouteRefresh.plan(distanceFromStart: 800, elapsed: 5_000, originalDuration: original) == .returnToStart(target: 600))
    }

    /// 规则 3：离起点不到 200 米，哪怕已经超时，也按第一次规划（原总耗时），不回起点，也没有超时提示。
    @MainActor
    @Test func refreshNearTheStartUsesTheOriginalDurationEvenWhenOvertime() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router, targetDuration: 3_600)
        let near = origin.point(bearingDegrees: 90, distanceMeters: 150)
        controller.update(location: near, now: startedAt.addingTimeInterval(4_000))
        await router.script([.route(candidate(variant: 1, start: near))])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(4_000))

        #expect(outcome == .replaced)
        #expect(!controller.isReturningToStart)
        #expect(controller.refreshMessage == nil)
        let request = try #require(await router.requests.first)
        #expect(request.targetDuration == 3_600)
        #expect(request.destination == destinationPoint)
    }

    /// 规则 4：200 米以上、时间还没用完：剩余目标 = 原计划 − 已用时；剩余不足 10 分钟取 10 分钟。
    @MainActor
    @Test func refreshFarFromTheStartUsesRemainingTimeWithTenMinuteFloor() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router, targetDuration: 3_600)
        let walked = Coordinate(latitude: 0, longitude: 0.002)
        controller.update(location: walked, now: startedAt.addingTimeInterval(1_200))
        await router.script([.route(candidate(variant: 1, start: walked)), .route(candidate(variant: 2, start: walked))])

        let first = await controller.refreshRoute(now: startedAt.addingTimeInterval(1_200))
        let second = await controller.refreshRoute(now: startedAt.addingTimeInterval(3_300))

        #expect(first == .replaced)
        #expect(second == .replaced)
        #expect(!controller.isReturningToStart)
        let requests = await router.requests
        #expect(requests.map(\.targetDuration) == [2_400, 600])
        #expect(requests.allSatisfy { $0.destination == destinationPoint })
    }

    /// 规则 4：200 米以上、已用时恰好等于原计划：回起点，剩余目标 10 分钟，面板提示超时。
    @MainActor
    @Test func refreshExactlyAtTheOriginalDurationHeadsBackToTheStart() async throws {
        let router = RefreshRouter()
        let (controller, _) = makeRefreshController(router: router, targetDuration: 3_600)
        let walked = Coordinate(latitude: 0, longitude: 0.002)
        controller.update(location: walked, now: startedAt.addingTimeInterval(3_000))
        await router.script([.route(candidate(variant: 1, start: walked, end: origin))])

        let outcome = await controller.refreshRoute(now: startedAt.addingTimeInterval(3_600))

        #expect(outcome == .returningToStart)
        let request = try #require(await router.requests.first)
        #expect(request.destination == origin)
        #expect(request.targetDuration == 600)
        #expect(controller.refreshMessage == "已超出计划时间，给你一条回起点的最近路线")
        // 回起点之后不再有「换一条」。
        #expect(await controller.refreshRoute(now: startedAt.addingTimeInterval(3_650)) == .failed(.unavailable))
    }

    /// 规则 6：失败（离线）不改路线、不进入候选记录；紧接着的下一次成功换路线，排除集合里没有失败那次。
    @MainActor
    @Test func failedRefreshKeepsTheRouteAndDoesNotEnterTheCandidateWindow() async throws {
        let router = RefreshRouter()
        let (controller, initial) = makeRefreshController(router: router)
        await router.script([.failure])
        let failed = await controller.refreshRoute(now: startedAt.addingTimeInterval(30))

        #expect(failed == .failed(.serviceFailed))
        #expect(controller.route?.id == initial.id)
        #expect(controller.recentRouteCount == 1)
        #expect(controller.state == .navigating)
        #expect(!controller.isRefreshingRoute)

        let fresh = candidate(variant: 1)
        await router.script([.route(fresh)])
        let ok = await controller.refreshRoute(now: startedAt.addingTimeInterval(60))
        #expect(ok == .replaced)
        #expect(controller.refreshMessage == nil)
        let requests = await router.requests
        #expect(requests.count == 2)
        #expect(requests[1].excludingSignatures == [RoutePlanner.routeSignature(for: initial)])
        #expect(controller.recentRouteCount == 2)
    }

    // MARK: - 换路线进行中

    /// 等路线服务时结束导航：结果作废，没有震动编号变化，也不留下「正在换」。
    @MainActor
    @Test func refreshAbandonedWhenNavigationEndsMidRequest() async throws {
        let gate = RefreshGate()
        let (controller, _) = makeRefreshController(router: RefreshRouter(), gate: gate)
        let task = Task { await controller.refreshRoute(now: startedAt.addingTimeInterval(60)) }
        await gate.waitUntilRequested()
        #expect(controller.isRefreshingRoute)

        controller.stop()
        await gate.release(candidate(variant: 1))
        let outcome = await task.value

        #expect(outcome == .failed(.unavailable))
        #expect(!controller.isRefreshingRoute)
        #expect(controller.refreshFeedbackID == 0)
        #expect(controller.refreshMessage == nil)
        #expect(controller.state == .idle)
    }

    /// 换路线进行中大幅偏航：不会同时启动自动重算，换完后按钮还能再用。
    @MainActor
    @Test func deviationDuringRefreshDoesNotStartASecondReroute() async throws {
        let gate = RefreshGate()
        let (controller, _) = makeRefreshController(router: RefreshRouter(), gate: gate)
        let task = Task { await controller.refreshRoute(now: startedAt.addingTimeInterval(60)) }
        await gate.waitUntilRequested()

        let far = Coordinate(latitude: 0.003, longitude: 0.001)
        controller.update(location: far, now: startedAt.addingTimeInterval(70))
        controller.update(location: far, now: startedAt.addingTimeInterval(75))
        controller.update(location: far, now: startedAt.addingTimeInterval(80))
        #expect(controller.state != .rerouting)
        #expect(await gate.requestCount == 1)

        await gate.release(candidate(variant: 1, start: far))
        let outcome = await task.value
        #expect(outcome == .replaced)
        #expect(!controller.isRefreshingRoute)
        #expect(controller.state == .navigating)
    }

    // MARK: - 辅助

    @MainActor
    private func makeRefreshController(
        router: RefreshRouter,
        gate: RefreshGate? = nil,
        targetDuration: TimeInterval = 600
    ) -> (NavigationController, RouteCandidate) {
        let route = RouteCandidate(
            distanceMeters: 1_113,
            durationSeconds: 600,
            coordinates: [origin, Coordinate(latitude: 0, longitude: 0.002), Coordinate(latitude: 0, longitude: 0.005), destinationPoint],
            navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "开始导航"),
                NavigationStep(shapeIndex: 2, instruction: "右转"),
                NavigationStep(shapeIndex: 3, instruction: "已到达目的地")
            ]
        )
        let controller = NavigationController(usesSystemServices: false) { request in
            if let gate { return await gate.request() }
            await router.record(request)
            return try await router.nextRoute()
        }
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: pace,
                targetDurationSeconds: targetDuration
            ),
            currentLocation: origin,
            now: startedAt
        )
        return (controller, route)
    }

    /// 每条候选的几何都不同（签名不同），起点默认在当前位置。
    private func candidate(
        variant: Int,
        start: Coordinate? = nil,
        end: Coordinate? = nil
    ) -> RouteCandidate {
        let from = start ?? origin
        let to = end ?? destinationPoint
        let mid = Coordinate(
            latitude: from.latitude + Double(variant) * 0.0005,
            longitude: (from.longitude + to.longitude) / 2
        )
        return RouteCandidate(
            distanceMeters: max(1, from.distance(to: to)),
            durationSeconds: 600,
            coordinates: [from, mid, to],
            navigationSteps: [NavigationStep(shapeIndex: 0, instruction: "沿路线继续")]
        )
    }
}

/// 记下每次请求，并按脚本依次返回候选路线。
private actor RefreshRouter {
    enum Step: Sendable {
        case route(RouteCandidate)
        case failure
    }

    private(set) var requests: [RoutePlanRequest] = []
    private var steps: [Step] = []
    private var last: Step = .failure

    func script(_ steps: [Step]) {
        self.steps = steps
    }

    func record(_ request: RoutePlanRequest) {
        requests.append(request)
    }

    func nextRoute() throws -> RouteCandidate {
        let step = steps.isEmpty ? last : steps.removeFirst()
        last = step
        switch step {
        case .route(let route): return route
        case .failure: throw URLError(.notConnectedToInternet)
        }
    }
}

/// 把一次路线请求挂起，直到测试放行：用来在「请求进行中」插入别的事件。
private actor RefreshGate {
    private(set) var requestCount = 0
    private var continuation: CheckedContinuation<RouteCandidate, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func request() async -> RouteCandidate {
        requestCount += 1
        waiter?.resume()
        waiter = nil
        return await withCheckedContinuation { continuation = $0 }
    }

    func waitUntilRequested() async {
        if requestCount > 0 { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release(_ route: RouteCandidate) {
        continuation?.resume(returning: route)
        continuation = nil
    }
}
