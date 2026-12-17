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
