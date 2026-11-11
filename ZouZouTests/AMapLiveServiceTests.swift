#if !targetEnvironment(simulator)
import Foundation
import Testing
@testable import ZouZou

/// 手动启用的真机验收；普通测试不访问网络，也不会自动同意服务说明。
struct AMapLiveServiceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZOUZOU_LIVE_AMAP_TESTS"] == "1"))
    @MainActor func searchesNearbyAndPlansWalkingCyclingAndLoopRoutes() async throws {
        #expect(UserDefaults.standard.bool(forKey: MapProvider.amap.consentKey))
        let search = AMapPlaceService()
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        let start = try #require(try await search.search("人民广场地铁站", near: center).first)
        let end = try #require(try await search.search("南京东路地铁站", near: center).first)
        #expect(start.coordinate.distance(to: end.coordinate) > 200)
        let nearby = try await search.places(near: start.coordinate)
        #expect(nearby.first?.isPin == true)
        #expect(nearby.count > 1)

        let routing = AMapRouteService()
        let walking = try await routing.route(from: start.coordinate, to: end.coordinate, activity: .running)
        let cycling = try await routing.route(from: start.coordinate, to: end.coordinate, activity: .cycling)
        #expect(walking.coordinates.count > 2)
        #expect(cycling.coordinates.count > 2)
        #expect(walking.distanceMeters > 200)
        #expect(cycling.distanceMeters > 200)
        let midpoint = walking.coordinates[walking.coordinates.count / 2]
        let loop = try await routing.route(from: start.coordinate, to: start.coordinate, via: [midpoint, end.coordinate], activity: .running)
        #expect(loop.coordinates.count > walking.coordinates.count)
        #expect(loop.navigationSteps.last?.instruction == "已到达目的地")
        #expect(loop.navigationSteps.allSatisfy { loop.coordinates.indices.contains($0.shapeIndex) })
        print("AMAP_LIVE_OK search=2 nearby=\(nearby.count) walkingPoints=\(walking.coordinates.count) cyclingPoints=\(cycling.coordinates.count) loopPoints=\(loop.coordinates.count)")
    }
}
#endif
