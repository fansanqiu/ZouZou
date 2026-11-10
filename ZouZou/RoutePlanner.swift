import CoreLocation
import Foundation

struct RoutePlanner: Sendable {
    static let durationTolerance = 0.10
    static let minimumTolerance: TimeInterval = 5 * 60
    static let maximumRepeatedSegmentRatio = 0.05
    static let maximumGeometryOverlap = 0.70

    let routing: any RouteProvider

    init(routing: any RouteProvider = ValhallaService()) {
        self.routing = routing
    }

    func plan(
        origin: Coordinate,
        destination: Coordinate,
        activity: Activity,
        pace: Pace,
        targetDuration: TimeInterval,
        excludingSignatures: Set<String> = [],
        direct knownDirect: RawRoute? = nil
    ) async throws -> RoutePlan {
        let direct: RawRoute
        if let knownDirect {
            direct = knownDirect
        } else {
            direct = try await directRoute(origin: origin, destination: destination, activity: activity)
        }
        var rawRoutes = [direct]

        let directDuration = pace.duration(for: direct.distanceMeters)
        if targetDuration > directDuration {
            let candidates = waypoints(
                origin: origin,
                destination: destination,
                directDistance: direct.distanceMeters,
                desiredDistance: targetDistance(pace: pace, duration: targetDuration)
            )
            await withTaskGroup(of: RawRoute?.self) { group in
                for waypoint in candidates {
                    group.addTask {
                        try? await routing.route(from: origin, to: destination, via: [waypoint], activity: activity)
                    }
                }
                for await route in group {
                    if let route { rawRoutes.append(route) }
                }
            }
        }

        let candidates = rawRoutes.map { raw in
            RouteCandidate(
                distanceMeters: raw.distanceMeters,
                durationSeconds: pace.duration(for: raw.distanceMeters),
                coordinates: raw.coordinates,
                navigationSteps: raw.navigationSteps,
                detourRatio: raw.distanceMeters / direct.distanceMeters,
                repeatedSegmentRatio: repeatedSegmentRatio(raw.coordinates)
            )
        }
        return try Self.select(
            candidates: candidates,
            targetDuration: targetDuration,
            excludingSignatures: excludingSignatures
        )
    }

    /// 只求直达路线，用来得到直达预计耗时（计算时长下限）；结果可传回 `plan(direct:)` 复用。
    func directRoute(origin: Coordinate, destination: Coordinate, activity: Activity) async throws -> RawRoute {
        try await routing.route(from: origin, to: destination, activity: activity)
    }

    static func select(
        candidates: [RouteCandidate],
        targetDuration: TimeInterval,
        excludingSignatures: Set<String> = []
    ) throws -> RoutePlan {
        guard let direct = candidates.first else { throw AppError.noRoute }
        let eligible = candidates.filter { $0.repeatedSegmentRatio <= maximumRepeatedSegmentRatio }
        guard !eligible.isEmpty else { throw AppError.noRoute }
        let fresh = eligible.filter { !excludingSignatures.contains(routeSignature(for: $0)) }
        let available = fresh.isEmpty ? eligible : fresh
        let tolerance = max(minimumTolerance, targetDuration * durationTolerance)
        let matching = available.filter { abs($0.durationSeconds - targetDuration) <= tolerance }

        let ranked: [RouteCandidate]
        let match: RouteMatch
        if !matching.isEmpty {
            ranked = matching.sorted {
                (abs($0.durationSeconds - targetDuration), $0.detourRatio, $0.repeatedSegmentRatio) <
                (abs($1.durationSeconds - targetDuration), $1.detourRatio, $1.repeatedSegmentRatio)
            }
            match = .matched
        } else {
            ranked = available.sorted {
                (abs($0.durationSeconds - targetDuration), $0.detourRatio, $0.repeatedSegmentRatio) <
                (abs($1.durationSeconds - targetDuration), $1.detourRatio, $1.repeatedSegmentRatio)
            }
            match = ranked[0].id == direct.id ? .direct : .closest
        }

        let remaining = available
            .filter { $0.id != ranked[0].id }
            .sorted(by: rankedBefore(targetDuration: targetDuration))
        var routes = [ranked[0]]
        var overlapping: [RouteCandidate] = []
        for route in remaining {
            if routes.allSatisfy({ geometryOverlap($0, route) < maximumGeometryOverlap }) {
                routes.append(route)
            } else {
                overlapping.append(route)
            }
        }
        if routes.count < 3 { routes.append(contentsOf: overlapping.prefix(3 - routes.count)) }
        return RoutePlan(routes: Array(routes.prefix(3)), recommendedRouteID: ranked[0].id, match: match)
    }

    static func routeSignature(for route: RouteCandidate) -> String {
        guard !route.coordinates.isEmpty else {
            return "empty:\(Int(route.distanceMeters.rounded())):\(Int(route.durationSeconds.rounded()))"
        }
        let count = min(24, route.coordinates.count)
        return (0..<count).map { index in
            let point = route.coordinates[index * (route.coordinates.count - 1) / max(1, count - 1)]
            return "\(Int((point.latitude * 10_000).rounded())),\(Int((point.longitude * 10_000).rounded()))"
        }.joined(separator: ";")
    }

    private static func rankedBefore(targetDuration: TimeInterval) -> (RouteCandidate, RouteCandidate) -> Bool {
        {
            (abs($0.durationSeconds - targetDuration), $0.detourRatio, $0.repeatedSegmentRatio) <
            (abs($1.durationSeconds - targetDuration), $1.detourRatio, $1.repeatedSegmentRatio)
        }
    }

    private static func geometryOverlap(_ lhs: RouteCandidate, _ rhs: RouteCandidate) -> Double {
        func cells(_ route: RouteCandidate) -> Set<String> {
            Set(route.coordinates.map { "\(Int($0.latitude * 10_000)),\(Int($0.longitude * 10_000))" })
        }
        let a = cells(lhs)
        let b = cells(rhs)
        guard min(a.count, b.count) > 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    private func targetDistance(pace: Pace, duration: TimeInterval) -> Double {
        switch pace.activity {
        case .running: duration / 60 / pace.value * 1_000
        case .cycling: duration / 3_600 * pace.value * 1_000
        }
    }

    func waypoints(origin: Coordinate, destination: Coordinate, directDistance: Double, desiredDistance: Double) -> [Coordinate] {
        var random = SystemRandomNumberGenerator()
        return waypoints(
            origin: origin,
            destination: destination,
            directDistance: directDistance,
            desiredDistance: desiredDistance,
            using: &random
        )
    }

    func waypoints<R: RandomNumberGenerator>(
        origin: Coordinate,
        destination: Coordinate,
        directDistance: Double,
        desiredDistance: Double,
        using random: inout R
    ) -> [Coordinate] {
        let candidateDistance = max(directDistance, desiredDistance)
        let straightDistance = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        let offset = 0.5 * sqrt(max(0, candidateDistance * candidateDistance - straightDistance * straightDistance))
        guard offset >= 100 else { return [] }

        // ponytail: midpoint offsets are a local-route heuristic; replace with graph isochrone intersections when route quality data warrants it.
        let midpoint = Coordinate(
            latitude: (origin.latitude + destination.latitude) / 2,
            longitude: (origin.longitude + destination.longitude) / 2
        )
        let bearing = initialBearing(from: origin, to: destination)
        let sides = [1.0, -1.0, Bool.random(using: &random) ? 1.0 : -1.0]
        return sides.enumerated().map { index, side in
            let angle = Double.random(in: 65...115, using: &random)
            let maximumScale = index == 2 ? 1.0 : 0.95
            let scale = Double.random(in: 0.75...maximumScale, using: &random)
            return destinationPoint(
                from: midpoint,
                bearingDegrees: bearing + side * angle,
                distanceMeters: offset * scale
            )
        }
    }

    private func initialBearing(from start: Coordinate, to end: Coordinate) -> Double {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let deltaLongitude = (end.longitude - start.longitude) * .pi / 180
        let y = sin(deltaLongitude) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLongitude)
        return atan2(y, x) * 180 / .pi
    }

    private func destinationPoint(from start: Coordinate, bearingDegrees: Double, distanceMeters: Double) -> Coordinate {
        let radius = 6_371_000.0
        let angularDistance = distanceMeters / radius
        let bearing = bearingDegrees * .pi / 180
        let latitude = start.latitude * .pi / 180
        let longitude = start.longitude * .pi / 180
        let resultLatitude = asin(sin(latitude) * cos(angularDistance) + cos(latitude) * sin(angularDistance) * cos(bearing))
        let resultLongitude = longitude + atan2(
            sin(bearing) * sin(angularDistance) * cos(latitude),
            cos(angularDistance) - sin(latitude) * sin(resultLatitude)
        )
        return Coordinate(latitude: resultLatitude * 180 / .pi, longitude: resultLongitude * 180 / .pi)
    }

    private func repeatedSegmentRatio(_ coordinates: [Coordinate]) -> Double {
        guard coordinates.count > 1 else { return 0 }
        var seen = Set<String>()
        var repeated = 0
        for (a, b) in zip(coordinates, coordinates.dropFirst()) {
            let first = "\(Int(a.latitude * 100_000)),\(Int(a.longitude * 100_000))"
            let second = "\(Int(b.latitude * 100_000)),\(Int(b.longitude * 100_000))"
            let key = first < second ? "\(first)|\(second)" : "\(second)|\(first)"
            if !seen.insert(key).inserted { repeated += 1 }
        }
        return Double(repeated) / Double(coordinates.count - 1)
    }
}
