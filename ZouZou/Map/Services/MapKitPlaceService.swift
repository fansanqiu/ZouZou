@preconcurrency import CoreLocation
import Foundation
@preconcurrency import MapKit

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
        return try await Self.localSearch(query: query, region: region, resultTypes: [.pointOfInterest, .address])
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

    /// 搜索结果与最近使用的类别：由地图服务的兴趣点类别得到；没有对应图标的类别为 nil。
    static func category(for poi: MKPointOfInterestCategory?) -> PlaceCategory? {
        switch poi {
        case .publicTransport?, .airport?: .subway
        case .restaurant?, .bakery?, .foodMarket?, .brewery?, .winery?, .nightlife?: .restaurant
        case .cafe?: .cafe
        case .park?, .nationalPark?, .beach?, .campground?, .marina?: .park
        case .store?, .pharmacy?: .shopping
        case .museum?, .library?, .theater?, .movieTheater?, .zoo?, .aquarium?, .amusementPark?: .culture
        case .fitnessCenter?, .stadium?: .fitness
        case .school?, .university?: .school
        case .hospital?: .hospital
        case .hotel?: .hotel
        case .parking?, .gasStation?, .evCharger?: .parking
        default: nil
        }
    }

    static func place(name: String?, subtitle: String?, coordinate: Coordinate, category: MKPointOfInterestCategory?) -> Place? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return Place(id: "\(name)-\(coordinate.latitude)-\(coordinate.longitude)", name: name,
                     subtitle: subtitle ?? "", coordinate: coordinate, category: Self.category(for: category))
    }

    private static func detailedAddress(for item: MKMapItem) -> String? {
        let full = item.addressRepresentations?
            .fullAddress(includingRegion: false, singleLine: true)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let full, !full.isEmpty { return full }
        let short = item.address?.shortAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (short?.isEmpty == false) ? short : nil
    }

    @MainActor
    static func resolvePointOfInterest(_ feature: MKMapFeatureAnnotation, at coordinate: Coordinate) async throws -> Place? {
        let request = MKMapItemRequest(mapFeatureAnnotation: feature)
        let item = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await request.mapItem
        } onCancel: {
            Task { @MainActor in request.cancel() }
        }
        try Task.checkCancellation()
        // Keep the coordinate from the tapped label, which is already under the pin.
        return place(name: item.name, subtitle: detailedAddress(for: item), coordinate: coordinate,
                     category: item.pointOfInterestCategory ?? feature.pointOfInterestCategory)
    }

    @MainActor
    func namePin(at coordinate: Coordinate) async throws -> String {
        try await lookupPin(at: coordinate).name
    }

    @MainActor
    func lookupPin(at coordinate: Coordinate) async throws -> PinLookupResult {
        let point = MapKitCoordinates.toMap(coordinate)
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else {
            return PinLookupResult(name: Place.unnamedPinName)
        }
        let items = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await request.mapItems
        } onCancel: {
            Task { @MainActor in request.cancel() }
        }
        try Task.checkCancellation()
        guard let item = items.first else { return PinLookupResult(name: Place.unnamedPinName) }
        let representations = item.addressRepresentations
        let singleLineAddress = representations?.fullAddress(includingRegion: false, singleLine: true)
        let name = Self.pinName(geocoded: GeocodedName(
            name: item.name,
            singleLineAddress: singleLineAddress,
            cityName: representations?.cityName
        ))
        guard name != Place.unnamedPinName else {
            return PinLookupResult(name: Place.unnamedPinName)
        }
        return PinLookupResult(
            name: name,
            subtitle: Self.detailedAddress(for: item) ?? "",
            category: Self.category(for: item.pointOfInterestCategory)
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
        request.regionPriority = .default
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
            let point = item.location.coordinate
            guard CLLocationCoordinate2DIsValid(point) else { return nil }
            return place(name: item.name, subtitle: detailedAddress(for: item),
                         coordinate: MapKitCoordinates.fromMap(point), category: item.pointOfInterestCategory)
        }
    }
}
