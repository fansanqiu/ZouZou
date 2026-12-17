@preconcurrency import CoreLocation
import Foundation
@preconcurrency import MapKit

/// Core Location and the planner use WGS-84. Native map positions, search, geocoding and directions
/// use the same Apple coordinate adapter so a point is transformed exactly once at each boundary.
enum MapKitCoordinates {
    static func toMap(_ coordinate: Coordinate) -> CLLocationCoordinate2D {
        ChinaCoordinates.toGCJ(coordinate).clLocationCoordinate
    }

    static func fromMap(_ coordinate: CLLocationCoordinate2D) -> Coordinate {
        ChinaCoordinates.toWGS(Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    static func mapItem(_ coordinate: Coordinate, name: String? = nil) -> MKMapItem {
        let point = toMap(coordinate)
        let item = MKMapItem(location: CLLocation(latitude: point.latitude, longitude: point.longitude), address: nil)
        item.name = name
        return item
    }
}

/// WGS-84 与 GCJ-02 互转；中国境外不转换。
enum ChinaCoordinates {
    private static let a = 6_378_245.0
    private static let ee = 0.006_693_421_622_965_943

    static func isOutsideChina(_ c: Coordinate) -> Bool {
        if c.longitude < 72.004 || c.longitude > 137.8347 || c.latitude < 0.8293 || c.latitude > 55.8271 { return true }
        // Provisional exclusions, not legal borders or claims about Apple's provider selection.
        let taiwan = (21.8...25.4).contains(c.latitude) && (119.4...122.2).contains(c.longitude)
        let koreanPeninsula = (32.9...39.4).contains(c.latitude) && (124.25...132).contains(c.longitude)
            || (39.4...41.1).contains(c.latitude) && (124.8...130).contains(c.longitude)
            || (41.1...43.1).contains(c.latitude) && (126.0...131).contains(c.longitude)
        return taiwan || koreanPeninsula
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
