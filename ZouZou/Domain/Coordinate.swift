import CoreLocation
import Foundation

struct Coordinate: Codable, Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// 从本点朝某方位走一段距离后的坐标（米，正北为 0°，顺时针）。
    /// 实现放在 `RoutePlanner.destinationPoint`，这里只是转发，两处不再各算一遍。
    func point(bearingDegrees: Double, distanceMeters: Double) -> Coordinate {
        RoutePlanner.destinationPoint(from: self, bearingDegrees: bearingDegrees, distanceMeters: distanceMeters)
    }

    /// 两点间的大地距离（米）。
    func distance(to other: Coordinate) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}
