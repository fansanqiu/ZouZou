import Foundation

/// 大头针反向地理编码结果：包含名称、详细地址与地图类别。
struct PinLookupResult: Equatable, Sendable {
    var name: String
    var subtitle: String = ""
    var category: PlaceCategory? = nil
}

/// 地点搜索：输入查询文本和可选的附近坐标，返回地点列表。
protocol PlaceSearching: Sendable {
    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place]
    func namePin(at coordinate: Coordinate) async throws -> String
    func lookupPin(at coordinate: Coordinate) async throws -> PinLookupResult
}

extension PlaceSearching {
    func namePin(at coordinate: Coordinate) async throws -> String { Place.unnamedPinName }
    func lookupPin(at coordinate: Coordinate) async throws -> PinLookupResult {
        PinLookupResult(name: try await namePin(at: coordinate))
    }
}
