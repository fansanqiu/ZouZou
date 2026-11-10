import CoreLocation
import Foundation

struct RoutePlanner: Sendable {
    static let durationTolerance = 0.10
    static let minimumTolerance: TimeInterval = 5 * 60
    static let maximumRepeatedSegmentRatio = 0.05
    static let maximumGeometryOverlap = 0.70
    /// 终点离起点不到这个距离时视为绕圈。
    static let loopRadius: Double = 200
    /// 绕圈时的时长下限（分钟）：滚轮最低档。
    static let loopMinimumMinutes = TargetDuration.options[0]
    /// 绕圈中间点到起点的距离 = 目标距离 × 该系数（再乘 0.9–1.1 的扰动）。
    /// 等边三角形周长为 3r，按道路绕行约 1.33 倍折算，取 0.25。
    static let loopOffsetRatio = 0.25

    /// 两点距离小于 `loopRadius` 时视为绕圈。
    static func isLoop(origin: Coordinate, destination: Coordinate) -> Bool {
        CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude)) < loopRadius
    }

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
        // 绕圈：剩余目标时长足以绕圈时按绕圈规划，否则按直达规则返回终点（导航重算时即起点）。
        if Self.isLoop(origin: origin, destination: destination),
           targetDuration >= TimeInterval(Self.loopMinimumMinutes * 60) {
            return try await planLoop(
                origin: origin,
                destination: destination,
                activity: activity,
                pace: pace,
                targetDuration: targetDuration,
                excludingSignatures: excludingSignatures
            )
        }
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

    /// 绕圈规划：每条候选 1 次带两个中间点的请求（最多 3 次），不发直达请求。中间点围绕终点（即起点）生成。
    private func planLoop(
        origin: Coordinate,
        destination: Coordinate,
        activity: Activity,
        pace: Pace,
        targetDuration: TimeInterval,
        excludingSignatures: Set<String>
    ) async throws -> RoutePlan {
        let desired = targetDistance(pace: pace, duration: targetDuration)
        var random = SystemRandomNumberGenerator()
        let pairs = loopWaypoints(origin: destination, desiredDistance: desired, using: &random)
        var rawRoutes: [RawRoute] = []
        await withTaskGroup(of: RawRoute?.self) { group in
            for pair in pairs {
                group.addTask {
                    try? await routing.route(from: origin, to: destination, via: pair, activity: activity)
                }
            }
            for await route in group {
                if let route { rawRoutes.append(route) }
            }
        }
        let candidates = rawRoutes.map { raw in
            RouteCandidate(
                distanceMeters: raw.distanceMeters,
                durationSeconds: pace.duration(for: raw.distanceMeters),
                coordinates: raw.coordinates,
                navigationSteps: raw.navigationSteps,
                detourRatio: raw.distanceMeters / max(1, desired),
                repeatedSegmentRatio: repeatedSegmentRatio(raw.coordinates)
            )
        }
        return try Self.select(
            candidates: candidates,
            targetDuration: targetDuration,
            excludingSignatures: excludingSignatures,
            includesDirect: false
        )
    }

    /// 绕圈中间点：三条候选，每条两个点，与起点组成三角形。
    /// 三条候选朝向相隔 120°（各加 ±12° 扰动），两点各偏离朝向 25°–35°，到起点的距离为目标距离 × `loopOffsetRatio` × 0.9–1.1。
    func loopWaypoints<R: RandomNumberGenerator>(
        origin: Coordinate,
        desiredDistance: Double,
        using random: inout R
    ) -> [[Coordinate]] {
        let base = Double.random(in: 0..<360, using: &random)
        return (0..<3).map { index in
            let heading = base + Double(index) * 120 + Double.random(in: -12...12, using: &random)
            let halfSpread = Double.random(in: 25...35, using: &random)
            let distance = desiredDistance * Self.loopOffsetRatio * Double.random(in: 0.9...1.1, using: &random)
            return [heading - halfSpread, heading + halfSpread].map {
                destinationPoint(from: origin, bearingDegrees: $0, distanceMeters: distance)
            }
        }
    }

    /// 只求直达路线，用来得到直达预计耗时（计算时长下限）；结果可传回 `plan(direct:)` 复用。
    func directRoute(origin: Coordinate, destination: Coordinate, activity: Activity) async throws -> RawRoute {
        try await routing.route(from: origin, to: destination, activity: activity)
    }

    static func select(
        candidates: [RouteCandidate],
        targetDuration: TimeInterval,
        excludingSignatures: Set<String> = [],
        includesDirect: Bool = true
    ) throws -> RoutePlan {
        // 包含直达路线时它是第一条候选；绕圈没有直达路线，匹配状态只有"达到目标"和"最接近目标"。
        guard let first = candidates.first else { throw AppError.noRoute }
        let directID = includesDirect ? first.id : nil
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
            match = ranked[0].id == directID ? .direct : .closest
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
