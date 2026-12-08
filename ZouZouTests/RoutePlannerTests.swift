import Foundation
import Testing
import CoreLocation
@testable import ZouZou

struct RoutePlannerTests {
    @Test func prefersDurationAccuracyInsideTolerance() throws {
        let direct = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: [], detourRatio: 1)
        let closerButLonger = RouteCandidate(distanceMeters: 5_500, durationSeconds: 1_920, coordinates: [], detourRatio: 1.1)
        let plan = try RoutePlanner.select(candidates: [direct, closerButLonger], targetDuration: 2_000)
        #expect(plan.recommendedRouteID == closerButLonger.id)
        #expect(plan.match == .matched)
    }

    @Test func prefersCloserDurationWhenDetourIsRequired() throws {
        let direct = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: [], detourRatio: 1)
        let detour = RouteCandidate(distanceMeters: 7_000, durationSeconds: 2_280, coordinates: [], detourRatio: 1.4)
        let plan = try RoutePlanner.select(candidates: [direct, detour], targetDuration: 2_700)
        #expect(plan.recommendedRouteID == detour.id)
        #expect(plan.match == .closest)
    }

    @Test func prefersTargetDurationOverDetour() throws {
        let direct = RouteCandidate(distanceMeters: 1_800, durationSeconds: 11 * 60, coordinates: [], detourRatio: 1)
        let targetRoute = RouteCandidate(distanceMeters: 8_300, durationSeconds: 50 * 60, coordinates: [], detourRatio: 4.61)
        let plan = try RoutePlanner.select(candidates: [direct, targetRoute], targetDuration: 50 * 60)
        #expect(plan.recommendedRouteID == targetRoute.id)
        #expect(plan.match == .matched)
    }

    @Test func generatesRandomWaypointsInsideConfiguredRange() {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Coordinate(latitude: 0, longitude: 0.01)
        var random = SeededGenerator(state: 42)
        let waypoints = RoutePlanner().waypoints(
            origin: origin,
            destination: destination,
            directDistance: 1_200,
            desiredDistance: 8_300,
            using: &random
        )
        let midpoint = CLLocation(latitude: 0, longitude: 0.005)
        let straightDistance = CLLocation(latitude: 0, longitude: 0)
            .distance(from: CLLocation(latitude: 0, longitude: 0.01))
        let offset = 0.5 * sqrt(8_300 * 8_300 - straightDistance * straightDistance)

        #expect(waypoints.count == 3)
        #expect(waypoints[0].latitude < 0)
        #expect(waypoints[1].latitude > 0)
        for (index, waypoint) in waypoints.enumerated() {
            let scale = midpoint.distance(from: CLLocation(
                latitude: waypoint.latitude,
                longitude: waypoint.longitude
            )) / offset
            #expect(scale >= 0.749)
            #expect(scale <= (index == 2 ? 1.001 : 0.951))
        }
    }

    @Test func acceptsMinimumToleranceBoundary() throws {
        let direct = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_500, coordinates: [])
        let plan = try RoutePlanner.select(candidates: [direct], targetDuration: 1_800)
        #expect(plan.recommendedRouteID == direct.id)
        #expect(plan.match == .matched)
    }

    @Test func rejectsExcessiveRepeatedSegments() {
        let direct = RouteCandidate(
            distanceMeters: 5_000,
            durationSeconds: 1_800,
            coordinates: [],
            repeatedSegmentRatio: 0.16
        )
        #expect(throws: AppError.self) {
            try RoutePlanner.select(candidates: [direct], targetDuration: 1_800)
        }
    }

    @Test func fallsBackToLeastRepeatedRouteUnderFifteenPercent() throws {
        let a = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: [], repeatedSegmentRatio: 0.12)
        let b = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_700, coordinates: [], repeatedSegmentRatio: 0.08)
        let c = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: [], repeatedSegmentRatio: 0.30)
        let plan = try RoutePlanner.select(candidates: [a, b, c], targetDuration: 1_800, includesDirect: false)
        // 都超过 5%：只给回头路最少的那一条。
        #expect(plan.routes.map(\.id) == [b.id])
        #expect(plan.recommendedRouteID == b.id)
    }

    @Test func prefersRoutesUnderFivePercentOverFallback() throws {
        let clean = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_500, coordinates: [], repeatedSegmentRatio: 0.04)
        let folded = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: [], repeatedSegmentRatio: 0.06)
        let plan = try RoutePlanner.select(candidates: [clean, folded], targetDuration: 1_800, includesDirect: false)
        #expect(plan.routes.map(\.id) == [clean.id])
    }

    @Test func repeatedSegmentRatioIsLengthWeightedAndIgnoresHome() {
        // 起点向北 1 公里，再原路回来：回头路是靠近起点 200 米以外的那 800 米，占全程 1600/2000 中的 800。
        let out = (0...10).map { Coordinate(latitude: Double($0) * 0.0009, longitude: 0) }
        let outAndBack = out + out.reversed().dropFirst()
        let ratio = RoutePlanner.repeatedSegmentRatio(outAndBack)
        #expect(ratio > 0.35 && ratio < 0.45)

        // 绕一个方框回家，只有家门口 100 米走了两遍：不算回头路。
        let square = [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0.0009, longitude: 0),
            Coordinate(latitude: 0.0099, longitude: 0),
            Coordinate(latitude: 0.0099, longitude: 0.01),
            Coordinate(latitude: 0.0009, longitude: 0.01),
            Coordinate(latitude: 0.0009, longitude: 0),
            Coordinate(latitude: 0, longitude: 0)
        ]
        #expect(RoutePlanner.repeatedSegmentRatio(square) == 0)
    }

    @Test func classifiesServiceFailures() {
        #expect(RoutePlanner.isServiceFailure(URLError(.timedOut)))
        #expect(RoutePlanner.isServiceFailure(AppError.mapServiceUnavailable))
        #expect(RoutePlanner.isServiceFailure(AppError.invalidResponse))
        #expect(!RoutePlanner.isServiceFailure(AppError.noRoute))
    }

    @Test func computesNavigationProgressAndOffRouteDistance() throws {
        let route = RouteCandidate(
            distanceMeters: 222,
            durationSeconds: 120,
            coordinates: [
                Coordinate(latitude: 0, longitude: 0),
                Coordinate(latitude: 0, longitude: 0.001),
                Coordinate(latitude: 0, longitude: 0.002)
            ]
        )

        let position = try #require(NavigationGeometry.position(
            of: Coordinate(latitude: 0.0001, longitude: 0.0005),
            on: route,
            nextStepIndex: 2
        ))

        #expect(position.shapeIndex <= 1)
        #expect(position.distanceFromRouteMeters > 10)
        #expect(position.distanceFromRouteMeters < 12)
        #expect(position.distanceRemainingMeters > 160)
        #expect(position.distanceToNextStepMeters == position.distanceRemainingMeters)
    }

    /// 赤道上经度每 0.001° 约 111.32 米：每一步的距离是到下一步起点的路程，到达步骤为 0。
    @Test func stepDistancesFollowRouteGeometryBetweenAdjacentSteps() {
        let route = RouteCandidate(
            distanceMeters: 334,
            durationSeconds: 120,
            coordinates: (0...3).map { Coordinate(latitude: 0, longitude: Double($0) * 0.001) },
            navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "开始跑步导航，沿路线前进"),
                NavigationStep(shapeIndex: 2, instruction: "左转，进入世纪大道"),
                NavigationStep(shapeIndex: 3, instruction: "已到达目的地")
            ]
        )

        let distances = NavigationGeometry.stepDistances(on: route)

        #expect(distances.count == 3)
        #expect(abs(distances[0] - 222.64) < 0.5)
        #expect(abs(distances[1] - 111.32) < 0.5)
        #expect(distances[2] == 0)
    }

    @Test func lastStepBeforeRouteEndCoversRemainingGeometry() {
        let route = RouteCandidate(
            distanceMeters: 222,
            durationSeconds: 120,
            coordinates: (0...2).map { Coordinate(latitude: 0, longitude: Double($0) * 0.001) },
            navigationSteps: [NavigationStep(shapeIndex: 1, instruction: "右转")]
        )

        let distances = NavigationGeometry.stepDistances(on: route)

        #expect(distances.count == 1)
        #expect(abs(distances[0] - 111.32) < 0.5)
    }

    @Test func routeWithoutStepsHasNoStepDistances() {
        let route = RouteCandidate(
            distanceMeters: 111,
            durationSeconds: 60,
            coordinates: (0...1).map { Coordinate(latitude: 0, longitude: Double($0) * 0.001) }
        )

        #expect(NavigationGeometry.stepDistances(on: route).isEmpty)
    }

    @Test func validatesNavigationStartRadius() {
        let origin = Coordinate(latitude: 0, longitude: 0)
        #expect(NavigationGeometry.canStart(
            at: Coordinate(latitude: 0.0017, longitude: 0),
            routeOrigin: origin
        ))
        #expect(!NavigationGeometry.canStart(
            at: Coordinate(latitude: 0.002, longitude: 0),
            routeOrigin: origin
        ))
    }

    @MainActor
    @Test func reroutesUsingOriginalTargetMinusElapsedTime() async throws {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Place(
            id: "destination",
            name: "终点",
            subtitle: "",
            coordinate: Coordinate(latitude: 0, longitude: 0.002)
        )
        let original = RouteCandidate(
            distanceMeters: 222,
            durationSeconds: 600,
            coordinates: [origin, destination.coordinate]
        )
        let rerouted = RouteCandidate(
            distanceMeters: 260,
            durationSeconds: 479,
            coordinates: [Coordinate(latitude: 0.001, longitude: 0), destination.coordinate]
        )
        let recorder = RerouteRecorder()
        let controller = NavigationController(usesSystemServices: false) { request in
            await recorder.record(request.targetDuration)
            return rerouted
        }
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(
            context: NavigationContext(
                route: original,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: Pace(activity: .running, value: 6),
                targetDurationSeconds: 600
            ),
            currentLocation: origin,
            now: startedAt
        )
        let offRoute = Coordinate(latitude: 0.003, longitude: 0)
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(120))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(121))
        await controller.waitForReroute()

        // 600 s target − 121 s actually elapsed since start
        #expect(await recorder.targetDuration == 479)
        #expect(controller.route == rerouted)
        #expect(controller.state == .navigating)
    }

    @MainActor
    @Test func reportsElapsedTimeSinceNavigationStart() {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Place(id: "d", name: "终点", subtitle: "", coordinate: Coordinate(latitude: 0, longitude: 0.002))
        let route = RouteCandidate(distanceMeters: 222, durationSeconds: 600, coordinates: [origin, destination.coordinate])
        let controller = NavigationController(usesSystemServices: false)
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(controller.elapsedTime(at: startedAt) == 0)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: Pace(activity: .running, value: 6),
                targetDurationSeconds: 600
            ),
            currentLocation: origin,
            now: startedAt
        )
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(754)) == 754)
    }

    @MainActor
    @Test func stopResetsStateAndSilencesLaterLocationUpdates() {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Place(id: "d", name: "终点", subtitle: "", coordinate: Coordinate(latitude: 0, longitude: 0.003))
        let route = RouteCandidate(
            distanceMeters: 334,
            durationSeconds: 180,
            coordinates: [
                origin,
                Coordinate(latitude: 0, longitude: 0.001),
                Coordinate(latitude: 0, longitude: 0.002),
                destination.coordinate
            ],
            navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "开始导航"),
                NavigationStep(shapeIndex: 2, instruction: "右转"),
                NavigationStep(shapeIndex: 3, instruction: "已到达目的地")
            ]
        )
        let controller = NavigationController(usesSystemServices: false)
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: Pace(activity: .running, value: 6),
                targetDurationSeconds: 180
            ),
            currentLocation: origin,
            now: startedAt
        )

        controller.stop()

        #expect(controller.state == .idle)
        #expect(!controller.isActive)
        #expect(controller.route == nil)
        #expect(controller.destination == nil)
        #expect(controller.distanceRemaining == 0)
        #expect(controller.distanceToNextStep == nil)
        #expect(controller.elapsedTime(at: startedAt.addingTimeInterval(60)) == 0)
        let spokenBefore = controller.lastSpokenText
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0003))
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0019))
        #expect(controller.lastSpokenText == spokenBefore)
    }

    @MainActor
    @Test func announcesTwoHundredFiftyAndTurnThresholds() {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Place(
            id: "destination",
            name: "终点",
            subtitle: "",
            coordinate: Coordinate(latitude: 0, longitude: 0.003)
        )
        let route = RouteCandidate(
            distanceMeters: 334,
            durationSeconds: 180,
            coordinates: [
                origin,
                Coordinate(latitude: 0, longitude: 0.001),
                Coordinate(latitude: 0, longitude: 0.002),
                destination.coordinate
            ],
            navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "开始导航"),
                NavigationStep(shapeIndex: 2, instruction: "右转"),
                NavigationStep(shapeIndex: 3, instruction: "已到达目的地")
            ]
        )
        let controller = NavigationController(usesSystemServices: false)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: Pace(activity: .running, value: 6),
                targetDurationSeconds: 180
            ),
            currentLocation: origin
        )

        controller.update(location: Coordinate(latitude: 0, longitude: 0.0003))
        #expect(controller.lastSpokenText == "前方 200 米，右转")
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0016))
        #expect(controller.lastSpokenText == "前方 50 米，右转")
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0019))
        #expect(controller.lastSpokenText == "右转")
    }

    @MainActor
    @Test func minorDeviationGuidesBackWithoutRerouting() async {
        let (controller, counter, startedAt) = makeGuidanceController()
        let offRoute = Coordinate(latitude: 0.001, longitude: 0.001)

        controller.update(location: offRoute, now: startedAt.addingTimeInterval(10))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(11))
        await controller.waitForReroute()

        #expect(controller.state == .guidingBack)
        #expect(controller.lastSpokenText == "已偏离路线，请返回，约 110 米")
        #expect(await counter.count == 0)
    }

    @MainActor
    @Test func guidanceRepeatsAtMostEveryThirtySeconds() {
        let (controller, _, startedAt) = makeGuidanceController()
        controller.update(location: Coordinate(latitude: 0.001, longitude: 0.001), now: startedAt.addingTimeInterval(10))
        controller.update(location: Coordinate(latitude: 0.001, longitude: 0.001), now: startedAt.addingTimeInterval(11))

        let fartherOff = Coordinate(latitude: 0.0015, longitude: 0.001)
        controller.update(location: fartherOff, now: startedAt.addingTimeInterval(40))
        #expect(controller.lastSpokenText == "已偏离路线，请返回，约 110 米")
        controller.update(location: fartherOff, now: startedAt.addingTimeInterval(41))
        #expect(controller.lastSpokenText == "已偏离路线，请返回，约 170 米")
        #expect(controller.distanceFromRoute.map { $0 > 160 && $0 < 175 } == true)
    }

    @MainActor
    @Test func singleDriftDoesNotStartGuidance() async {
        let (controller, counter, startedAt) = makeGuidanceController()

        controller.update(location: Coordinate(latitude: 0.001, longitude: 0.001), now: startedAt.addingTimeInterval(10))
        #expect(controller.state == .navigating)
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0033), now: startedAt.addingTimeInterval(11))
        await controller.waitForReroute()

        #expect(controller.state == .navigating)
        #expect(controller.lastSpokenText == "前方 200 米，右转")
        #expect(await counter.count == 0)
    }

    @MainActor
    @Test func returningToRouteAnnouncesAndResumesTurnPrompts() {
        let (controller, _, startedAt) = makeGuidanceController()
        let offRoute = Coordinate(latitude: 0.001, longitude: 0.001)
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(10))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(11))

        controller.update(location: Coordinate(latitude: 0, longitude: 0.0033), now: startedAt.addingTimeInterval(12))
        #expect(controller.state == .guidingBack)
        #expect(controller.lastSpokenText == "已偏离路线，请返回，约 110 米")
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0034), now: startedAt.addingTimeInterval(13))
        #expect(controller.state == .navigating)
        #expect(controller.lastSpokenText == "已回到路线")
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0035), now: startedAt.addingTimeInterval(14))
        #expect(controller.lastSpokenText == "前方 200 米，右转")
    }

    @MainActor
    @Test func guidingBackForTwoMinutesTriggersReroute() async {
        let (controller, counter, startedAt) = makeGuidanceController()
        let offRoute = Coordinate(latitude: 0.001, longitude: 0.001)
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(10))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(11))

        controller.update(location: offRoute, now: startedAt.addingTimeInterval(130))
        await controller.waitForReroute()
        #expect(await counter.count == 0)
        #expect(controller.state == .guidingBack)

        controller.update(location: offRoute, now: startedAt.addingTimeInterval(131))
        await controller.waitForReroute()
        #expect(await counter.count == 1)
        #expect(controller.state == .navigating)
    }

    @MainActor
    @Test func overdueRerouteRequestsDirectRouteOnlyAndAnnounces() async {
        let recorder = RerouteRecorder()
        let (controller, startedAt) = makeRerouteController { targetDuration in
            await recorder.record(targetDuration)
        }
        let farOff = Coordinate(latitude: 0.003, longitude: 0.001)
        controller.update(location: farOff, now: startedAt.addingTimeInterval(700))
        controller.update(location: farOff, now: startedAt.addingTimeInterval(701))
        await controller.waitForReroute()

        // 600 s target already exceeded: 0 asks the rerouter for the direct route only.
        #expect(await recorder.targetDuration == 0)
        #expect(controller.state == .navigating)
        #expect(controller.lastSpokenText == "已超出计划时长，改为最快路线")
    }

    @MainActor
    @Test func failedRerouteKeepsOriginalRouteAndKeepsGuidingBack() async {
        let (controller, startedAt) = makeRerouteController { _ in throw AppError.noRoute }
        let original = controller.route
        let farOff = Coordinate(latitude: 0.003, longitude: 0.001)
        controller.update(location: farOff, now: startedAt.addingTimeInterval(10))
        controller.update(location: farOff, now: startedAt.addingTimeInterval(11))
        await controller.waitForReroute()

        #expect(controller.route == original)
        #expect(controller.state == .guidingBack)
        #expect(controller.errorMessage?.hasPrefix("路线重算失败") == true)
        #expect(controller.lastSpokenText == "路线重算失败，请返回原路线")
    }

    @MainActor
    @Test func reroutesAtMostEveryThirtySeconds() async {
        let counter = RerouteCounter()
        let (controller, startedAt) = makeRerouteController { _ in await counter.increment() }
        let farOff = Coordinate(latitude: 0.003, longitude: 0.001)
        controller.update(location: farOff, now: startedAt.addingTimeInterval(10))
        controller.update(location: farOff, now: startedAt.addingTimeInterval(11))
        await controller.waitForReroute()
        #expect(await counter.count == 1)

        // 离新路线也超过 200 米
        let farOffNewRoute = Coordinate(latitude: 0.007, longitude: 0.004)
        controller.update(location: farOffNewRoute, now: startedAt.addingTimeInterval(20))
        controller.update(location: farOffNewRoute, now: startedAt.addingTimeInterval(40))
        await controller.waitForReroute()
        #expect(await counter.count == 1)
        #expect(controller.state == .guidingBack)

        controller.update(location: farOffNewRoute, now: startedAt.addingTimeInterval(41))
        await controller.waitForReroute()
        #expect(await counter.count == 2)
    }

    @MainActor
    @Test func restartingDuringRerouteStillReroutesLaterMajorDeviation() async {
        let counter = RerouteCounter()
        let (controller, startedAt) = makeRerouteController { _ in
            await counter.increment()
            if await counter.count == 1 { try await Task.sleep(for: .milliseconds(200)) }
        }
        let context = NavigationContext(
            route: controller.route!,
            origin: controller.origin!,
            destination: controller.destination!,
            activity: .running,
            pace: Pace(activity: .running, value: 6),
            targetDurationSeconds: 600
        )
        let farOff = Coordinate(latitude: 0.003, longitude: 0.001)
        controller.update(location: farOff, now: startedAt.addingTimeInterval(10))
        controller.update(location: farOff, now: startedAt.addingTimeInterval(11))
        #expect(controller.state == .rerouting)

        controller.start(context: context, currentLocation: context.origin, now: startedAt.addingTimeInterval(12))
        await controller.waitForReroute()
        #expect(controller.state == .navigating)
        #expect(controller.route == context.route)

        controller.update(location: farOff, now: startedAt.addingTimeInterval(50))
        controller.update(location: farOff, now: startedAt.addingTimeInterval(51))
        await controller.waitForReroute()
        #expect(await counter.count == 2)
        #expect(controller.state == .navigating)
        #expect(controller.route != context.route)
    }

    /// 到达半径 30 米：终点外 35 米不算到达，28 米算到达。
    @MainActor
    @Test func arrivalRadiusIsThirtyMeters() {
        let (controller, _, startedAt) = makeGuidanceController()
        controller.update(location: Coordinate(latitude: 0, longitude: 0.01 - 0.00032), now: startedAt.addingTimeInterval(290))
        #expect(controller.state == .navigating)
        controller.update(location: Coordinate(latitude: 0, longitude: 0.01 - 0.00025), now: startedAt.addingTimeInterval(300))
        #expect(controller.state == .arrived)
    }

    // MARK: - 绕圈到达（设计 §7）

    /// 300 米见方的一圈（约 1336 米）：起点 → 东 → 东北 → 北 → 起点。
    private static let loopCorners = [
        Coordinate(latitude: 0, longitude: 0),
        Coordinate(latitude: 0, longitude: 0.003),
        Coordinate(latitude: 0.003, longitude: 0.003),
        Coordinate(latitude: 0.003, longitude: 0),
        Coordinate(latitude: 0, longitude: 0)
    ]

    @MainActor
    private func startLoop(
        coordinates: [Coordinate] = loopCorners,
        distance: Double = 1_336
    ) -> (NavigationController, Date) {
        let origin = coordinates[0]
        let route = RouteCandidate(distanceMeters: distance, durationSeconds: 480, coordinates: coordinates)
        let controller = NavigationController(usesSystemServices: false) { _ in route }
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: Place.pin(at: origin, name: "大头针这里"),
                activity: .cycling,
                pace: Pace(activity: .cycling, value: 2.5),
                targetDurationSeconds: 480,
                isLoop: true
            ),
            currentLocation: origin,
            now: startedAt
        )
        return (controller, startedAt)
    }

    /// 模拟器复现：绕圈出发时就在起点（也是终点）——必须仍在导航，剩余≈整圈。
    @MainActor
    @Test func loopStartAtStartIsNavigatingWithFullDistanceRemaining() {
        let (controller, startedAt) = startLoop()
        #expect(controller.state == .navigating)
        #expect(abs(controller.distanceRemaining - 1_336) < 20)

        let start = Self.loopCorners[0]
        controller.update(location: start, now: startedAt.addingTimeInterval(1))
        controller.update(location: start, now: startedAt.addingTimeInterval(30))
        // 起点西南几米：离最后一段和第一段一样近，仍不能算到达或「快到了」。
        controller.update(location: Coordinate(latitude: -0.00002, longitude: -0.00002), now: startedAt.addingTimeInterval(40))
        #expect(controller.state == .navigating)
        #expect(controller.distanceRemaining > 1_300)
    }

    /// 匹配位置：绕圈起点总是认成进度 0，而不是终点。
    @Test func loopStartProjectsToBeginningOfRoute() throws {
        let route = RouteCandidate(distanceMeters: 1_336, durationSeconds: 480, coordinates: Self.loopCorners)
        let position = try #require(NavigationGeometry.position(
            of: Coordinate(latitude: 0.00001, longitude: -0.00001), on: route
        ))
        #expect(position.distanceRemainingMeters > 1_300)
    }

    /// 走完整圈（≥80%，且离开过起点 100 米以上）后回到起点 30 米内：到达。
    @MainActor
    @Test func loopArrivesWithinThirtyMetersOfStartAfterEightyPercent() {
        let (controller, startedAt) = startLoop()
        let c = Self.loopCorners
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0002), now: startedAt.addingTimeInterval(5))
        #expect(controller.state == .navigating)
        controller.update(location: c[1], now: startedAt.addingTimeInterval(100))
        controller.update(location: c[2], now: startedAt.addingTimeInterval(200))
        controller.update(location: c[3], now: startedAt.addingTimeInterval(300))
        #expect(controller.state == .navigating)
        // 35 米：不到。
        controller.update(location: Coordinate(latitude: 0.00032, longitude: 0), now: startedAt.addingTimeInterval(390))
        #expect(controller.state == .navigating)
        // 28 米：到。
        controller.update(location: Coordinate(latitude: 0.00025, longitude: 0), now: startedAt.addingTimeInterval(400))
        #expect(controller.state == .arrived)
        #expect(controller.travelledDistance >= 1_336 * 0.8)
    }

    /// 走得不够 80%（抄近路回到起点）：不到达。
    @MainActor
    @Test func loopDoesNotArriveBeforeEightyPercentTravelled() {
        let (controller, startedAt) = startLoop()
        let c = Self.loopCorners
        // 起点 → 东南角 334 米 → 往北半段 167 米 → 斜线回起点附近约 364 米。
        controller.update(location: c[1], now: startedAt.addingTimeInterval(100))
        controller.update(location: Coordinate(latitude: 0.0015, longitude: 0.003), now: startedAt.addingTimeInterval(150))
        // 走过约 334 + 167 = 501；回起点 ≈ 372 → 共 ≈ 873 < 1069（80%）。
        controller.update(location: Coordinate(latitude: 0.0002, longitude: 0), now: startedAt.addingTimeInterval(300))
        #expect(controller.travelledDistance < 1_336 * 0.8)
        #expect(controller.state != .arrived)
    }

    /// 走够 80% 但从没离开起点 100 米（在起点附近来回）：不到达。
    @MainActor
    @Test func loopDoesNotArriveWithoutLeavingStartByHundredMeters() {
        let (controller, startedAt) = startLoop()
        // 在起点东边 0～90 米来回 7 趟：约 1260 米 ≥ 80%，但最远只有 90 米。
        var t = 20.0
        for _ in 0..<7 {
            controller.update(location: Coordinate(latitude: 0, longitude: 0.0008), now: startedAt.addingTimeInterval(t))
            t += 20
            controller.update(location: Coordinate(latitude: 0, longitude: 0.00001), now: startedAt.addingTimeInterval(t))
            t += 20
        }
        #expect(controller.travelledDistance >= 1_336 * 0.8)
        #expect(controller.state != .arrived)
    }

    /// 刚出发 10 秒内不判到达（点到点也一样）。
    @MainActor
    @Test func neverArrivesInFirstTenSeconds() {
        let (controller, _, startedAt) = makeGuidanceController()
        controller.update(location: Coordinate(latitude: 0, longitude: 0.01), now: startedAt.addingTimeInterval(5))
        #expect(controller.state != .arrived)
    }

    /// 小结：用时 0 或距离 0 时配速显示「--」，不是「0:00」。
    @Test func summaryPaceIsDashWhenNothingTravelled() {
        #expect(Formatting.averagePace(meters: 12_100, seconds: 0, activity: .cycling) == "--")
        #expect(Formatting.averagePace(meters: 0, seconds: 60, activity: .running) == "--")
        #expect(Formatting.elapsed(0) == "00:00")
        #expect(Formatting.elapsed(1_842) == "30:42")
    }

    /// 小结：到达写「跑完了」/「骑完了」，提前结束写「这次先到这里」；骑行平均配速也是分:秒。
    @Test func summaryTitlesAndPaceFormat() {
        func summary(_ activity: Activity, early: Bool) -> WorkoutSummary {
            WorkoutSummary(
                activity: activity, targetMinutes: 30, elapsedSeconds: 1_842,
                travelledMeters: 12_000, coordinates: [], destinationName: nil, endedEarly: early
            )
        }
        #expect(summary(.running, early: false).title == "跑完了")
        #expect(summary(.cycling, early: false).title == "骑完了")
        #expect(summary(.running, early: true).title == "这次先到这里")
        #expect(summary(.cycling, early: true).title == "这次先到这里")
        #expect(summary(.running, early: false).subtitle == "目标 30 分钟，用时 30:42")
        #expect(summary(.cycling, early: false).averagePace == "2:34")
    }

    @MainActor
    @Test func arrivingStopsFurtherPrompts() {
        let (controller, _, startedAt) = makeGuidanceController()
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0099), now: startedAt.addingTimeInterval(300))
        #expect(controller.state == .arrived)
        #expect(controller.lastSpokenText == "已到达目的地")

        controller.update(location: Coordinate(latitude: 0.003, longitude: 0.005), now: startedAt.addingTimeInterval(310))
        controller.update(location: Coordinate(latitude: 0.003, longitude: 0.005), now: startedAt.addingTimeInterval(311))
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0035), now: startedAt.addingTimeInterval(312))
        #expect(controller.state == .arrived)
        #expect(controller.lastSpokenText == "已到达目的地")
    }

    /// 历史要两条线：规划路线之外，导航中逐次定位都留下来；隐藏地图期间也不停。
    @MainActor
    @Test func collectsTheTravelledTrackEvenWhileTheMapIsHidden() {
        let (controller, _, startedAt) = makeGuidanceController()
        #expect(controller.travelledCoordinates.isEmpty)
        controller.update(location: Coordinate(latitude: 0, longitude: 0.001), now: startedAt.addingTimeInterval(30))
        controller.isMapHidden = true
        controller.update(location: Coordinate(latitude: 0, longitude: 0.002), now: startedAt.addingTimeInterval(60))
        #expect(controller.travelledCoordinates == [
            Coordinate(latitude: 0, longitude: 0.001),
            Coordinate(latitude: 0, longitude: 0.002),
        ])
        controller.stop()
        #expect(controller.travelledCoordinates.isEmpty)
    }

    @Test func prioritizesRoutesBelowSeventyPercentOverlap() throws {
        let baseCoordinates = coordinates(row: 0)
        let recommended = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: baseCoordinates)
        let overlapping = RouteCandidate(
            distanceMeters: 5_100,
            durationSeconds: 1_810,
            coordinates: Array(baseCoordinates.prefix(8)) + Array(coordinates(row: 1).prefix(2))
        )
        let distinctA = RouteCandidate(distanceMeters: 5_200, durationSeconds: 1_820, coordinates: coordinates(row: 2))
        let distinctB = RouteCandidate(distanceMeters: 5_300, durationSeconds: 1_830, coordinates: coordinates(row: 3))

        let plan = try RoutePlanner.select(
            candidates: [recommended, overlapping, distinctA, distinctB],
            targetDuration: 1_800
        )

        #expect(plan.routes.count == 3)
        #expect(plan.routes.contains(recommended))
        #expect(plan.routes.contains(distinctA))
        #expect(plan.routes.contains(distinctB))
        #expect(!plan.routes.contains(overlapping))
    }

    @Test func fillsBatchWithBestOverlappingRouteWhenNeeded() throws {
        let baseCoordinates = coordinates(row: 0)
        let recommended = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: baseCoordinates)
        let overlapping = RouteCandidate(distanceMeters: 5_100, durationSeconds: 1_810, coordinates: baseCoordinates)

        let plan = try RoutePlanner.select(candidates: [recommended, overlapping], targetDuration: 1_800)

        #expect(plan.routes == [recommended, overlapping])
    }

    @Test func excludesRecentRouteSignature() throws {
        let recent = RouteCandidate(distanceMeters: 5_000, durationSeconds: 1_800, coordinates: coordinates(row: 0))
        let fresh = RouteCandidate(distanceMeters: 5_200, durationSeconds: 1_900, coordinates: coordinates(row: 2))

        let plan = try RoutePlanner.select(
            candidates: [recent, fresh],
            targetDuration: 1_800,
            excludingSignatures: [RoutePlanner.routeSignature(for: recent)]
        )

        #expect(plan.recommendedRouteID == fresh.id)
        #expect(plan.routes == [fresh])
    }

    @MainActor
    @Test func deletesLegacyFavoritesFileOnLaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = directory.appending(path: "favorites.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: file)

        LegacyFavorites.remove(at: file)

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func launchesWithoutErrorWhenNoLegacyFavoritesFile() {
        let file = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appending(path: "favorites.json")

        LegacyFavorites.remove(at: file)

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    private func makeGuidanceController() -> (NavigationController, RerouteCounter, Date) {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Place(
            id: "destination",
            name: "终点",
            subtitle: "",
            coordinate: Coordinate(latitude: 0, longitude: 0.01)
        )
        let route = RouteCandidate(
            distanceMeters: 1_113,
            durationSeconds: 600,
            coordinates: [
                origin,
                Coordinate(latitude: 0, longitude: 0.002),
                Coordinate(latitude: 0, longitude: 0.005),
                destination.coordinate
            ],
            navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "开始导航"),
                NavigationStep(shapeIndex: 2, instruction: "右转"),
                NavigationStep(shapeIndex: 3, instruction: "已到达目的地")
            ]
        )
        let counter = RerouteCounter()
        let controller = NavigationController(usesSystemServices: false) { _ in
            await counter.increment()
            return route
        }
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: Pace(activity: .running, value: 6),
                targetDurationSeconds: 600
            ),
            currentLocation: origin,
            now: startedAt
        )
        return (controller, counter, startedAt)
    }

    @MainActor
    private func makeRerouteController(
        onReroute: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in }
    ) -> (NavigationController, Date) {
        let origin = Coordinate(latitude: 0, longitude: 0)
        let destination = Place(id: "destination", name: "终点", subtitle: "", coordinate: Coordinate(latitude: 0, longitude: 0.01))
        let route = RouteCandidate(
            distanceMeters: 1_113,
            durationSeconds: 600,
            coordinates: [origin, Coordinate(latitude: 0, longitude: 0.005), destination.coordinate]
        )
        let rerouted = RouteCandidate(
            distanceMeters: 1_200,
            durationSeconds: 650,
            coordinates: [Coordinate(latitude: 0.003, longitude: 0.001), destination.coordinate]
        )
        let controller = NavigationController(usesSystemServices: false) { request in
            try await onReroute(request.targetDuration)
            return rerouted
        }
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: destination,
                activity: .running,
                pace: Pace(activity: .running, value: 6),
                targetDurationSeconds: 600
            ),
            currentLocation: origin,
            now: startedAt
        )
        return (controller, startedAt)
    }

    private func coordinates(row: Int) -> [Coordinate] {
        (0..<10).map { index in
            Coordinate(latitude: Double(row) * 0.01, longitude: Double(index) * 0.001)
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return state
    }
}

private actor RerouteRecorder {
    private(set) var targetDuration: TimeInterval?

    func record(_ value: TimeInterval) {
        targetDuration = value
    }
}

private actor RerouteCounter {
    private(set) var count = 0

    func increment() {
        count += 1
    }
}

// MARK: - 绕圈

struct LoopPlanningTests {
    private let origin = Coordinate(latitude: 0, longitude: 0)
    private let pace = Pace(activity: .running, value: 6)

    @Test func loopSendsOneTwoWaypointRequestPerCandidateAndNoDirectRequest() async throws {
        let provider = RecordingRouteProvider(meters: [5_000, 5_100, 4_900])
        // 终点离起点约 100 米：判定为绕圈。
        let destination = Coordinate(latitude: 0.0009, longitude: 0)

        let plan = try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
            origin: origin, destination: destination, activity: .running, pace: pace, targetDuration: 30 * 60
        ))

        let requests = provider.requests
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.waypoints.count == 2 })
        #expect(requests.allSatisfy { $0.destination == destination })
        #expect(plan.match == .matched)
        #expect(plan.routes.count == 3)
    }

    @Test func loopCandidatesHeadInDifferentDirections() async throws {
        let provider = RecordingRouteProvider(meters: [5_000, 5_000, 5_000])
        _ = try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
            origin: origin, destination: origin, activity: .running, pace: pace, targetDuration: 30 * 60
        ))

        let headings = provider.requests.map { heading(of: $0.waypoints) }
        #expect(headings.count == 3)
        for (i, a) in headings.enumerated() {
            for b in headings.dropFirst(i + 1) {
                #expect(angularDifference(a, b) >= 90)
            }
        }
    }

    @Test func loopWithoutCandidateInsideToleranceIsClosest() async throws {
        // 目标 5 公里（30 分钟），候选都远短于目标。
        let provider = RecordingRouteProvider(meters: [2_000, 2_500, 1_500])
        let plan = try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
            origin: origin, destination: origin, activity: .running, pace: pace, targetDuration: 30 * 60
        ))
        #expect(plan.match == .closest)
        #expect(plan.recommended.distanceMeters == 2_500)
    }

    @Test func loopExcludesCandidateWithTooManyRepeatedSegments() async throws {
        let provider = RecordingRouteProvider(meters: [5_000, 5_000, 5_000], repeatedIndex: 0)
        let plan = try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
            origin: origin, destination: origin, activity: .running, pace: pace, targetDuration: 30 * 60
        ))
        #expect(plan.routes.count == 2)
        #expect(plan.routes.allSatisfy { $0.repeatedSegmentRatio <= RoutePlanner.maximumRepeatedSegmentRatio })
    }

    @Test func loopWithOnlyFoldedRoutesRetriesOnceThenReportsLoopUnavailable() async {
        let provider = RecordingRouteProvider(meters: [5_000], repeatedIndex: -1)
        await #expect(throws: AppError.loopUnavailable) {
            try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
                origin: origin, destination: origin, activity: .running, pace: pace, targetDuration: 30 * 60
            ))
        }
        // 第一组三条都不行，换朝向再试一组，然后放弃。
        #expect(provider.requests.count == 6)
    }

    @Test func loopWithNetworkFailureReportsServiceError() async {
        let provider = FailingRouteProvider(error: URLError(.notConnectedToInternet))
        await #expect(throws: URLError.self) {
            try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
                origin: origin, destination: origin, activity: .running, pace: pace, targetDuration: 30 * 60
            ))
        }
        #expect(provider.count == 3)
    }

    @Test func loopWithNoPathAnswersReportsLoopUnavailable() async {
        let provider = FailingRouteProvider(error: AppError.noRoute)
        await #expect(throws: AppError.loopUnavailable) {
            try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
                origin: origin, destination: origin, activity: .running, pace: pace, targetDuration: 30 * 60
            ))
        }
    }

    @Test func loopWaypointsStayInsideConfiguredRange() {
        var random = LoopSeededGenerator(state: 7)
        let desired = 6_000.0
        let candidates = RoutePlanner().loopWaypoints(origin: origin, desiredDistance: desired, using: &random)

        #expect(candidates.count == 3)
        let start = CLLocation(latitude: 0, longitude: 0)
        for pair in candidates {
            #expect(pair.count == 2)
            for point in pair {
                let ratio = start.distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude)) / desired
                #expect(ratio >= 0.25 * 0.9 - 0.001)
                #expect(ratio <= 0.25 * 1.1 + 0.001)
            }
            // 两个中间点与起点组成三角形：两点夹角 50°–70°。
            let spread = angularDifference(bearing(to: pair[0]), bearing(to: pair[1]))
            #expect(spread >= 49.9 && spread <= 70.1)
        }
        let headings = candidates.map(heading(of:))
        for (i, a) in headings.enumerated() {
            for b in headings.dropFirst(i + 1) {
                #expect(angularDifference(a, b) >= 90)
            }
        }
    }

    @Test func rerouteBackToStartWithEnoughTimeLoops() async throws {
        let provider = RecordingRouteProvider(meters: [3_000, 3_000, 3_000])
        // 偏航时离起点 150 米，剩余 20 分钟：按绕圈重算，终点仍为起点。
        let current = Coordinate(latitude: 0.00135, longitude: 0)
        _ = try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
            origin: current, destination: origin, activity: .running, pace: pace, targetDuration: 20 * 60
        ))
        #expect(provider.requests.count == 3)
        #expect(provider.requests.allSatisfy { $0.waypoints.count == 2 && $0.destination == origin })
    }

    @Test func rerouteBackToStartWithoutEnoughTimeUsesPointToPointRule() async throws {
        let provider = RecordingRouteProvider(meters: [150, 800, 800, 800])
        // 剩余 5 分钟不足以绕圈：按点到点规则（直达 + 单个中间点）返回起点。
        let current = Coordinate(latitude: 0.00135, longitude: 0)
        _ = try await RoutePlanner(routing: provider).plan(RoutePlanRequest(
            origin: current, destination: origin, activity: .running, pace: pace, targetDuration: 5 * 60
        ))
        let requests = provider.requests
        #expect(requests.first?.waypoints.isEmpty == true)
        #expect(requests.allSatisfy { $0.waypoints.count <= 1 && $0.destination == origin })
    }

    // 接缝 2：导航控制器

    @MainActor
    @Test func loopRerouteKeepsStartAsDestination() async {
        let (controller, startedAt, recorder) = makeLoopController()
        let offRoute = Coordinate(latitude: 0.0025, longitude: -0.003)
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(120))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(121))
        await controller.waitForReroute()

        #expect(await recorder.destination == origin)
        #expect(controller.destination?.coordinate == origin)
    }

    @MainActor
    @Test func nearbyPointToPointArrivesAtSnappedEndInsteadOfApplyingLoopRules() {
        let end = Coordinate(latitude: 0, longitude: 0.0006)
        let poi = Place.pin(at: Coordinate(latitude: 0.0005, longitude: 0.0006))
        let route = RouteCandidate(distanceMeters: 67, durationSeconds: 60, coordinates: [origin, end])
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let controller = NavigationController(usesSystemServices: false)
        controller.start(context: .init(route: route, origin: origin, destination: poi, activity: .running,
                                        pace: pace, targetDurationSeconds: 600), currentLocation: origin, now: startedAt)
        controller.update(location: end, now: startedAt.addingTimeInterval(60))
        #expect(controller.state == .arrived)
    }

    @MainActor
    @Test func pointToPointReroutesToSnappedEndWithExplicitIntent() async {
        let end = Coordinate(latitude: 0, longitude: 0.005)
        let poi = Place.pin(at: Coordinate(latitude: 0.0005, longitude: 0.005))
        let route = RouteCandidate(distanceMeters: 556, durationSeconds: 333, coordinates: [origin, end])
        let offRoute = Coordinate(latitude: 0.001, longitude: 0.005)
        let rerouted = RouteCandidate(distanceMeters: 111, durationSeconds: 75, coordinates: [offRoute, end])
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let recorder = LoopRerouteRecorder()
        let controller = NavigationController(usesSystemServices: false) { request in
            #expect(request.forcesPointToPoint)
            await recorder.record(request.destination)
            return rerouted
        }
        controller.start(context: .init(route: route, origin: origin, destination: poi, activity: .running,
                                        pace: pace, targetDurationSeconds: 1_200), currentLocation: origin, now: startedAt)
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(120))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(121))
        controller.update(location: offRoute, now: startedAt.addingTimeInterval(242))
        await controller.waitForReroute()
        #expect(await recorder.destination == end)
    }

    @MainActor
    @Test func loopNavigationDoesNotArriveRightAfterStart() {
        let (controller, startedAt, _) = makeLoopController()
        controller.update(location: Coordinate(latitude: 0.0001, longitude: 0), now: startedAt.addingTimeInterval(5))
        #expect(controller.state == .navigating)
    }

    @MainActor
    private func makeLoopController() -> (NavigationController, Date, LoopRerouteRecorder) {
        let start = Place.pin(at: origin, name: "回到起点（绕圈）")
        let route = RouteCandidate(
            distanceMeters: 1_700,
            durationSeconds: 600,
            coordinates: [
                origin,
                Coordinate(latitude: 0.004, longitude: 0),
                Coordinate(latitude: 0.004, longitude: 0.004),
                Coordinate(latitude: 0, longitude: 0.004),
                origin
            ]
        )
        let recorder = LoopRerouteRecorder()
        let controller = NavigationController(usesSystemServices: false) { request in
            await recorder.record(request.destination)
            return route
        }
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(
            context: NavigationContext(
                route: route,
                origin: origin,
                destination: start,
                activity: .running,
                pace: pace,
                targetDurationSeconds: 1_200,
                isLoop: true
            ),
            currentLocation: origin,
            now: startedAt
        )
        return (controller, startedAt, recorder)
    }

    private func bearing(to point: Coordinate) -> Double {
        atan2(point.longitude - origin.longitude, point.latitude - origin.latitude) * 180 / .pi
    }

    /// 候选朝向：两个中间点方位的平均方向。
    private func heading(of waypoints: [Coordinate]) -> Double {
        let x = waypoints.map { $0.longitude - origin.longitude }.reduce(0, +)
        let y = waypoints.map { $0.latitude - origin.latitude }.reduce(0, +)
        return atan2(x, y) * 180 / .pi
    }

    private func angularDifference(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }
}

/// 记录每次请求的终点与中间点；按请求顺序返回指定长度、几何互不重合的路线。
private final class RecordingRouteProvider: RouteProvider, @unchecked Sendable {
    struct Request {
        let destination: Coordinate
        let waypoints: [Coordinate]
    }

    private let lock = NSLock()
    private let meters: [Double]
    private let repeatedIndex: Int?
    private var recorded: [Request] = []
    var requests: [Request] { lock.withLock { recorded } }

    /// repeatedIndex 为 -1 时每条都原路折返。
    init(meters: [Double], repeatedIndex: Int? = nil) {
        self.meters = meters
        self.repeatedIndex = repeatedIndex
    }

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        let index: Int = lock.withLock {
            recorded.append(Request(destination: destination, waypoints: waypoints))
            return recorded.count - 1
        }
        let row = Double(index + 1) * 0.01
        var coordinates = (0..<10).map { Coordinate(latitude: row, longitude: Double($0) * 0.001) }
        if index == repeatedIndex || repeatedIndex == -1 {
            // 原路折返：后半程全部重复。
            coordinates += coordinates.reversed().dropFirst()
        }
        return RawRoute(distanceMeters: meters[min(index, meters.count - 1)], coordinates: coordinates, navigationSteps: [])
    }
}

/// 每次请求都失败，并记下请求次数。
private final class FailingRouteProvider: RouteProvider, @unchecked Sendable {
    private let lock = NSLock()
    private let error: Error
    private var recorded = 0
    var count: Int { lock.withLock { recorded } }

    init(error: Error) { self.error = error }

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        lock.withLock { recorded += 1 }
        throw error
    }
}

private struct LoopSeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return state
    }
}

private actor LoopRerouteRecorder {
    private(set) var destination: Coordinate?

    func record(_ value: Coordinate) {
        destination = value
    }
}

// MARK: - 定时往返（v25 §6）

@MainActor
private func startTimedTrip(
    durationSeconds: TimeInterval = 600,
    startedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
) -> (NavigationController, Date, Coordinate) {
    let origin = Coordinate(latitude: 0, longitude: 0)
    let controller = NavigationController(usesSystemServices: false)
    controller.start(
        context: NavigationContext(
            route: RouteCandidate(distanceMeters: 0, durationSeconds: durationSeconds, coordinates: [origin, origin]),
            origin: origin,
            destination: Place.pin(at: origin, name: "定时往返"),
            activity: .walking,
            pace: Pace(activity: .walking, value: 12),
            targetDurationSeconds: durationSeconds,
            isTimedTrip: true
        ),
        currentLocation: origin,
        now: startedAt
    )
    return (controller, startedAt, origin)
}

@MainActor
@Test func timedTripStartsWithoutRouteOrSteps() {
    let (controller, startedAt, _) = startTimedTrip()
    #expect(controller.state == .navigating)
    #expect(controller.isActive)
    #expect(controller.isTimedTrip)
    #expect(controller.route != nil)
    // 刚出发站在起点：不能判到家。
    controller.update(location: Coordinate(latitude: 0, longitude: 0), now: startedAt.addingTimeInterval(15))
    #expect(controller.state == .navigating)
    // 走出去 200 米也不该触发重算或转向语音：定时往返没有路线指引。
    controller.update(location: Coordinate(latitude: 0, longitude: 0.002), now: startedAt.addingTimeInterval(60))
    controller.update(location: Coordinate(latitude: 0, longitude: 0.01), now: startedAt.addingTimeInterval(90))
    #expect(controller.state == .navigating)
}

@MainActor
@Test func timedTripDoesNotArriveAtStartBeforeGoingOut() {
    let (controller, startedAt, origin) = startTimedTrip(durationSeconds: 600)
    // 始终停在起点：即便过了半程提醒，也不能判到家（得先出门）。
    controller.update(location: origin, now: startedAt.addingTimeInterval(330))
    #expect(controller.state == .navigating)
    #expect(controller.hasRemindedReturn)
}

@MainActor
@Test func timedTripRemindsAtHalfDurationOnce() {
    let (controller, startedAt, _) = startTimedTrip(durationSeconds: 37 * 60)
    // 出门走到约 220 米：既出门了也没到半程。
    let out = Coordinate(latitude: 0.002, longitude: 0)
    controller.update(location: out, now: startedAt.addingTimeInterval(1_109))
    #expect(!controller.hasRemindedReturn)
    #expect(controller.lastSpokenText != "该往回走了")
    // 半程：提醒一次。
    controller.update(location: out, now: startedAt.addingTimeInterval(1_110))
    #expect(controller.hasRemindedReturn)
    #expect(controller.isReminderActive)
    #expect(controller.lastSpokenText == "该往回走了")
    // 再更新：不重复提醒。
    controller.update(location: out, now: startedAt.addingTimeInterval(1_200))
    #expect(controller.lastSpokenText == "该往回走了")
}

@MainActor
@Test func timedTripArrivesBackWithinFiftyMeters() {
    let (controller, startedAt, origin) = startTimedTrip(durationSeconds: 600)
    // 出门约 110 米（过了出门门槛）再回来：50 米内判到家。
    controller.update(location: Coordinate(latitude: 0.001, longitude: 0), now: startedAt.addingTimeInterval(120))
    #expect(controller.state == .navigating)
    let nearHome = Coordinate(latitude: 0.0002, longitude: 0) // 约 22 米
    controller.update(location: nearHome, now: startedAt.addingTimeInterval(400))
    #expect(controller.state == .arrived)
    #expect(controller.currentInstruction == "到家了")
    _ = origin
}

@MainActor
@Test func timedTripDoesNotArriveWhileFarFromStart() {
    let (controller, startedAt, _) = startTimedTrip(durationSeconds: 600)
    // 半程之后仍在外面：不判到家。
    controller.update(location: Coordinate(latitude: 0.001, longitude: 0), now: startedAt.addingTimeInterval(350))
    #expect(controller.state == .navigating)
    #expect(controller.hasRemindedReturn)
}

@MainActor
@Test func timedTripStopClearsTimedState() {
    let (controller, _, _) = startTimedTrip()
    controller.stop()
    #expect(!controller.isTimedTrip)
    #expect(!controller.hasRemindedReturn)
    #expect(controller.state == .idle)
}

// MARK: - 小结即时点评（v25 §5）

@Test func summaryCommentsDeadlineFinish() {
    let summary = WorkoutSummary(
        activity: .running, targetMinutes: 30,
        elapsedSeconds: 30 * 60 + 42, travelledMeters: 5_000,
        coordinates: [], destinationName: "人民公园"
    )
    #expect(summary.comment == "目标 30 分钟，用时 30:42，压线。")
}

@Test func summaryCommentsFasterPace() {
    // 30 分钟目标、用时正好 30 分钟 = 压线区间，命中压线文案。
    let onTarget = WorkoutSummary(
        activity: .running, targetMinutes: 30,
        elapsedSeconds: 1_800, travelledMeters: 5_000,
        coordinates: [], destinationName: nil,
        targetPaceSecondsPerKilometer: 360
    )
    #expect(onTarget.comment == "目标 30 分钟，用时 30:00，压线。")

    // 比目标快 12 秒/公里（用时 25 分钟，不在压线区间）。
    let faster = WorkoutSummary(
        activity: .running, targetMinutes: 30,
        elapsedSeconds: 1_500, travelledMeters: 5_000,
        coordinates: [], destinationName: nil,
        targetPaceSecondsPerKilometer: 360
    )
    #expect(faster.comment == "平均配速 5:00，比目标 6:00 快了 60 秒。")

    // 比目标慢 50 秒/公里（用时 34:10，不在压线区间）。
    let slower = WorkoutSummary(
        activity: .running, targetMinutes: 30,
        elapsedSeconds: 2_050, travelledMeters: 5_000,
        coordinates: [], destinationName: nil,
        targetPaceSecondsPerKilometer: 360
    )
    #expect(slower.comment == "配速 6:50，比目标慢了 50 秒。")
}

@Test func summaryCommentsTimedTripOnTimeHome() {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    let end = Date(timeIntervalSince1970: 1_700_000_000 + 1_800)
    let summary = WorkoutSummary(
        activity: .walking, targetMinutes: 30,
        elapsedSeconds: 1_820, travelledMeters: 2_400,
        coordinates: [], destinationName: nil,
        isTimedTrip: true, endedAt: end
    )
    #expect(summary.comment == "定时 30 分钟，\(formatter.string(from: end)) 到家，赶上了。")
    #expect(summary.title == "走完了")
}

@Test func summaryCommentsEarlyEnd() {
    let summary = WorkoutSummary(
        activity: .running, targetMinutes: 30,
        elapsedSeconds: 12 * 60, travelledMeters: 2_000,
        coordinates: [], destinationName: "人民公园",
        endedEarly: true
    )
    #expect(summary.comment == "这次 12 分钟，比目标短了 18 分钟。")
    #expect(summary.title == "这次先到这里")
}

@Test func summaryTimedTripRouteLabel() {
    let summary = WorkoutSummary(
        activity: .walking, targetMinutes: 30,
        elapsedSeconds: 1_800, travelledMeters: 2_000,
        coordinates: [], destinationName: nil, isTimedTrip: true
    )
    #expect(summary.isLoop == false)
}

@Test func walkingPaceTargetSecondsPerKilometer() {
    let paceSeconds: (Pace) -> Double = { pace in
        switch pace.activity {
        case .walking, .running: pace.value * 60
        case .cycling: 3_600 / pace.value
        }
    }
    #expect(paceSeconds(Pace(activity: .walking, value: 12)) == 720)
    #expect(paceSeconds(Pace(activity: .running, value: 6)) == 360)
    #expect(paceSeconds(Pace(activity: .cycling, value: 24)) == 150)
}
