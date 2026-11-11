import Foundation
#if !targetEnvironment(simulator)
@preconcurrency import AMapSearchKit

struct AMapPlaceService: PlaceSearching, NearbyPlaceSearching {
    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        guard case .places(let places) = try await AMapRequest.perform(.search(query, coordinate)) else { throw AppError.invalidResponse }
        guard let coordinate else { return places }
        return places.sorted { $0.coordinate.distance(to: coordinate) < $1.coordinate.distance(to: coordinate) }
    }

    func places(near coordinate: Coordinate) async throws -> [Place] {
        async let response = AMapRequest.perform(.nearby(coordinate))
        async let address = AMapRequest.perform(.address(coordinate))
        guard case .places(let places) = try await response else { throw AppError.invalidResponse }
        let nearby = MapKitPlaceService.nearbyList(places, around: coordinate)
        var name = nearby.first.flatMap { $0.coordinate.distance(to: coordinate) <= 100 ? $0.name : nil } ?? Place.unnamedPinName
        if case .address(let value) = try? await address, !value.isEmpty { name = value }
        return [Place.pin(at: coordinate, name: name)] + nearby
    }
}

struct AMapRouteService: RouteProvider {
    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        let points = [origin] + waypoints + [destination]
        var legs: [RawRoute] = []
        // 步骑行接口只接收起终点；中间点按顺序分段算路，取消和任一段失败都终止整条候选。
        for (start, end) in zip(points, points.dropFirst()) {
            try Task.checkCancellation()
            guard case .route(let leg) = try await AMapRequest.perform(.route(start, end, activity)) else { throw AppError.invalidResponse }
            guard let first = leg.coordinates.first, let last = leg.coordinates.last,
                  first.distance(to: start) <= 100, last.distance(to: end) <= 100 else { throw AppError.noRoute }
            legs.append(leg)
        }
        return try AMapRouteGeometry.merge(legs, activity: activity)
    }
}

#endif

enum AMapRouteGeometry {
    static func decode(_ polyline: String) throws -> [Coordinate] {
        let points = try polyline.split(separator: ";", omittingEmptySubsequences: false).map { value in
            let pair = value.split(separator: ",", omittingEmptySubsequences: false)
            guard pair.count == 2, let longitude = Double(pair[0]), let latitude = Double(pair[1]),
                  latitude.isFinite, longitude.isFinite, (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                throw AppError.invalidResponse
            }
            return ChinaCoordinates.toWGS(Coordinate(latitude: latitude, longitude: longitude))
        }
        guard !points.isEmpty else { throw AppError.invalidResponse }
        return points
    }

    static func merge(_ legs: [RawRoute], activity: Activity) throws -> RawRoute {
        guard !legs.isEmpty else { throw AppError.noRoute }
        var coordinates: [Coordinate] = []
        var steps = [NavigationStep(shapeIndex: 0, instruction: "开始\(activity.title)导航，沿路线前进")]
        var distance = 0.0
        for (index, leg) in legs.enumerated() {
            guard leg.coordinates.count >= 2, leg.distanceMeters.isFinite, leg.distanceMeters > 0 else { throw AppError.invalidResponse }
            if let previous = coordinates.last, let next = leg.coordinates.first, previous.distance(to: next) > 60 {
                throw AppError.noRoute
            }
            let duplicatesJoin = coordinates.last == leg.coordinates.first
            let offset = coordinates.count - (duplicatesJoin ? 1 : 0)
            coordinates.append(contentsOf: leg.coordinates.dropFirst(duplicatesJoin ? 1 : 0))
            distance += leg.distanceMeters
            for step in leg.navigationSteps {
                guard leg.coordinates.indices.contains(step.shapeIndex) else { throw AppError.invalidResponse }
                // 中间点只用于选路，不播报为最终目的地。
                if index < legs.count - 1, step.instruction.contains("到达") { continue }
                steps.append(NavigationStep(shapeIndex: step.shapeIndex + offset, instruction: step.instruction))
            }
        }
        steps.append(NavigationStep(shapeIndex: coordinates.count - 1, instruction: "已到达目的地"))
        return RawRoute(distanceMeters: distance, coordinates: coordinates, navigationSteps: steps)
    }
}

#if !targetEnvironment(simulator)
/// 每次查询使用独立 delegate，避免搜索与并发候选路线覆盖彼此的回调。
@MainActor
private final class AMapRequest: NSObject, @preconcurrency AMapSearchDelegate {
    enum Query: Sendable {
        case search(String, Coordinate?)
        case nearby(Coordinate)
        case address(Coordinate)
        case route(Coordinate, Coordinate, Activity)
    }

    enum Output: Sendable {
        case places([Place])
        case address(String)
        case route(RawRoute)
    }

    private static var nextRequest = Date.distantPast
    private var api: AMapSearchAPI?
    private var continuation: CheckedContinuation<Output, any Error>?
    private var timeout: Task<Void, Never>?

    static func perform(_ query: Query) async throws -> Output {
        try Task.checkCancellation()
        try AMapConfiguration.prepare()
        // 个人 Key 默认 3 QPS；统一预留时隙，让搜索与分段路线合计保持在每秒 2.5 次以内。
        while nextRequest > Date() {
            try await Task.sleep(for: .seconds(max(0, nextRequest.timeIntervalSinceNow)))
        }
        try Task.checkCancellation()
        nextRequest = Date().addingTimeInterval(0.4)
        let operation = AMapRequest()
        return try await operation.run(query)
    }

    private func run(_ query: Query) async throws -> Output {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                api = AMapSearchAPI()
                guard let api else { finish(.failure(AppError.invalidResponse)); return }
                api.delegate = self
                api.timeout = 20
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(25)) } catch { return }
                    self?.finish(.failure(URLError(.timedOut)))
                }
                switch query {
                case .search(let text, let center):
                    let request = AMapPOIKeywordsSearchRequest()
                    request.keywords = text
                    request.offset = 20
                    request.location = center.map(Self.point)
                    api.aMapPOIKeywordsSearch(request)
                case .nearby(let center):
                    let request = AMapPOIAroundSearchRequest()
                    request.location = Self.point(center)
                    request.radius = 300
                    request.offset = 25
                    request.types = "150500|120300|120200|050000"
                    request.sortrule = 0
                    api.aMapPOIAroundSearch(request)
                case .address(let center):
                    let request = AMapReGeocodeSearchRequest()
                    request.location = Self.point(center)
                    request.radius = 100
                    api.aMapReGoecodeSearch(request)
                case .route(let start, let end, let activity):
                    if activity == .running {
                        let request = AMapWalkingRouteSearchRequest()
                        request.origin = Self.point(start)
                        request.destination = Self.point(end)
                        request.showFieldsType = [.polyline, .navi]
                        api.aMapWalkingRouteSearch(request)
                    } else {
                        let request = AMapRidingRouteSearchRequest()
                        request.origin = Self.point(start)
                        request.destination = Self.point(end)
                        request.showFieldsType = [.polyline, .navi]
                        api.aMapRidingRouteSearch(request)
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private static func point(_ value: Coordinate) -> AMapGeoPoint {
        let gcj = ChinaCoordinates.toGCJ(value)
        return AMapGeoPoint.location(withLatitude: CGFloat(gcj.latitude), longitude: CGFloat(gcj.longitude))
    }

    private func finish(_ result: Result<Output, any Error>) {
        guard let pending = continuation else { return }
        continuation = nil
        timeout?.cancel()
        timeout = nil
        api?.delegate = nil
        api?.cancelAllRequests()
        api = nil
        pending.resume(with: result)
    }

    func aMapSearchRequest(_ request: Any!, didFailWithError error: (any Error)!) {
        let code = (error as NSError?)?.code ?? -1
        finish(.failure(AppError.invalidInput("高德服务请求失败（错误码 \(code)），请检查 Key、配额或网络。")))
    }

    func onPOISearchDone(_ request: AMapPOISearchBaseRequest!, response: AMapPOISearchResponse!) {
        let places = (response?.pois ?? []).compactMap { poi -> Place? in
            guard let name = poi.name, !name.isEmpty, let point = poi.location else { return nil }
            let coordinate = ChinaCoordinates.toWGS(Coordinate(latitude: Double(point.latitude), longitude: Double(point.longitude)))
            let code = poi.typecode ?? ""
            let category: PlaceCategory? = code.hasPrefix("1505") ? .subway : code.hasPrefix("1203") ? .residential : code.hasPrefix("1202") ? .office : code.hasPrefix("05") ? .restaurant : nil
            return Place(id: poi.uid ?? "\(name)-\(coordinate)", name: name, subtitle: poi.address ?? "", coordinate: coordinate, category: category)
        }
        finish(.success(.places(places)))
    }

    func onReGeocodeSearchDone(_ request: AMapReGeocodeSearchRequest!, response: AMapReGeocodeSearchResponse!) {
        finish(.success(.address(response?.regeocode?.formattedAddress ?? "")))
    }

    func onRouteSearchDone(_ request: AMapRouteSearchBaseRequest!, response: AMapRouteSearchResponse!) {
        do {
            guard let path = response?.route?.paths?.first, path.distance > 0 else { throw AppError.noRoute }
            var coordinates: [Coordinate] = []
            var steps: [NavigationStep] = []
            for step in path.steps ?? [] {
                let points = try AMapRouteGeometry.decode(step.polyline ?? "")
                if let previous = coordinates.last, let next = points.first, previous.distance(to: next) > 60 { throw AppError.noRoute }
                let duplicate = coordinates.last == points.first
                let index = max(0, coordinates.count - (duplicate ? 1 : 0))
                coordinates.append(contentsOf: points.dropFirst(duplicate ? 1 : 0))
                if let instruction = step.instruction, !instruction.isEmpty {
                    steps.append(NavigationStep(shapeIndex: index, instruction: instruction))
                }
            }
            guard coordinates.count >= 2 else { throw AppError.invalidResponse }
            finish(.success(.route(RawRoute(distanceMeters: Double(path.distance), coordinates: coordinates, navigationSteps: steps))))
        } catch { finish(.failure(error)) }
    }
}

#endif
