import Foundation

/// 地点搜索：输入查询文本和可选的附近坐标，返回地点列表。
protocol PlaceSearching: Sendable {
    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place]
    func namePin(at coordinate: Coordinate) async throws -> String
}

extension PlaceSearching {
    func namePin(at coordinate: Coordinate) async throws -> String { Place.unnamedPinName }
}
