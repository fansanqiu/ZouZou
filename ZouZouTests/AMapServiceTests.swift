import Foundation
import Testing
@testable import ZouZou

struct AMapServiceTests {
    @Test func polylineConvertsGCJToDomainCoordinates() throws {
        let original = Coordinate(latitude: 31.2304, longitude: 121.4737)
        let gcj = ChinaCoordinates.toGCJ(original)
        let decoded = try AMapRouteGeometry.decode("\(gcj.longitude),\(gcj.latitude)")
        #expect(decoded.count == 1)
        #expect(decoded[0].distance(to: original) < 0.01)
    }

    @Test(arguments: ["", "121", "121,x", "181,31", "121,91", "nan,31", "121,31;", "121,31,1"])
    func malformedPolylineIsRejected(_ value: String) {
        #expect(throws: (any Error).self) { try AMapRouteGeometry.decode(value) }
    }

    @Test func joinsLegsAndOffsetsInstructionsWithoutAnnouncingIntermediateArrival() throws {
        let a = Coordinate(latitude: 31, longitude: 121)
        let b = Coordinate(latitude: 31.001, longitude: 121)
        let c = Coordinate(latitude: 31.002, longitude: 121)
        let legs = [
            RawRoute(distanceMeters: 100, coordinates: [a, b], navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "右转"),
                NavigationStep(shapeIndex: 1, instruction: "到达途经点")
            ]),
            RawRoute(distanceMeters: 120, coordinates: [b, c], navigationSteps: [
                NavigationStep(shapeIndex: 0, instruction: "左转")
            ])
        ]
        let route = try AMapRouteGeometry.merge(legs, activity: .running)
        #expect(route.coordinates == [a, b, c])
        #expect(route.distanceMeters == 220)
        #expect(route.navigationSteps.map(\.shapeIndex) == [0, 0, 1, 2])
        #expect(!route.navigationSteps.contains { $0.instruction == "到达途经点" })
        #expect(route.navigationSteps.last?.instruction == "已到达目的地")
    }

    @Test func disconnectedSegmentsAreRejected() {
        let a = Coordinate(latitude: 31, longitude: 121)
        let b = Coordinate(latitude: 31.001, longitude: 121)
        let c = Coordinate(latitude: 31.01, longitude: 121)
        let d = Coordinate(latitude: 31.011, longitude: 121)
        let legs = [
            RawRoute(distanceMeters: 100, coordinates: [a, b], navigationSteps: []),
            RawRoute(distanceMeters: 100, coordinates: [c, d], navigationSteps: [])
        ]
        #expect(throws: (any Error).self) { try AMapRouteGeometry.merge(legs, activity: .cycling) }
    }

    @Test func invalidInstructionIndexIsRejected() {
        let a = Coordinate(latitude: 31, longitude: 121)
        let b = Coordinate(latitude: 31.001, longitude: 121)
        let leg = RawRoute(distanceMeters: 100, coordinates: [a, b], navigationSteps: [NavigationStep(shapeIndex: 2, instruction: "左转")])
        #expect(throws: (any Error).self) { try AMapRouteGeometry.merge([leg], activity: .running) }
    }
}
