@preconcurrency import CoreLocation
import Foundation
@preconcurrency import MapKit
import Observation

@MainActor
@Observable
final class LocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private(set) var coordinate: Coordinate?
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var accuracyAuthorization: CLAccuracyAuthorization
    private(set) var locationServicesEnabled = true
    private(set) var errorMessage: String?
    @ObservationIgnored private var plannerAccess: PlannerLocationAccess
    @ObservationIgnored private let queryLocationServicesEnabled: @Sendable () -> Bool
    /// 最近一次后台查询；测试等它完成。
    @ObservationIgnored private(set) var locationServicesTask: Task<Void, Never>?

    /// 定位状态：未决定、已拒绝、受限、服务关闭、模糊位置、精确位置。
    var state: LocationState {
        guard locationServicesEnabled else { return .servicesOff }
        return switch authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        default: accuracyAuthorization == .fullAccuracy ? .precise(coordinate) : .approximate(coordinate)
        }
    }

    init(
        manager: CLLocationManager = CLLocationManager(),
        locationServicesEnabled: @escaping @Sendable () -> Bool = { CLLocationManager.locationServicesEnabled() }
    ) {
        self.manager = manager
        self.queryLocationServicesEnabled = locationServicesEnabled
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        plannerAccess = PlannerLocationAccess(authorization: manager.authorizationStatus, accuracy: manager.accuracyAuthorization)
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // 起点要跟上实际位置：位置移动超过 5 米才回报，避免无谓刷新。
        manager.distanceFilter = 5
        refreshUpdates()
        refreshLocationServicesEnabled()
    }

    /// 后台查询系统定位服务总开关：Core Location 提示该查询可能阻塞主线程。
    /// 授权变化、回到前台、进入首页时调用。
    func refreshLocationServicesEnabled() {
        locationServicesTask?.cancel()
        let query = queryLocationServicesEnabled
        locationServicesTask = Task { [weak self] in
            let enabled = await Task.detached { query() }.value
            guard !Task.isCancelled else { return }
            self?.locationServicesEnabled = enabled
        }
    }

    // The prompt completion can precede our delegate update. Remember when access changed
    // so even another tap cannot use an approximate fix still held by MapKit.
    func currentPlannerAccess(at now: Date = .now) -> PlannerLocationAccess {
        plannerAccess.update(authorization: manager.authorizationStatus, accuracy: manager.accuracyAuthorization, at: now)
        return plannerAccess
    }

    var plannerAccuracyAuthorization: CLAccuracyAuthorization { manager.accuracyAuthorization }

    func requestPlannerAuthorization() {
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func requestPlannerPreciseAuthorization(completion: @escaping @MainActor () -> Void) {
        guard Self.shouldUpdate(authorization: manager.authorizationStatus),
              manager.accuracyAuthorization == .reducedAccuracy else {
            completion()
            return
        }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "PlannerRecenter") { _ in
            // A nil error only means the user answered; it does not imply they granted access.
            Task { @MainActor in completion() }
        }
    }

    /// 只在用户真正需要当前位置时才弹系统授权（首次点「回到当前位置」或「去这里」），冷启动不主动索取。
    func requestAuthorizationIfNeeded() {
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    private func refreshUpdates() {
        if Self.shouldUpdate(authorization: manager.authorizationStatus) {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
            coordinate = nil
        }
    }

    static func shouldUpdate(authorization: CLAuthorizationStatus) -> Bool {
        authorization == .authorizedAlways || authorization == .authorizedWhenInUse
    }

    func clearError() {
        errorMessage = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        _ = currentPlannerAccess()
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        refreshUpdates()
        refreshLocationServicesEnabled()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard Self.shouldUpdate(authorization: manager.authorizationStatus),
              let value = locations.last else { return }
        coordinate = Coordinate(latitude: value.coordinate.latitude, longitude: value.coordinate.longitude)
        errorMessage = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code != .locationUnknown else { return }
        errorMessage = error.localizedDescription
    }
}

struct PlannerLocationAccess: Equatable {
    private(set) var authorization: CLAuthorizationStatus
    private(set) var accuracy: CLAccuracyAuthorization
    private(set) var changedAt: Date?

    init(authorization: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization) {
        self.authorization = authorization
        self.accuracy = accuracy
    }

    var isPrecise: Bool {
        (authorization == .authorizedAlways || authorization == .authorizedWhenInUse) && accuracy == .fullAccuracy
    }

    mutating func update(authorization: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization, at now: Date) {
        guard self.authorization != authorization || self.accuracy != accuracy else { return }
        self.authorization = authorization
        self.accuracy = accuracy
        changedAt = now
    }
}

/// One native blue-dot snapshot, only for a camera action. Its coordinate is already in map space.
struct PlannerLocationFix {
    let coordinate: CLLocationCoordinate2D
    let timestamp: Date
    let horizontalAccuracy: CLLocationAccuracy

    init?(coordinate: CLLocationCoordinate2D, location: CLLocation) {
        guard CLLocationCoordinate2DIsValid(coordinate), CLLocationCoordinate2DIsValid(location.coordinate) else { return nil }
        self.coordinate = coordinate
        timestamp = location.timestamp
        horizontalAccuracy = location.horizontalAccuracy
    }
}

/// A per-tap lifecycle shared by the UI and the one-shot camera command. An old
/// async result cannot advance a different request or survive cancellation.
struct PlannerLocationRequest: Equatable {
    enum Phase: Equatable {
        case checkingServices, awaitingAuthorization, awaitingPreciseAuthorization, preciseAuthorizationResolved
        case refreshing, applying
    }
    private(set) var id: UUID?
    private(set) var phase: Phase?
    /// A blue dot this recent is used at once; an older one moves the map first, then a newer one corrects it.
    static let cachedFixAge: TimeInterval = 30
    /// The map has moved to an old pre-tap fix and waits, quietly, for a newer one.
    private(set) var isCorrecting = false
    /// A snapshot older than the tap comes from a position the user has not left yet.
    static func isPreTap(_ fix: PlannerLocationFix, tappedAt: Date) -> Bool { fix.timestamp < tappedAt }
    private(set) var tappedAt: Date?
    /// The blue dot's own accuracy ring. Indoors or on Wi-Fi-only fixes it is often 100 to 500 m; a
    /// larger ring is not a place to move the map to.
    static let maxAccuracy: CLLocationAccuracy = 1_000
    /// A real phone's blue-dot timestamp can run a second or so ahead of its own clock; that is not a
    /// future fix. Beyond this much it is.
    static let clockSkew: TimeInterval = 5
    /// Accuracy of the last snapshot refused only for being too coarse, so a timeout can say so.
    private(set) var coarseAccuracy: CLLocationAccuracy?
    private var tapAccess: PlannerLocationAccess?
    private var freshOnlySince: Date?

    mutating func begin(at now: Date, access: PlannerLocationAccess) -> UUID? {
        guard id == nil else { return nil }
        let id = UUID()
        self.id = id
        phase = .checkingServices
        tappedAt = now
        tapAccess = access
        return id
    }

    @discardableResult mutating func advance(_ id: UUID, to next: Phase) -> Bool {
        guard self.id == id else { return false }
        switch (phase, next) {
        case (.checkingServices, .awaitingAuthorization),
             (.awaitingAuthorization, .awaitingPreciseAuthorization),
             (.awaitingPreciseAuthorization, .preciseAuthorizationResolved):
            phase = next
            return true
        default: return false
        }
    }

    mutating func startRefreshing(_ id: UUID, access: PlannerLocationAccess, at now: Date) -> Bool {
        guard self.id == id, access.isPrecise,
              phase == .awaitingAuthorization || phase == .preciseAuthorizationResolved else { return false }
        // For a stable, already-authorized tap, fixes delivered during the async services
        // check count as post-tap. After a permission prompt, wait for a genuinely new fix.
        if tapAccess != access || phase == .preciseAuthorizationResolved { freshOnlySince = now }
        phase = .refreshing
        return true
    }

    mutating func claim(_ id: UUID, fix: PlannerLocationFix, access: PlannerLocationAccess, at now: Date) -> Bool {
        guard self.id == id, phase == .refreshing, let tappedAt, access.isPrecise,
              access.changedAt.map({ fix.timestamp >= $0 }) ?? true else { return false }
        if let freshOnlySince, fix.timestamp < freshOnlySince { return false }
        if (0...Self.maxAccuracy).contains(fix.horizontalAccuracy) == false {
            if fix.horizontalAccuracy > Self.maxAccuracy { coarseAccuracy = fix.horizontalAccuracy }
            return false
        }
        coarseAccuracy = nil
        if Self.isPreTap(fix, tappedAt: tappedAt) {
            // Standing still stops the blue dot from updating, so an old snapshot is the current
            // position rather than a wrong one: moving produces a new delivery. Only its accuracy
            // has to be believable.
            guard access == tapAccess, !isCorrecting else { return false }
            if now.timeIntervalSince(fix.timestamp) > Self.cachedFixAge {
                isCorrecting = true
                return true
            }
        } else {
            let age = now.timeIntervalSince(fix.timestamp)
            guard (-Self.clockSkew...15).contains(age) else { return false }
        }
        phase = .applying
        return true
    }

    mutating func cancel() { self = Self() }
}

/// 路线提供者：输入起点、终点、有序中间点列表和运动方式，返回一条原始路线。
/// 中间点为空列表表示直达请求。
protocol RouteProvider: Sendable {
    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute
}

extension RouteProvider {
    func route(from origin: Coordinate, to destination: Coordinate, activity: Activity) async throws -> RawRoute {
        try await route(from: origin, to: destination, via: [], activity: activity)
    }
}

/// 地点搜索：输入查询文本和可选的附近坐标，返回地点列表。
protocol PlaceSearching: Sendable {
    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place]
    func namePin(at coordinate: Coordinate) async throws -> String
}

extension PlaceSearching {
    func namePin(at coordinate: Coordinate) async throws -> String { Place.unnamedPinName }
}

/// 定位状态：规划页面状态的输入。模糊位置和精确位置附带当前坐标（可能暂时为空）。
enum LocationState: Equatable, Sendable {
    case notDetermined
    case denied
    case restricted
    /// iOS 的定位服务总开关关闭：所有 App 都拿不到位置，与权限被拒是两件事。
    case servicesOff
    case approximate(Coordinate?)
    case precise(Coordinate?)
}

/// Apple MapKit 的地点搜索与附近地点。MapKit 在中国大陆按 GCJ-02 解释输入、返回 GCJ-02，
/// 坐标转换只在这里完成，领域模型始终是 WGS-84。
struct MapKitPlaceService: PlaceSearching {

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        let region = coordinate.map {
            MKCoordinateRegion(
                center: MapKitCoordinates.toMap($0),
                latitudinalMeters: 20_000,
                longitudinalMeters: 20_000
            )
        }
        let places = try await Self.localSearch(query: query, region: region, resultTypes: [.pointOfInterest, .address])
        guard let coordinate else { return places }
        return places.sorted { $0.coordinate.distance(to: coordinate) < $1.coordinate.distance(to: coordinate) }
    }

    /// 反向地理编码结果中与命名有关的字段。
    struct GeocodedName: Equatable, Sendable {
        /// 地图服务给的名称：可能是道路门牌，也可能只是区县名（如"Pudong"）。
        var name: String?
        /// 不含国家的单行地址，如"No.2519 Jinke Road, Shanghai"；只到城市一级时只有城市名。
        var singleLineAddress: String?
        var cityName: String?
    }

    /// 大头针所在位置的名称：优先用道路、POI 或地点名；取不到时为"地图上的位置"。
    static func pinName(geocoded: GeocodedName?) -> String {
        if let geocoded, let name = geocoded.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
           isStreetLevel(geocoded) {
            return name
        }
        return Place.unnamedPinName
    }

    /// 名称可用判定：非空、不是纯城市名（name != cityName）、且有单行地址时即可用。
    /// POI/地标名（如「外滩」「人民广场」）地址里不含它，不该被丢（Colo 规格三）。
    private static func isStreetLevel(_ geocoded: GeocodedName) -> Bool {
        guard let address = geocoded.singleLineAddress?.trimmingCharacters(in: .whitespaces), !address.isEmpty,
              let name = geocoded.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return false }
        return name != geocoded.cityName
    }

    /// 搜索结果的类别：由地图服务的兴趣点类别得到；没有对应图标的类别为 nil。
    static func category(for poi: MKPointOfInterestCategory?) -> PlaceCategory? {
        switch poi {
        case .publicTransport?: .subway
        case .restaurant?, .cafe?, .bakery?: .restaurant
        default: nil
        }
    }

    @MainActor
    func namePin(at coordinate: Coordinate) async throws -> String {
        let point = MapKitCoordinates.toMap(coordinate)
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else { return Place.unnamedPinName }
        let items = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await request.mapItems
        } onCancel: {
            Task { @MainActor in request.cancel() }
        }
        try Task.checkCancellation()
        guard let item = items.first else { return Place.unnamedPinName }
        let representations = item.addressRepresentations
        return Self.pinName(geocoded: GeocodedName(
            name: item.name,
            singleLineAddress: representations?.fullAddress(includingRegion: false, singleLine: true),
            cityName: representations?.cityName
        ))
    }

    @MainActor
    private static func localSearch(
        query: String,
        region: MKCoordinateRegion?,
        resultTypes: MKLocalSearch.ResultType
    ) async throws -> [Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = resultTypes
        if let region { request.region = region }
        let search = MKLocalSearch(request: request)
        let response: MKLocalSearch.Response
        do {
            response = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await search.start()
            } onCancel: {
                Task { @MainActor in search.cancel() }
            }
            try Task.checkCancellation()
        } catch let error as MKError where error.code == .placemarkNotFound {
            return []
        } catch {
            try Task.checkCancellation()
            throw AppError.mapServiceUnavailable
        }
        return response.mapItems.compactMap { item in
            guard let name = item.name, !name.isEmpty else { return nil }
            let point = item.location.coordinate
            guard CLLocationCoordinate2DIsValid(point) else { return nil }
            let coordinate = MapKitCoordinates.fromMap(point)
            return Place(
                id: "\(name)-\(coordinate.latitude)-\(coordinate.longitude)",
                name: name,
                subtitle: item.address?.shortAddress ?? "",
                coordinate: coordinate,
                category: category(for: item.pointOfInterestCategory)
            )
        }
    }
}

/// Core Location and the planner use WGS-84. Native map positions, search, geocoding and directions
/// use the same Apple coordinate adapter so a point is transformed exactly once at each boundary.
enum MapKitCoordinates {
    static func toMap(_ coordinate: Coordinate) -> CLLocationCoordinate2D {
        ChinaCoordinates.toGCJ(coordinate).clLocationCoordinate
    }

    static func fromMap(_ coordinate: CLLocationCoordinate2D) -> Coordinate {
        ChinaCoordinates.toWGS(Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    static func mapItem(_ coordinate: Coordinate, name: String? = nil) -> MKMapItem {
        let point = toMap(coordinate)
        let item = MKMapItem(location: CLLocation(latitude: point.latitude, longitude: point.longitude), address: nil)
        item.name = name
        return item
    }
}

/// WGS-84 与 GCJ-02 互转；中国境外不转换。
enum ChinaCoordinates {
    private static let a = 6_378_245.0
    private static let ee = 0.006_693_421_622_965_943

    static func isOutsideChina(_ c: Coordinate) -> Bool {
        if c.longitude < 72.004 || c.longitude > 137.8347 || c.latitude < 0.8293 || c.latitude > 55.8271 { return true }
        // Provisional exclusions, not legal borders or claims about Apple's provider selection.
        let taiwan = (21.8...25.4).contains(c.latitude) && (119.4...122.2).contains(c.longitude)
        let koreanPeninsula = (32.9...39.4).contains(c.latitude) && (124.25...132).contains(c.longitude)
            || (39.4...41.1).contains(c.latitude) && (124.8...130).contains(c.longitude)
            || (41.1...43.1).contains(c.latitude) && (126.0...131).contains(c.longitude)
        return taiwan || koreanPeninsula
    }

    static func toGCJ(_ c: Coordinate) -> Coordinate {
        guard !isOutsideChina(c) else { return c }
        let (dLat, dLon) = offset(c)
        return Coordinate(latitude: c.latitude + dLat, longitude: c.longitude + dLon)
    }

    /// 迭代反解：从 GCJ 点出发，反复修正直到正向变换落回该点。
    static func toWGS(_ gcj: Coordinate) -> Coordinate {
        guard !isOutsideChina(gcj) else { return gcj }
        var wgs = gcj
        for _ in 0..<10 {
            let forward = toGCJ(wgs)
            let dLat = forward.latitude - gcj.latitude, dLon = forward.longitude - gcj.longitude
            wgs = Coordinate(latitude: wgs.latitude - dLat, longitude: wgs.longitude - dLon)
            if abs(dLat) < 1e-9, abs(dLon) < 1e-9 { break }
        }
        return wgs
    }

    private static func offset(_ c: Coordinate) -> (Double, Double) {
        let x = c.longitude - 105, y = c.latitude - 35
        var dLat = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        dLat += (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        dLat += (20 * sin(y * .pi) + 40 * sin(y / 3 * .pi)) * 2 / 3
        dLat += (160 * sin(y / 12 * .pi) + 320 * sin(y * .pi / 30)) * 2 / 3
        var dLon = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        dLon += (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        dLon += (20 * sin(x * .pi) + 40 * sin(x / 3 * .pi)) * 2 / 3
        dLon += (150 * sin(x / 12 * .pi) + 300 * sin(x / 30 * .pi)) * 2 / 3
        let radLat = c.latitude / 180 * .pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = dLat * 180 / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = dLon * 180 / (a / sqrtMagic * cos(radLat) * .pi)
        return (dLat, dLon)
    }
}

struct RawRoute: Sendable {
    let distanceMeters: Double
    let coordinates: [Coordinate]
    let navigationSteps: [NavigationStep]
    let expectedTravelTime: TimeInterval?

    init(distanceMeters: Double, coordinates: [Coordinate], navigationSteps: [NavigationStep], expectedTravelTime: TimeInterval? = nil) {
        self.distanceMeters = distanceMeters
        self.coordinates = coordinates
        self.navigationSteps = navigationSteps
        self.expectedTravelTime = expectedTravelTime
    }

    /// Walking/cycling use Apple's direct ETA; running requests walking geometry but still uses running pace.
    func directDuration(activity: Activity, pace: Pace) -> TimeInterval {
        if activity != .running, let expectedTravelTime, expectedTravelTime.isFinite, expectedTravelTime > 0 {
            return expectedTravelTime
        }
        return pace.duration(for: distanceMeters)
    }
}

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
            let leg = try await calculate(start, end, mode)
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
        do {
            return try await DirectionsCall(directions).run()
        } catch AppError.noRoute {
            throw AppError.noRoute
        } catch let error as MKError where error.code == .directionsNotFound || error.code == .placemarkNotFound {
            throw AppError.noRoute
        } catch {
            try Task.checkCancellation()
            throw AppError.mapServiceUnavailable
        }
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
            }), points[index].distance(to: location) <= 30 else { continue }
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
                steps.append(NavigationStep(shapeIndex: step.shapeIndex + offset, instruction: step.instruction))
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
            steps.insert(NavigationStep(shapeIndex: 0, instruction: "开始\(activity.title)导航，沿路线前进"), at: 0)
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
