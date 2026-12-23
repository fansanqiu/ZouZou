import Foundation
import MapKit
import Testing
@testable import ZouZou

struct MapKitRouteServiceTests {
    private let a = Coordinate(latitude: 31.2304, longitude: 121.4737)
    private let b = Coordinate(latitude: 31.2364, longitude: 121.4777)
    private let c = Coordinate(latitude: 31.2400, longitude: 121.4900)

    @Test func cyclingRequestTrustsRequestedModeAndPreservesAppleDistanceAndETA() async throws {
        let service = MapKitRouteService { start, end, mode in
            #expect(mode == .cycling)
            return Self.leg(start, end, returnedMode: .automobile)
        }
        let route = try await service.route(from: a, to: b, via: [], activity: .cycling)
        #expect(route.distanceMeters == 1_250)
        #expect(route.expectedTravelTime == 480)
        #expect(route.coordinates.count == 2)
        #expect(route.coordinates[0].distance(to: a) < 0.01)
        #expect(route.coordinates[1].distance(to: b) < 0.01)
        #expect(route.navigationSteps.first?.maneuverInstruction == "沿道路前行")
        let request = RoutePlanRequest(origin: a, destination: b, activity: .cycling, pace: .initial(for: .cycling), targetDuration: 600)
        let plan = try await RoutePlanner(routing: service).plan(request)
        #expect(plan.routes.count >= 1)
        let hasRouteWithExpectedDistanceAndDuration = plan.routes.contains { route in
            route.distanceMeters == 1_250 && route.durationSeconds == 480
        }
        #expect(hasRouteWithExpectedDistanceAndDuration)
    }

    @Test func routeWithoutAnAppleStartStepKeepsSyntheticStartAtIndexZero() async throws {
        let service = MapKitRouteService { start, end, _ in
            let leg = Self.leg(start, end, returnedMode: .walking)
            return .init(returnedMode: .walking, distance: leg.distance, eta: leg.eta, points: leg.points, steps: [])
        }
        let route = try await service.route(from: a, to: b, via: [], activity: .walking)
        let start = try #require(route.navigationSteps.first)
        #expect(route.navigationSteps.map(\.shapeIndex) == [0])
        #expect(start.maneuverInstruction == nil)
    }

    @Test func runningRequestsWalkingAndKeepsPaceRatherThanAppleWalkingETA() async throws {
        let service = MapKitRouteService { start, end, mode in
            #expect(mode == .walking)
            return Self.leg(start, end, returnedMode: .walking)
        }
        let route = try await service.route(from: a, to: b, via: [], activity: .running)
        let pace = Pace.initial(for: .running)
        #expect(route.directDuration(activity: .running, pace: pace) == pace.duration(for: 1_250))
    }

    @Test func stitchesOrderedWaypointsWithoutDoubleCountingJoinCoordinatesOrUsingAppleLoopETA() async throws {
        let calls = Calls()
        let service = MapKitRouteService { start, end, mode in
            #expect(mode == .walking)
            await calls.append(start)
            return Self.leg(start, end, returnedMode: .walking)
        }
        let route = try await service.route(from: a, to: a, via: [b, c], activity: .walking)
        #expect(await calls.points == [a, b, c])
        #expect(route.coordinates.count == 4)
        #expect(route.coordinates.first == route.coordinates.last)
        #expect(route.distanceMeters == 3_750)
        #expect(route.expectedTravelTime == nil)
        #expect(route.navigationSteps.map(\.shapeIndex) == [0, 1, 2])
    }

    @Test func marksOnlyTheInsertedStartWhenAppleProvidesNoStartInstruction() async throws {
        let instruction = "右に曲がって桜通りに入ります"
        let service = MapKitRouteService { start, end, mode in
            let midpoint = Coordinate(latitude: (start.latitude + end.latitude) / 2,
                                      longitude: (start.longitude + end.longitude) / 2)
            let points = [start, midpoint, end].map { coordinate in
                let point = MapKitCoordinates.toMap(coordinate)
                return Coordinate(latitude: point.latitude, longitude: point.longitude)
            }
            return .init(returnedMode: mode, distance: 1_250, eta: 480, points: points,
                         steps: [.init(instruction: instruction, points: Array(points.dropFirst()))])
        }

        let route = try await service.route(from: a, to: b, via: [], activity: .walking)

        #expect(route.navigationSteps.map(\.shapeIndex) == [0, 1])
        #expect(route.navigationSteps.map(\.kind) == [.syntheticStart, nil])
        #expect(route.navigationSteps.last?.instruction == instruction)
    }

    @Test(arguments: [
        (MKError.Code.directionsNotFound, AppError.noRoute),
        (.placemarkNotFound, .noRoute),
        (.loadingThrottled, .mapServiceUnavailable)
    ])
    func distinguishesNoRouteFromTemporaryMapKitFailure(code: MKError.Code, expected: AppError) async {
        let service = MapKitRouteService { _, _, _ in throw MKError(code) }
        await #expect(throws: expected) {
            try await service.route(from: a, to: b, via: [], activity: .cycling)
        }
    }

    @Test func cancellationWinsOverALateMapKitFailure() async {
        let service = MapKitRouteService { _, _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw MKError(.loadingThrottled)
        }
        let request = Task { try await service.route(from: a, to: b, via: [c], activity: .walking) }
        await #expect(throws: CancellationError.self) { try await request.value }
    }

    @Test func rejectsDisconnectedSnapAtWaypoint() async {
        let differentSnap = Coordinate(latitude: b.latitude + 0.0002, longitude: b.longitude)
        let service = MapKitRouteService { start, end, _ in
            Self.leg(start == b ? differentSnap : start, end, returnedMode: .walking)
        }
        await #expect(throws: AppError.noRoute) {
            try await service.route(from: a, to: a, via: [b], activity: .walking)
        }
    }

    @Test func rejectsLoopWithDifferentStartAndEndSnaps() async {
        let differentSnap = Coordinate(latitude: a.latitude + 0.0002, longitude: a.longitude)
        let service = MapKitRouteService { start, end, _ in
            Self.leg(start, end == a ? differentSnap : end, returnedMode: .walking)
        }
        await #expect(throws: AppError.noRoute) {
            try await service.route(from: a, to: a, via: [b], activity: .walking)
        }
    }

    @Test func rejectsGeometrySnappedFarFromRequestedDestination() async {
        let service = MapKitRouteService { start, _, _ in Self.leg(start, a, returnedMode: .cycling) }
        await #expect(throws: AppError.noRoute) {
            try await service.route(from: a, to: b, via: [], activity: .cycling)
        }
    }

    private static func leg(_ start: Coordinate, _ end: Coordinate, returnedMode: MKDirectionsTransportType) -> MapKitRouteService.Leg {
        let points = [start, end].map { coordinate in
            let point = MapKitCoordinates.toMap(coordinate)
            return Coordinate(latitude: point.latitude, longitude: point.longitude)
        }
        return .init(returnedMode: returnedMode, distance: 1_250, eta: 480, points: points,
                     steps: [.init(instruction: "沿道路前行", points: points)])
    }

    private actor Calls {
        private(set) var points: [Coordinate] = []
        func append(_ point: Coordinate) { points.append(point) }
    }
}
