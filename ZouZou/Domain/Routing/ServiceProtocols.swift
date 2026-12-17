import Foundation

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
