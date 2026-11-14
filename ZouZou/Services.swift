@preconcurrency import CoreLocation
import Foundation
@preconcurrency import MapKit
import Observation

@MainActor
@Observable
final class LocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var coordinate: Coordinate?
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var accuracyAuthorization: CLAccuracyAuthorization
    private(set) var errorMessage: String?

    /// 定位状态：未决定、已拒绝、受限、模糊位置、精确位置。
    var state: LocationState {
        switch authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        default: accuracyAuthorization == .fullAccuracy ? .precise(coordinate) : .approximate(coordinate)
        }
    }

    override init() {
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // 起点要跟上实际位置：位置移动超过 5 米才回报，避免无谓刷新。
        manager.distanceFilter = 5
    }

    /// 未决定时请求"使用期间"权限；已授权时持续更新位置。拒绝、受限由规划页面显示提示。
    /// 只取一次位置（requestLocation）会让起点停在启动时的坐标，而地图上的蓝点继续移动，
    /// 大头针对准蓝点时就判不出绕圈。
    func request() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.startUpdatingLocation()
        default:
            break
        }
    }

    func clearError() {
        errorMessage = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let value = locations.last else { return }
        coordinate = Coordinate(latitude: value.coordinate.latitude, longitude: value.coordinate.longitude)
        errorMessage = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        errorMessage = error.localizedDescription
    }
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
}

/// 定位状态：规划页面状态的输入。模糊位置和精确位置附带当前坐标（可能暂时为空）。
enum LocationState: Equatable, Sendable {
    case notDetermined
    case denied
    case restricted
    case approximate(Coordinate?)
    case precise(Coordinate?)
}

/// 附近地点：输入坐标，返回按距离排序的地点列表；第一项是该坐标本身。
protocol NearbyPlaceSearching: Sendable {
    func places(near coordinate: Coordinate) async throws -> [Place]
}

/// Apple MapKit 的地点搜索与附近地点。MapKit 在中国大陆按 GCJ-02 解释输入、返回 GCJ-02，
/// 坐标转换只在这里完成，领域模型始终是 WGS-84。
struct MapKitPlaceService: PlaceSearching, NearbyPlaceSearching {
    /// 附近地点的搜索半径（米）。
    static let nearbyRadius: Double = 300
    /// 类别词不超过 4 个，避免触发 MapKit 限流；每个类别词对应列表里的一种图标。
    static let nearbyCategories: [(query: String, category: PlaceCategory)] = [
        ("地铁站", .subway), ("小区", .residential), ("大厦", .office), ("餐厅", .restaurant)
    ]
    /// 反向地理编码只给出区县一级名称时，借用这个距离内最近的附近地点命名大头针所在位置。
    static let pinLandmarkRadius: Double = 100

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        let region = coordinate.map {
            MKCoordinateRegion(
                center: ChinaCoordinates.toGCJ($0).clLocationCoordinate,
                latitudinalMeters: 20_000,
                longitudinalMeters: 20_000
            )
        }
        let places = try await Self.localSearch(query: query, region: region, resultTypes: [.pointOfInterest, .address])
        guard let coordinate else { return places }
        return places.sorted { $0.coordinate.distance(to: coordinate) < $1.coordinate.distance(to: coordinate) }
    }

    func places(near coordinate: Coordinate) async throws -> [Place] {
        let gcj = ChinaCoordinates.toGCJ(coordinate)
        let region = MKCoordinateRegion(
            center: gcj.clLocationCoordinate,
            latitudinalMeters: Self.nearbyRadius * 2,
            longitudinalMeters: Self.nearbyRadius * 2
        )
        async let geocoded = Self.reverseGeocode(gcj)
        let nearby = await withTaskGroup(of: [Place].self) { group in
            for (query, category) in Self.nearbyCategories {
                // 单个类别失败（包括限流）时忽略，列表至少保留第一项。
                group.addTask {
                    let places = (try? await Self.localSearch(query: query, region: region, resultTypes: .pointOfInterest)) ?? []
                    return places.map { $0.with(category: category) }
                }
            }
            var merged: [Place] = []
            for await places in group { merged += places }
            return merged
        }
        try Task.checkCancellation()
        let rest = Self.nearbyList(nearby, around: coordinate)
        let pin = Place.pin(at: coordinate, name: Self.pinName(geocoded: await geocoded, nearby: rest, at: coordinate))
        return [pin] + rest
    }

    /// 附近地点：半径内按距离从近到远，按名称去重，最多 20 条。
    static func nearbyList(_ places: [Place], around coordinate: Coordinate) -> [Place] {
        var seen = Set<String>()
        let sorted = places
            .filter { $0.coordinate.distance(to: coordinate) <= nearbyRadius }
            .sorted { $0.coordinate.distance(to: coordinate) < $1.coordinate.distance(to: coordinate) }
            .filter { seen.insert($0.name).inserted }
        return Array(sorted.prefix(20))
    }

    /// 反向地理编码结果中与命名有关的字段。
    struct GeocodedName: Equatable, Sendable {
        /// 地图服务给的名称：可能是道路门牌，也可能只是区县名（如"Pudong"）。
        var name: String?
        /// 不含国家的单行地址，如"No.2519 Jinke Road, Shanghai"；只到城市一级时只有城市名。
        var singleLineAddress: String?
        var cityName: String?
    }

    /// 大头针所在位置的名称：优先用道路或地点名；反向地理编码只到区县一级时，借用附近最近的地点（"XX附近"）；
    /// 都取不到时为"地图上的位置"。
    static func pinName(geocoded: GeocodedName?, nearby: [Place], at coordinate: Coordinate) -> String {
        if let geocoded, let name = geocoded.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
           isStreetLevel(geocoded) {
            return name
        }
        if let landmark = nearby.min(by: { $0.coordinate.distance(to: coordinate) < $1.coordinate.distance(to: coordinate) }),
           landmark.coordinate.distance(to: coordinate) <= pinLandmarkRadius {
            return "\(landmark.name)附近"
        }
        return Place.unnamedPinName
    }

    /// 单行地址里含有该名称、且比城市名多出一段（道路、门牌）时，名称才比区县更具体。
    private static func isStreetLevel(_ geocoded: GeocodedName) -> Bool {
        guard let address = geocoded.singleLineAddress, let name = geocoded.name else { return false }
        return address.contains(name) && address != geocoded.cityName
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
    private static func reverseGeocode(_ gcj: Coordinate) async -> GeocodedName? {
        let location = CLLocation(latitude: gcj.latitude, longitude: gcj.longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first else { return nil }
        let representations = item.addressRepresentations
        return GeocodedName(
            name: item.name,
            singleLineAddress: representations?.fullAddress(includingRegion: false, singleLine: true),
            cityName: representations?.cityName
        )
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
        let response: MKLocalSearch.Response
        do {
            response = try await MKLocalSearch(request: request).start()
        } catch let error as MKError where error.code == .placemarkNotFound {
            return []
        } catch {
            throw AppError.invalidResponse
        }
        return response.mapItems.compactMap { item in
            guard let name = item.name, !name.isEmpty else { return nil }
            let gcj = Coordinate(latitude: item.location.coordinate.latitude, longitude: item.location.coordinate.longitude)
            let coordinate = ChinaCoordinates.toWGS(gcj)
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

private extension Place {
    func with(category: PlaceCategory) -> Place {
        Place(id: id, name: name, subtitle: subtitle, coordinate: coordinate, category: category)
    }
}

/// WGS-84 与 GCJ-02 互转；中国境外不转换。
enum ChinaCoordinates {
    private static let a = 6_378_245.0
    private static let ee = 0.006_693_421_622_965_943

    static func isOutsideChina(_ c: Coordinate) -> Bool {
        c.longitude < 72.004 || c.longitude > 137.8347 || c.latitude < 0.8293 || c.latitude > 55.8271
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

struct ValhallaService: RouteProvider {
    private let endpoint = URL(string: "https://valhalla1.openstreetmap.de/route")!

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        // 中间点用 through：只要求路线经过，不在该点停下掉头（避免绕进死胡同再原路出来）。
        let locations: [Request.Location] =
            [.init(lat: origin.latitude, lon: origin.longitude, type: nil)]
            + waypoints.map { .init(lat: $0.latitude, lon: $0.longitude, type: "through") }
            + [.init(lat: destination.latitude, lon: destination.longitude, type: nil)]

        let payload = Request(
            locations: locations,
            costing: activity.costing,
            units: "kilometers",
            language: "zh-CN"
        )
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ZouZou-personal-ios", forHTTPHeaderField: "X-Client-Id")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response)
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let legs = try decoded.trip.legs.map { Leg(coordinates: try Polyline6.decode($0.shape), maneuvers: $0.maneuvers) }
        return try Self.merge(legs: legs, distanceMeters: decoded.trip.summary.length * 1_000, activity: activity)
    }

    /// 把多段路线合并为一条：几何按顺序首尾拼接，导航步骤的形状下标加上前面各段的点数偏移。
    /// 中间点处的到达类步骤（非最后一段）和出发类步骤（非第一段）都被跳过，经过中间点时不播报。
    static func merge(legs: [Leg], distanceMeters: Double, activity: Activity) throws -> RawRoute {
        var coordinates: [Coordinate] = []
        var navigationSteps: [NavigationStep] = []
        for (legIndex, leg) in legs.enumerated() {
            let shapeOffset = coordinates.count
            coordinates.append(contentsOf: leg.coordinates)
            navigationSteps.append(contentsOf: leg.maneuvers.compactMap { maneuver -> NavigationStep? in
                if legIndex < legs.count - 1, (4...6).contains(maneuver.type) { return nil }
                if legIndex > 0, (1...3).contains(maneuver.type) { return nil }
                let shapeIndex = shapeOffset + min(maneuver.beginShapeIndex, max(0, leg.coordinates.count - 1))
                return NavigationStep(
                    shapeIndex: shapeIndex,
                    instruction: NavigationStep.localized(
                        type: maneuver.type,
                        streetNames: maneuver.streetNames,
                        activity: activity,
                        isRouteStart: legIndex == 0 && (1...3).contains(maneuver.type)
                    )
                )
            })
        }
        guard coordinates.count > 1 else { throw AppError.noRoute }
        return RawRoute(distanceMeters: distanceMeters, coordinates: coordinates, navigationSteps: navigationSteps)
    }

    /// 解码后的一段路线：几何点与该段的导航动作。
    struct Leg {
        let coordinates: [Coordinate]
        let maneuvers: [Maneuver]
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw AppError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw AppError.service(http.statusCode) }
    }

    private struct Request: Encodable {
        let locations: [Location]
        let costing: String
        let units: String
        let language: String

        /// type 为 nil 时不编码（Valhalla 默认 break）。
        struct Location: Encodable { let lat: Double; let lon: Double; let type: String? }
    }

    private struct Response: Decodable {
        let trip: Trip
    }

    private struct Trip: Decodable {
        let legs: [ResponseLeg]
        let summary: Summary
    }

    private struct ResponseLeg: Decodable {
        let shape: String
        let maneuvers: [Maneuver]
    }

    struct Maneuver: Decodable {
        let type: Int
        let streetNames: [String]?
        let beginShapeIndex: Int

        enum CodingKeys: String, CodingKey {
            case type
            case streetNames = "street_names"
            case beginShapeIndex = "begin_shape_index"
        }
    }
    private struct Summary: Decodable { let length: Double }
}

struct RawRoute: Sendable {
    let distanceMeters: Double
    let coordinates: [Coordinate]
    let navigationSteps: [NavigationStep]
}

enum Polyline6 {
    static func decode(_ encoded: String) throws -> [Coordinate] {
        let bytes = Array(encoded.utf8)
        var index = 0
        var latitude = 0
        var longitude = 0
        var result: [Coordinate] = []

        while index < bytes.count {
            latitude += try decodeValue(bytes, index: &index)
            longitude += try decodeValue(bytes, index: &index)
            result.append(Coordinate(latitude: Double(latitude) / 1_000_000, longitude: Double(longitude) / 1_000_000))
        }
        return result
    }

    private static func decodeValue(_ bytes: [UInt8], index: inout Int) throws -> Int {
        var value = 0
        var shift = 0
        while index < bytes.count {
            let byte = Int(bytes[index]) - 63
            index += 1
            value |= (byte & 0x1f) << shift
            if byte < 0x20 { return (value & 1) == 1 ? ~(value >> 1) : value >> 1 }
            shift += 5
        }
        throw AppError.invalidResponse
    }
}
