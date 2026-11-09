@preconcurrency import CoreLocation
import Foundation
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
    }

    /// 未决定时请求"使用期间"权限；已授权时刷新位置。拒绝、受限由规划页面显示提示。
    func request() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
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
            manager.requestLocation()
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

/// 路线提供者：输入起点、终点、可选中间点和运动方式，返回一条原始路线。
protocol RouteProvider: Sendable {
    func route(from origin: Coordinate, to destination: Coordinate, via: Coordinate?, activity: Activity) async throws -> RawRoute
}

extension RouteProvider {
    func route(from origin: Coordinate, to destination: Coordinate, activity: Activity) async throws -> RawRoute {
        try await route(from: origin, to: destination, via: nil, activity: activity)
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

struct PhotonService: PlaceSearching {
    private let endpoint = URL(string: "https://photon.komoot.io/api/")!

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "5")
        ]
        if let coordinate {
            items += [
                URLQueryItem(name: "lat", value: String(coordinate.latitude)),
                URLQueryItem(name: "lon", value: String(coordinate.longitude))
            ]
        }
        components.queryItems = items
        guard let url = components.url else { throw AppError.invalidInput("终点内容无效。") }
        let (data, response) = try await URLSession.shared.data(from: url)
        try Self.validate(response)
        let payload = try JSONDecoder().decode(PhotonResponse.self, from: data)
        return payload.features.compactMap { feature in
            guard feature.geometry.coordinates.count >= 2 else { return nil }
            let properties = feature.properties
            let subtitle = [properties.street, properties.city, properties.state, properties.country]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return Place(
                id: properties.osmID.map(String.init) ?? "\(feature.geometry.coordinates[0]),\(feature.geometry.coordinates[1])",
                name: properties.name ?? properties.city ?? "地图位置",
                subtitle: subtitle,
                coordinate: Coordinate(latitude: feature.geometry.coordinates[1], longitude: feature.geometry.coordinates[0])
            )
        }
    }

    private static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw AppError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw AppError.service(http.statusCode) }
    }
}

private struct PhotonResponse: Decodable {
    let features: [Feature]

    struct Feature: Decodable {
        let geometry: Geometry
        let properties: Properties
    }

    struct Geometry: Decodable { let coordinates: [Double] }

    struct Properties: Decodable {
        let osmID: Int?
        let name: String?
        let street: String?
        let city: String?
        let state: String?
        let country: String?

        enum CodingKeys: String, CodingKey {
            case osmID = "osm_id"
            case name, street, city, state, country
        }
    }
}

struct ValhallaService: RouteProvider {
    private let endpoint = URL(string: "https://valhalla1.openstreetmap.de/route")!

    func route(from origin: Coordinate, to destination: Coordinate, via: Coordinate?, activity: Activity) async throws -> RawRoute {
        var locations = [origin]
        if let via { locations.append(via) }
        locations.append(destination)

        let payload = Request(
            locations: locations.map { .init(lat: $0.latitude, lon: $0.longitude) },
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
        var coordinates: [Coordinate] = []
        var navigationSteps: [NavigationStep] = []
        for (legIndex, leg) in decoded.trip.legs.enumerated() {
            let legCoordinates = try Polyline6.decode(leg.shape)
            let shapeOffset = coordinates.count
            coordinates.append(contentsOf: legCoordinates)
            navigationSteps.append(contentsOf: leg.maneuvers.compactMap { maneuver -> NavigationStep? in
                if legIndex < decoded.trip.legs.count - 1, (4...6).contains(maneuver.type) { return nil }
                let shapeIndex = shapeOffset + min(maneuver.beginShapeIndex, max(0, legCoordinates.count - 1))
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
        return RawRoute(
            distanceMeters: decoded.trip.summary.length * 1_000,
            coordinates: coordinates,
            navigationSteps: navigationSteps
        )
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

        struct Location: Encodable { let lat: Double; let lon: Double }
    }

    private struct Response: Decodable {
        let trip: Trip
    }

    private struct Trip: Decodable {
        let legs: [Leg]
        let summary: Summary
    }

    private struct Leg: Decodable {
        let shape: String
        let maneuvers: [Maneuver]
    }

    private struct Maneuver: Decodable {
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
