import CoreLocation
import MapKit

enum PlannerMapCamera {
    /// Default scale: visible map width, in meters, a scale reset returns to (about a 200 m scale bar).
    static let recenterWidthMeters: Double = 1_000
    /// Blue dot this close to the pin, in points, counts as already in place.
    static let recenterSlop: CGFloat = 8

    /// Off the default scale by more than about 10% either way; MapKit's own region fit stays inside that.
    static func isScaleOff(visibleWidthMeters: Double) -> Bool {
        guard visibleWidthMeters.isFinite, visibleWidthMeters > 0 else { return false }
        return abs(log2(visibleWidthMeters / recenterWidthMeters)) > 0.15
    }

    /// One camera flight. A recenter keeps the scale; a scale reset keeps the place under the pin.
    struct CameraMove {
        let center: CLLocationCoordinate2D
        /// Final camera distance over the current one.
        let distanceScale: Double
        /// Mid-flight zoom-out over the straight path; 1 is a plain pan.
        let peak: Double
        let duration: TimeInterval
    }

    /// Within 200 m a 0.4 s pan; to 2 km a 0.6 s flight with a slight lift; farther, pull out until
    /// both ends fit, then fly in, never longer than 1.2 s.
    static func recenterMove(center: CLLocationCoordinate2D, shown: CLLocationCoordinate2D, target: CLLocationCoordinate2D,
                             visibleWidthMeters: Double) -> CameraMove? {
        guard visibleWidthMeters.isFinite, visibleWidthMeters > 0,
              let final = translatedCenter(from: center, showing: shown, to: target) else { return nil }
        let distance = CLLocation(latitude: shown.latitude, longitude: shown.longitude)
            .distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude))
        guard distance.isFinite else { return nil }
        switch distance {
        case ...200: return CameraMove(center: final, distanceScale: 1, peak: 1, duration: 0.4)
        case ...2_000: return CameraMove(center: final, distanceScale: 1, peak: 1.15, duration: 0.6)
        default:
            return CameraMove(center: final, distanceScale: 1, peak: max(1.15, 2 * distance / visibleWidthMeters),
                              duration: min(1.2, 0.8 + 0.2 * log10(distance / 2_000)))
        }
    }

    /// Back to the default scale about the pin, in or out.
    static func scaleResetMove(center: CLLocationCoordinate2D, shown: CLLocationCoordinate2D,
                               visibleWidthMeters: Double) -> CameraMove? {
        guard visibleWidthMeters.isFinite, visibleWidthMeters > 0 else { return nil }
        let zoom = recenterWidthMeters / visibleWidthMeters
        guard let final = translatedCenter(from: center, showing: shown, to: shown, distanceScale: zoom) else { return nil }
        return CameraMove(center: final, distanceScale: zoom, peak: 1,
                          duration: min(1.2, max(0.4, 0.4 + 0.15 * abs(log2(zoom)))))
    }

    /// `distanceScale` is the camera-distance factor applied at the same time: the screen offset stays
    /// fixed in points, so its length in meters scales with it.
    static func translatedCenter(from center: CLLocationCoordinate2D, showing shown: CLLocationCoordinate2D,
                                 to target: CLLocationCoordinate2D, distanceScale: Double = 1) -> CLLocationCoordinate2D? {
        let world = MKMapRect.world
        let oldCenter = MKMapPoint(center)
        let oldAnchor = MKMapPoint(shown)
        let newAnchor = MKMapPoint(target)
        // Preserve the sampled screen offset at the same camera distance (in meters).
        // Its projected length changes with latitude, even though the camera zoom does not.
        let scale = MKMapPointsPerMeterAtLatitude(target.latitude) / MKMapPointsPerMeterAtLatitude(center.latitude) * distanceScale
        let dx = (oldCenter.x - oldAnchor.x).remainder(dividingBy: world.width)
        let x = (newAnchor.x + dx * scale).truncatingRemainder(dividingBy: world.width)
        let y = newAnchor.y + (oldCenter.y - oldAnchor.y) * scale
        guard x.isFinite, y.isFinite, (0...world.height).contains(y) else { return nil }
        return MKMapPoint(x: x < 0 ? x + world.width : x, y: y).coordinate
    }

    /// Outer sanity range for the picker's own zoom, in meters. The real limits are MapKit's own (about 50 m in,
    /// and a maximum that depends on the view size): `writePinnedCamera` learns them from the first write MapKit
    /// clamps, so the picker keeps the existing zoom range instead of inventing a smaller one.
    static let pickerDistanceRange: ClosedRange<Double> = 50...1_000_000_000

    /// One-finger zoom (double tap, then drag): the camera distance doubles or halves per this many points.
    static let zoomDragPointsPerDoubling: Double = 120

    static func clampedPickerDistance(_ distance: Double) -> Double {
        min(pickerDistanceRange.upperBound, max(pickerDistanceRange.lowerBound, distance))
    }

    /// `scale` is the pinch scale since the gesture began: above 1 (fingers apart) brings the camera closer.
    /// An unusable scale leaves the distance where it is.
    static func pinchDistance(base: Double, scale: Double) -> Double {
        guard base.isFinite, base > 0 else { return base }
        guard scale.isFinite, scale > 0 else { return clampedPickerDistance(base) }
        return clampedPickerDistance(base / scale)
    }

    /// `dragUp` is how far the finger moved up the screen, in points: up zooms in, down zooms out.
    static func dragDistance(base: Double, dragUp: Double) -> Double {
        guard base.isFinite, base > 0 else { return base }
        guard dragUp.isFinite else { return clampedPickerDistance(base) }
        return clampedPickerDistance(base * pow(2, -dragUp / zoomDragPointsPerDoubling))
    }

    /// Rotation under this angle turns nothing; past it the map follows from the dead-zone edge, not from zero.
    static let rotationDeadZone: Double = 8 * .pi / 180

    /// `rotation` is the gesture's cumulative angle in radians. 7.9 degrees gives 0, 9 degrees gives 1 degree.
    static func rotationBeyondDeadZone(_ rotation: Double) -> Double {
        guard rotation.isFinite else { return 0 }
        let excess = abs(rotation) - rotationDeadZone
        return excess > 0 ? (rotation < 0 ? -excess : excess) : 0
    }

    /// `rotation` is the rotation gesture's angle in radians, clockwise positive. The map content turns with
    /// the fingers, so the camera heading turns the other way. Result is in [0, 360).
    static func rotatedHeading(base: Double, rotation: Double) -> Double {
        guard base.isFinite, rotation.isFinite else { return base }
        let degrees = (base - rotation * 180 / .pi).truncatingRemainder(dividingBy: 360)
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// The picker heading for a rotation gesture: the dead zone, then the turn. `base` is the heading when the
    /// baseline was taken and `applied` the beyond-dead-zone angle (radians) already turned into it.
    static func pickerHeading(base: Double, rotation: Double, applied: Double = 0) -> Double {
        rotatedHeading(base: base, rotation: rotationBeyondDeadZone(rotation) - applied)
    }

    /// The camera center that puts `pin` under a screen point. The picker camera is flat, so screen to map is a
    /// similarity: a screen offset from the camera center (points, y down) is turned by the heading and scaled
    /// to map points. MapKit keeps meters per screen point fixed for a given distance, so map points per screen
    /// point grow with `MKMapPointsPerMeterAtLatitude` at the center. The center's latitude is the answer being
    /// solved for, so this repeats the arithmetic on plain numbers until the latitude stops changing (a few
    /// rounds). It touches no camera or map: the caller writes the camera once with the result.
    /// `mapPointsPerPoint` was measured at `referenceLatitude`; `distanceRatio` is new distance over measured distance.
    static func pinnedCenter(pin: CLLocationCoordinate2D, offset: CGPoint, heading: Double,
                             mapPointsPerPoint: Double, referenceLatitude: Double,
                             distanceRatio: Double) -> CLLocationCoordinate2D? {
        guard mapPointsPerPoint.isFinite, mapPointsPerPoint > 0, distanceRatio.isFinite, distanceRatio > 0,
              heading.isFinite, offset.x.isFinite, offset.y.isFinite else { return nil }
        let world = MKMapRect.world
        let target = MKMapPoint(pin)
        let h = heading * .pi / 180
        let east = Double(offset.x) * cos(h) - Double(offset.y) * sin(h)
        let south = Double(offset.x) * sin(h) + Double(offset.y) * cos(h)
        let reference = MKMapPointsPerMeterAtLatitude(referenceLatitude)
        var latitude = pin.latitude
        var center = target
        for _ in 0..<12 {
            let scale = mapPointsPerPoint * distanceRatio * MKMapPointsPerMeterAtLatitude(latitude) / reference
            var x = (target.x - east * scale).truncatingRemainder(dividingBy: world.width)
            if x < 0 { x += world.width }
            center = MKMapPoint(x: x, y: target.y - south * scale)
            guard (0...world.height).contains(center.y) else { return nil }
            let next = center.coordinate.latitude
            if abs(next - latitude) < 1e-11 { break }
            latitude = next
        }
        return center.coordinate
    }

    /// Reads the map's current screen geometry and returns the camera that has `distance` and `heading`
    /// (current ones when nil) and `pin` under `point`. Nothing is written: the caller sets it once.
    @MainActor
    static func pinnedCamera(on map: MKMapView, pin: CLLocationCoordinate2D, at point: CGPoint,
                             distance: Double?, heading: Double?) -> MKMapCamera? {
        let camera = map.camera
        guard camera.pitch < 0.5, camera.centerCoordinateDistance > 0 else { return nil }
        let middle = map.convert(camera.centerCoordinate, toPointTo: map)
        let side = map.convert(CGPoint(x: middle.x + 100, y: middle.y), toCoordinateFrom: map)
        guard CLLocationCoordinate2DIsValid(side) else { return nil }
        let perPoint = hypot(MKMapPoint(side).x - MKMapPoint(camera.centerCoordinate).x,
                             MKMapPoint(side).y - MKMapPoint(camera.centerCoordinate).y) / 100
        let newHeading = heading ?? camera.heading
        let newDistance = distance ?? camera.centerCoordinateDistance
        guard let center = pinnedCenter(pin: pin, offset: CGPoint(x: point.x - middle.x, y: point.y - middle.y),
                                        heading: newHeading, mapPointsPerPoint: perPoint,
                                        referenceLatitude: camera.centerCoordinate.latitude,
                                        distanceRatio: newDistance / camera.centerCoordinateDistance)
        else { return nil }
        let result = camera.copy() as! MKMapCamera
        result.centerCoordinate = center
        result.centerCoordinateDistance = newDistance
        result.heading = newHeading
        return result
    }

    /// Writes the camera that has `pin` under `point`, once. If MapKit clamped the distance to its own limit the
    /// pin would have drifted, so the limit is remembered in `limits` and the same frame is solved again at the
    /// distance MapKit actually kept (still before anything is drawn). Later frames are clamped up front.
    @MainActor
    @discardableResult
    static func writePinnedCamera(on map: MKMapView, pin: CLLocationCoordinate2D, at point: CGPoint,
                                  distance: Double?, heading: Double?, limits: inout ClosedRange<Double>) -> Bool {
        let wanted = distance.map { min(limits.upperBound, max(limits.lowerBound, $0)) }
        guard let camera = pinnedCamera(on: map, pin: pin, at: point, distance: wanted, heading: heading) else { return false }
        map.setCamera(camera, animated: false)
        guard let wanted else { return true }
        let actual = map.camera.centerCoordinateDistance
        guard actual.isFinite, actual > 0, abs(actual - wanted) > max(0.5, wanted * 1e-4) else { return true }
        if actual < wanted {
            limits = min(limits.lowerBound, actual)...actual
        } else {
            limits = actual...max(limits.upperBound, actual)
        }
        guard let fixed = pinnedCamera(on: map, pin: pin, at: point, distance: nil, heading: nil) else { return false }
        map.setCamera(fixed, animated: false)
        return true
    }

    /// Release glide after a pinch or rotation: at most this long, slowing to a stop.
    static let glideDuration: TimeInterval = 0.4

    /// Rates (zoom: change of ln(scale) per second, rotation: radians per second) below these stop at once.
    static let glideMinZoomRate = 0.25
    static let glideMinRotationRate = 0.15
    static let glideMaxZoomRate = 4.0
    static let glideMaxRotationRate = 6.0

    /// The glide to run after a release, or nil when both rates are too slow to see.
    static func glide(zoomRate: Double, rotationRate: Double) -> (zoomRate: Double, rotationRate: Double)? {
        let zoom = zoomRate.isFinite && abs(zoomRate) >= glideMinZoomRate
            ? max(-glideMaxZoomRate, min(glideMaxZoomRate, zoomRate)) : 0
        let rotation = rotationRate.isFinite && abs(rotationRate) >= glideMinRotationRate
            ? max(-glideMaxRotationRate, min(glideMaxRotationRate, rotationRate)) : 0
        return zoom == 0 && rotation == 0 ? nil : (zoom, rotation)
    }

    /// How far a glide that starts at `rate` and slows linearly to zero has gone at `progress` (0...1 of `glideDuration`).
    static func glideTravel(rate: Double, progress: Double) -> Double {
        let u = min(1, max(0, progress))
        return rate * glideDuration * (u - u * u / 2)
    }

    /// 0...1 easing: `easeOut` is the double-tap zoom out, `easeInOut` the compass turn.
    static func easeOut(_ t: Double) -> Double { 1 - pow(1 - min(1, max(0, t)), 3) }
    static func easeInOut(_ t: Double) -> Double {
        let t = min(1, max(0, t))
        return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    /// The signed turn that takes `heading` (degrees) to north by the short way.
    static func turnToNorth(from heading: Double) -> Double {
        let h = heading.isFinite ? heading.truncatingRemainder(dividingBy: 360) : 0
        let positive = h < 0 ? h + 360 : h
        return positive > 180 ? 360 - positive : -positive
    }

    /// How long the picker waits after the last camera write before it reads the place under the pin, so a
    /// flick's glide produces one address lookup, not one per frame or one at the finger lift.
    static let pickerIdleDelay: TimeInterval = 0.3

    /// Release inertia after a one-finger pan, at UIScrollView's normal deceleration rate (0.998 per ms).
    /// `velocity` is in points per second; nil once it is too slow to see.
    static func inertia(velocity: CGPoint, dt: Double) -> (velocity: CGPoint, offset: CGPoint)? {
        guard dt > 0, dt.isFinite, velocity.x.isFinite, velocity.y.isFinite else { return nil }
        let rate = -1000 * log(0.998)
        let factor = exp(-rate * dt)
        let travel = (1 - factor) / rate
        let next = CGPoint(x: velocity.x * factor, y: velocity.y * factor)
        guard hypot(next.x, next.y) >= 30 else { return nil }
        return (next, CGPoint(x: velocity.x * travel, y: velocity.y * travel))
    }
}
