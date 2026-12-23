@preconcurrency import CoreLocation
import Foundation
@preconcurrency import MapKit

struct MapKitRouteService: RouteProvider {
    /// Snapshot of the Apple response (native coordinate space). The returned transport metadata can be
    /// `.automobile` for a cycling request in mainland China; the request is the only mode authority.
    struct Leg: Sendable {
        struct Step: Sendable {
            let instruction: String
            let points: [Coordinate]
        }
        let returnedMode: MKDirectionsTransportType
        let distance: Double
        let eta: TimeInterval
        let points: [Coordinate]
        let steps: [Step]
    }

    typealias Calculate = @Sendable (Coordinate, Coordinate, MKDirectionsTransportType) async throws -> Leg
    private let calculate: Calculate

    /// 转向提示落点的容差（米）：Apple 的步骤锚点离最近的路线点不超过它，才算同一条路上的同一个位置。
    static let stepAnchorMatchDistance: Double = 30

    init(calculate: @escaping Calculate = Self.calculateLeg) {
        self.calculate = calculate
    }

    static func transport(for activity: Activity) -> MKDirectionsTransportType {
        activity == .cycling ? .cycling : .walking
    }

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        let mode = Self.transport(for: activity)
        let points = [origin] + waypoints + [destination]
        var legs: [RawRoute] = []
        for (start, end) in zip(points, points.dropFirst()) {
            try Task.checkCancellation()
            let leg: Leg
            do {
                leg = try await calculate(start, end, mode)
            } catch {
                try Task.checkCancellation()
                switch error {
                case AppError.noRoute, is CancellationError: throw error
                case let error as MKError where error.code == .directionsNotFound || error.code == .placemarkNotFound:
                    throw AppError.noRoute
                default: throw AppError.mapServiceUnavailable
                }
            }
            try Task.checkCancellation()
            legs.append(try Self.translate(leg, from: start, to: end))
        }
        return try Self.stitch(legs, activity: activity, closesLoop: !waypoints.isEmpty && origin == destination)
    }

    @MainActor
    private static func calculateLeg(from: Coordinate, to: Coordinate, mode: MKDirectionsTransportType) async throws -> Leg {
        let request = MKDirections.Request()
        request.source = MapKitCoordinates.mapItem(from)
        request.destination = MapKitCoordinates.mapItem(to)
        request.transportType = mode
        request.requestsAlternateRoutes = false
        let directions = MKDirections(request: request)
        return try await DirectionsCall(directions).run()
    }

    private static func translate(_ leg: Leg, from start: Coordinate, to end: Coordinate) throws -> RawRoute {
        guard leg.distance.isFinite, leg.distance > 0, leg.points.count >= 2,
              leg.points.allSatisfy({ CLLocationCoordinate2DIsValid($0.clLocationCoordinate) }) else { throw AppError.invalidResponse }
        let points = leg.points.map { MapKitCoordinates.fromMap($0.clLocationCoordinate) }
        guard let first = points.first, let last = points.last,
              first.distance(to: start) <= 100, last.distance(to: end) <= 100 else { throw AppError.noRoute }
        var steps: [NavigationStep] = []
        var lowerBound = 0
        for step in leg.steps {
            let instruction = step.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty, let anchor = step.points.first,
                  CLLocationCoordinate2DIsValid(anchor.clLocationCoordinate) else { continue }
            let location = MapKitCoordinates.fromMap(anchor.clLocationCoordinate)
            // Match each instruction at the start of its own Apple step, in travel order.
            guard let index = points.indices.dropFirst(lowerBound).min(by: {
                points[$0].distance(to: location) < points[$1].distance(to: location)
            }), points[index].distance(to: location) <= Self.stepAnchorMatchDistance else { continue }
            lowerBound = index
            guard index < points.count - 1 else { continue }
            if steps.last?.shapeIndex == index {
                let earlier = steps.removeLast()
                if earlier.instruction == instruction { steps.append(earlier); continue }
                steps.append(NavigationStep(shapeIndex: index, instruction: "\(earlier.instruction)，\(instruction)"))
            } else {
                steps.append(NavigationStep(shapeIndex: index, instruction: instruction))
            }
        }
        return RawRoute(distanceMeters: leg.distance, coordinates: points, navigationSteps: steps,
                        expectedTravelTime: leg.eta.isFinite && leg.eta > 0 ? leg.eta : nil)
    }

    static func stitch(_ legs: [RawRoute], activity: Activity, closesLoop: Bool) throws -> RawRoute {
        guard !legs.isEmpty else { throw AppError.noRoute }
        var coordinates: [Coordinate] = []
        var steps: [NavigationStep] = []
        var distance = 0.0
        for (index, leg) in legs.enumerated() {
            guard leg.coordinates.count >= 2, leg.distanceMeters.isFinite, leg.distanceMeters > 0 else { throw AppError.invalidResponse }
            // Never draw an unverified connection across independently snapped legs.
            let repeatsJoin = !coordinates.isEmpty
            if let previous = coordinates.last, previous.distance(to: leg.coordinates[0]) > 1 {
                throw AppError.noRoute
            }
            let offset = coordinates.count - (repeatsJoin ? 1 : 0)
            coordinates.append(contentsOf: leg.coordinates.dropFirst(repeatsJoin ? 1 : 0))
            distance += leg.distanceMeters
            for step in leg.navigationSteps {
                guard leg.coordinates.indices.contains(step.shapeIndex) else { throw AppError.invalidResponse }
                if index < legs.count - 1 {
                    let text = step.instruction.lowercased()
                    if text.contains("到达") || text.contains("抵达") || text.contains("arriv") { continue }
                }
                steps.append(NavigationStep(shapeIndex: step.shapeIndex + offset, instruction: step.instruction, kind: step.kind))
            }
        }
        if closesLoop {
            guard let first = coordinates.first, let last = coordinates.last, first.distance(to: last) <= 1 else {
                throw AppError.noRoute
            }
            coordinates[coordinates.count - 1] = first
        }
        guard distance.isFinite else { throw AppError.invalidResponse }
        if steps.first?.shapeIndex != 0 {
            steps.insert(NavigationStep(shapeIndex: 0, instruction: "开始\(activity.title)导航，沿路线前进", kind: .syntheticStart), at: 0)
        }
        return RawRoute(distanceMeters: distance, coordinates: coordinates, navigationSteps: steps,
                        expectedTravelTime: legs.count == 1 ? legs[0].expectedTravelTime : nil)
    }
}

/// Bridge one request with cancellation and a deadline. Finish exactly once even if a cancelled
/// MapKit callback arrives late. Each leg/candidate owns a distinct MKDirections instance.
@MainActor
private final class DirectionsCall {
    private let directions: MKDirections
    private var continuation: CheckedContinuation<MapKitRouteService.Leg, any Error>?
    private var timeout: Task<Void, Never>?

    init(_ directions: MKDirections) { self.directions = directions }

    func run() async throws -> MapKitRouteService.Leg {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    self?.finish(.failure(AppError.mapServiceUnavailable), cancel: true)
                }
                directions.calculate { [weak self] response, error in
                    let result: Result<MapKitRouteService.Leg, any Error>
                    if let error { result = .failure(error) }
                    else if let route = response?.routes.first {
                        result = .success(MapKitRouteService.Leg(
                            returnedMode: route.transportType, distance: route.distance, eta: route.expectedTravelTime,
                            points: Self.points(on: route.polyline),
                            steps: route.steps.map { .init(instruction: $0.instructions, points: Self.points(on: $0.polyline)) }
                        ))
                    } else { result = .failure(AppError.noRoute) }
                    Task { @MainActor in self?.finish(result) }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError()), cancel: true) }
        }
    }

    private nonisolated static func points(on line: MKPolyline) -> [Coordinate] {
        var values = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
        guard !values.isEmpty else { return [] }
        line.getCoordinates(&values, range: NSRange(location: 0, length: values.count))
        return values.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private func finish(_ result: Result<MapKitRouteService.Leg, any Error>, cancel: Bool = false) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        if cancel { directions.cancel() }
        continuation.resume(with: result)
    }
}
