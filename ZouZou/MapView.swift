import MapKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// The map and its hardware safe area define fixed controls; sheet occlusion only clips the visible viewport.
struct PlannerMapViewport: Equatable {
    let bounds: CGRect
    let safeArea: UIEdgeInsets
    let isWideLayout: Bool

    static let locationTop: CGFloat = 12
    static let locationTrailing: CGFloat = 16
    static let locationSize: CGFloat = 48
    static let controlGap: CGFloat = 8

    func visibleBounds(sheetHeight: CGFloat) -> CGRect {
        var insets = safeArea
        if !isWideLayout { insets.bottom = max(insets.bottom, sheetHeight) }
        return bounds.inset(by: insets)
    }

    func hasRoomForLocationButton(sheetHeight: CGFloat) -> Bool {
        let visible = visibleBounds(sheetHeight: sheetHeight)
        return !visible.isEmpty && visible.height >= Self.locationTop + Self.locationSize + Self.controlGap
    }

    var pickerAnchor: CGPoint {
        let safeBounds = bounds.inset(by: safeArea)
        // On compact layouts the pin stays high enough to be usable at common detents.
        let y = isWideLayout ? safeBounds.midY :
            max(safeBounds.minY, min(bounds.minY + bounds.height * 0.30, safeBounds.maxY))
        return CGPoint(x: safeBounds.midX, y: y)
    }

    /// 归位的基准点：选点页是大头针，运动设置等没有大头针的页面是面板以上可见区域的中点。
    func recenterAnchor(showsCenterPin: Bool, sheetHeight: CGFloat) -> CGPoint {
        if showsCenterPin { return pickerAnchor }
        let visible = visibleBounds(sheetHeight: sheetHeight)
        return CGPoint(x: visible.midX, y: visible.midY)
    }

    var controlMargins: UIEdgeInsets {
        UIEdgeInsets(top: safeArea.top + 8, left: max(8, safeArea.left),
                     bottom: safeArea.bottom + 8, right: max(8, safeArea.right))
    }

    /// Use the target detent on page entry (the sheet may still report its old height),
    /// then sample live occlusion for later intentional fits.
    func previewPadding(sheetHeight: CGFloat, transitionDetentFraction: CGFloat? = nil) -> UIEdgeInsets {
        let usableHeight = max(0, bounds.height - safeArea.top - safeArea.bottom)
        let occlusion = transitionDetentFraction.map { usableHeight * $0 + safeArea.bottom } ?? sheetHeight
        // At a nearly full-height detent, leave MapKit some room to fit before the sheet is lowered again.
        let maxOcclusion = max(0, bounds.height - safeArea.top - 150)
        return UIEdgeInsets(top: safeArea.top + 30, left: max(32, safeArea.left),
                            bottom: max(safeArea.bottom, min(occlusion, maxOcclusion)) + 30,
                            right: max(32, safeArea.right))
    }
}

/// 浮在地图上的「回到原位」：贴面板右上角外侧，不参与面板布局。
enum RecenterOverlayLayout {
    /// 44 见方，与 #65 的按钮一致。
    static let buttonSize: CGFloat = 44
    /// 与面板顶边的间隙。12-08 三球：和右边距取同一个数，两个数相等才算过。
    static let gap: CGFloat = 20
    /// 距屏幕右缘：面板内容列原来是 16，12-08 三球加 4 点，和 `gap` 相等；宽屏下就是地图右缘。
    static let trailing: CGFloat = 20
    /// 指南针的最小占位；MapKit 给的实际尺寸更窄，按 44 算不会压到它。
    static let compassSize: CGFloat = 44

    static var compassBottom: CGFloat { PlannerMapViewport.locationTop + compassSize }

    /// 按钮上边缘距地图顶的偏移。紧凑布局贴在面板顶边上方 `gap`；宽屏没有浮起的面板，改排在指南针下方。
    ///
    /// 12-09 三球：拖动时按钮一抖一抖。根子是这里原来有一道「压到指南针就钉住」的钳位：
    /// 面板拖过那条线的瞬间按钮从跟手变成不动，跨过去又追上，位移断了就是抖。
    /// 现在不再钉按钮，按钮一直跟面板；只留安全区顶这一道，让它不出屏。
    /// 撞到指南针时由指南针让位（见 `compassYields`），不回头压按钮。
    static func topInset(panelTop: CGFloat?, safeTop: CGFloat, wideLayout: Bool) -> CGFloat {
        if wideLayout { return compassBottom + PlannerMapViewport.controlGap }
        let floor = safeTop
        guard let panelTop else { return safeTop + compassBottom + gap }
        return max(panelTop - gap - buttonSize, floor)
    }

    /// 指南针让位：按钮顶到指南针这一格时，指南针不画，按钮照旧跟着面板走。
    static func compassYields(recenterTop: CGFloat, safeTop: CGFloat) -> Bool {
        recenterTop < safeTop + compassBottom + PlannerMapViewport.controlGap
    }
}

/// 「回到原位」一轮点击里这一次该做什么：先摆正位置，再回默认比例尺，各管一次；都不偏时按钮隐藏。
struct RecenterNeed: Equatable {
    var positionOff: Bool
    var scaleOff: Bool
}

enum RecenterStep: Equatable {
    case recenter, resetScale, none, hidden

    /// `tap` 是本轮第几次点击，从 1 起；一轮最多两次，第三次重新开始。手动拖动或缩放地图、按钮隐藏也会重新计数。
    static func next(positionOff: Bool, scaleOff: Bool, tap: Int) -> RecenterStep {
        guard positionOff || scaleOff else { return .hidden }
        if (max(1, tap) - 1) % 2 == 0 { return positionOff ? .recenter : .resetScale }
        return scaleOff ? .resetScale : .none
    }
}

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

/// Which input moves the picker camera. It is recomputed on every recognizer event, so when one finger of a
/// pinch lifts the zoom stops at once and the remaining finger becomes a pan from where the map is now.
enum PickerGestureMode: Equatable {
    case idle
    case pan
    case twoFinger
    case zoomDrag

    /// `panTouches` counts the fingers on the pan recognizer. Two fingers that have not yet become a pinch or
    /// rotation move nothing, so the coordinate under the pin never shifts with their midpoint.
    static func resolve(zoomDragActive: Bool, pinchOrRotationActive: Bool, panActive: Bool, panTouches: Int) -> PickerGestureMode {
        if zoomDragActive { return .zoomDrag }
        if pinchOrRotationActive { return .twoFinger }
        if panActive, panTouches == 1 { return .pan }
        return .idle
    }

    /// A pan re-grabs the coordinate under the finger whenever it starts or resumes (after a pinch loses a
    /// finger, or a double-tap drag ends), so the map never jumps to where the old gesture's anchor was.
    static func regrabsPan(from previous: PickerGestureMode, to next: PickerGestureMode) -> Bool {
        next == .pan && previous != .pan
    }
}

/// The conditions that may change a preview camera. Live sheet occlusion is only padding, not a fit trigger.
struct PlannerMapPreviewFitKey: Equatable {
    struct Geometry: Equatable {
        let routes: [UUID]
        let origin: Coordinate?
        let destination: Coordinate?
    }

    let viewport: PlannerMapViewport
    let page: PlannerPage
    let geometry: Geometry
}

/// 起终点标记画谁。导航中位置点由系统画在脚下，再画自己的起点蓝点，走动时就并排两个蓝点。
enum RouteEndpointVisibility {
    static func showsOrigin(followsUser: Bool) -> Bool { !followsUser }
}

struct RouteMapView: UIViewRepresentable {
    let routes: [RouteCandidate]
    let selectedRouteID: UUID?
    let origin: Coordinate?
    let destination: Coordinate?
    /// 运动设置页终点上的针，与终点圆点并存；其余页面为 nil。
    let destinationPin: Coordinate?
    let showsUserLocation: Bool
    let showsCenterPin: Bool
    /// What the pin sits on, for VoiceOver: the map element reads as 「地图，针在…」.
    let centerPinAccessibilityName: String?
    let centerTarget: Coordinate?
    /// Bumped once per chosen search result: move `centerTarget` under the pin even after a gesture.
    var pickerFocusRequest = 0
    let followsUser: Bool
    /// 导航镜头：跟随、总览或手动。只在 `followsUser`（导航中）时生效。
    let navigationCamera: NavigationCameraMachine.Mode
    /// 总览要框住的剩余路线。
    let navigationOverviewBox: NavigationOverview.Box?
    let plannerPage: PlannerPage
    let isWideLayout: Bool
    let plannerSheetHeight: CGFloat
    let plannerMapInteractive: Bool
    let plannerLocationRequest: PlannerLocationRequest
    /// Each change returns the picker to the default scale about the pin.
    let scaleResetRequest: Int
    let plannerTransitionDetentFraction: CGFloat?
    /// 「回到原位」浮层上边缘在地图坐标里的位置；按钮不显示时为 nil。
    let plannerRecenterTop: CGFloat?
    let navigationObscuredTop: CGFloat
    let navigationObscuredBottom: CGFloat
    let reduceMotion: Bool
    let onPlannerViewport: (PlannerMapViewport) -> Void
    let onUserCameraGesture: () -> Void
    let claimPlannerLocation: (UUID, PlannerLocationFix) -> Bool
    let onPlannerLocationApplied: (UUID, Bool) -> Void
    let onRecenterNeed: (RecenterNeed) -> Void
    let onCameraMove: () -> Void
    let onCameraIdle: (Coordinate) -> Void
    let onSelectRoute: (UUID) -> Void
    let onNavigationGesture: (NavigationGesture) -> Void

    /// 导航中地图上的手势：按下、松手，或 MapKit 自己停了跟随。
    enum NavigationGesture { case began, ended, trackingLost }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LayoutMap {
        let map = LayoutMap(frame: .zero)
        let config = MKStandardMapConfiguration(elevationStyle: .flat)
        map.preferredConfiguration = config
        map.isPitchEnabled = false
        map.showsCompass = true
        map.showsScale = true
        // 当前位置蓝点保持系统蓝（区别于转青蓝的起点）；不复用 Theme.origin。
        map.tintColor = .systemBlue
        let coordinator = context.coordinator
        coordinator.install(on: map)
        map.delegate = coordinator
        RouteMapView.current = map
        return map
    }

    func updateUIView(_ map: LayoutMap, context: Context) {
        context.coordinator.update(self, on: map)
    }

    static func dismantleUIView(_ map: LayoutMap, coordinator: Coordinator) {
        map.delegate = nil
        map.onLayoutChange = nil
        map.showsUserLocation = false
        coordinator.invalidate()
        if RouteMapView.current === map { RouteMapView.current = nil }
    }

    /// 正在展示的主地图（弱引用）：波浪开场只截取这一张地图。
    private static weak var current: LayoutMap?

    @MainActor
    static func snapshotForStartTransition() -> UIImage? {
        guard let map = current, map.window != nil else { return nil }
        let size = map.bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }

        var complete = false
        let rect = CGRect(origin: .zero, size: size)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            complete = map.drawHierarchy(in: rect, afterScreenUpdates: false)
        }
        return complete ? image : nil
    }

    final class LayoutMap: MKMapView {
        var onLayoutChange: (() -> Void)?
        private var lastBounds = CGRect.zero
        private var lastSafeArea = UIEdgeInsets.zero
        private var lastWindowSafeArea = UIEdgeInsets.zero

        override func layoutSubviews() {
            super.layoutSubviews()
            let windowSafeArea = window?.safeAreaInsets ?? .zero
            guard bounds != lastBounds || safeAreaInsets != lastSafeArea || windowSafeArea != lastWindowSafeArea else { return }
            lastBounds = bounds
            lastSafeArea = safeAreaInsets
            lastWindowSafeArea = windowSafeArea
            onLayoutChange?()
        }
    }

    final class RouteLine: MKPolyline {
        var routeID: UUID?
        var highlighted = false
    }

    final class Endpoint: MKPointAnnotation {
        var isOrigin = false
    }

    final class DestinationPin: MKPointAnnotation {}

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var input: RouteMapView?
        private var pin = PickerPinView(image: Theme.centerPinImage)
        private let shadow = UIView()
        private let feedback = UIImpactFeedbackGenerator(style: .light)
        private var plannerViewport: PlannerMapViewport?
        private var pickerCoordinate: CLLocationCoordinate2D?
        private var previewFitKey: PlannerMapPreviewFitKey?
        private var navigationInsets: UIEdgeInsets?
        private var appliedCenter: Coordinate?
        private var appliedFocusRequest = 0
        private var plannerCompass: MKCompassButton?
        private var userClaimedPickerCamera = false
        private var cancelledPlannerRequest: UUID?
        private var plannerCommandTask: Task<Void, Never>?
        /// One camera writer at a time: pan, then zoom. `recenterToken` voids a stale animation completion.
        private enum RecenterStage { case idle, moving }
        private var recenterStage = RecenterStage.idle
        private var recenterToken = 0
        private var recenterRequestID: UUID?
        private weak var installedMap: LayoutMap?
        private var tweenLink: CADisplayLink?
        private var tweenStart: CFTimeInterval = 0
        private var tweenDuration: TimeInterval = 0
        private var tweenFrom: MKMapCamera?
        private var tweenTo: MKMapCamera?
        private var tweenCurve: CameraCurve = .easeInOut
        private var tweenPeak: Double = 1
        private var reportedNeed: RecenterNeed?
        private var tweenToken = 0
        private var tweenCompletion: (() -> Void)?
        private var following = false
        /// 跟随缩放区间设在了哪个地图上；地图重建或换实例时要重设。
        private weak var zoomRangeMap: LayoutMap?
        private var pinLifted = false
        private var gestureMove = false
        private var moving = false
        private var transitioningTrackingMode = false
        private var cameraRevision = 0
        private var lines: [RouteLine] = []
        private var endpoints: [Endpoint] = []
        private var destinationPin: DestinationPin?
        private var fitPoints: [Coordinate] = []
        private var lastGeometry: PlannerMapPreviewFitKey.Geometry?
        private var lastSelection: UUID?
        /// 导航进出会改「画不画起点」：位置点由系统画，自己的起点蓝点要让开。
        private var lastFollowsUser: Bool?
        private var layoutTask: Task<Void, Never>?
        private var idleTask: Task<Void, Never>?
        private var needsInitialCamera = true
        private var needsPickerCenter = false

        // The picker drives its own camera while the pin is shown: MapKit's pinch, rotate and scroll are off,
        // so one writer keeps the pin's coordinate under the pin.
        private var pickerPan: UIPanGestureRecognizer?
        private var pickerPinch: UIPinchGestureRecognizer?
        private var pickerRotation: UIRotationGestureRecognizer?
        private var pickerZoomDrag: UILongPressGestureRecognizer?
        private var pickerTwoFingerTap: PickerTwoFingerTapRecognizer?
        private var compassTapGesture: UITapGestureRecognizer?
        private var pickerGesturesEnabled = false
        private var savedMapGestureOptions = (zoom: true, scroll: true, rotate: true)
        private var pickerSessionActive = false
        private var pickerMode = PickerGestureMode.idle
        /// The coordinate held under the finger while panning, and where that finger is.
        private var pickerGrab: (point: CGPoint, coordinate: CLLocationCoordinate2D)?
        /// The coordinate that stays under the pin during a zoom or rotation.
        private var pickerPin: CLLocationCoordinate2D?
        private var pickerBaseDistance = 0.0
        private var pickerBaseHeading = 0.0
        private var pickerPinchReference: CGFloat = 1
        private var pickerRotationReference = 0.0
        private var pickerTwoFingerKey: (pinch: Bool, rotation: Bool)?
        private var pickerZoomDragStartY: CGFloat = 0
        /// Release-speed tracking for the pinch/rotation glide: raw recognizer values and when they were sampled.
        private var pickerTwoFingerSample: (time: CFTimeInterval, scale: Double, angle: Double, pinch: Bool, rotation: Bool)?
        private var pickerTwoFingerRates: (zoom: Double, rotation: Double)?
        private var pickerLink: CADisplayLink?
        private var pickerLinkTime: CFTimeInterval = 0
        private var pickerStep: ((TimeInterval) -> Bool)?

        func install(on map: LayoutMap) {
            installedMap = map
            pin.isUserInteractionEnabled = false
            pin.isAccessibilityElement = true
            pin.accessibilityTraits = .adjustable
            pin.accessibilityLabel = "地图"
            pin.onAdjust = { [weak self] zoomIn in
                guard let self, let map = self.installedMap, let anchor = self.plannerViewport?.pickerAnchor,
                      let coordinate = self.validCoordinate(at: anchor, on: map) else { return }
                self.adjustPicker(zoomIn: zoomIn, pinning: coordinate, at: anchor, on: map)
            }
            pin.contentMode = .center
            shadow.frame.size = CGSize(width: 6, height: 3)
            shadow.backgroundColor = UIColor.black.withAlphaComponent(0.35)
            shadow.layer.cornerRadius = 1.5
            shadow.isUserInteractionEnabled = false
            map.addSubview(shadow)
            map.addSubview(pin)
            let tap = UITapGestureRecognizer(target: self, action: #selector(routeTap(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            map.addGestureRecognizer(tap)
            installPickerGestures(on: map)
            // Observe native recognizers without adding competing gestures (including double taps).
            observeCameraGestures(in: map)
            map.onLayoutChange = { [weak self, weak map] in
                guard let self, let map else { return }
                self.observeCameraGestures(in: map)
                self.scheduleLayout(on: map)
            }
        }

        func invalidate() {
            stopPickerLink()
            layoutTask?.cancel()
            idleTask?.cancel()
            plannerCommandTask?.cancel()
            endTween()
            recenterToken += 1
            recenterStage = .idle
            recenterRequestID = nil
            input = nil
        }

        func update(_ next: RouteMapView, on map: LayoutMap) {
            let previous = input
            input = next
            if recenterStage != .idle, next.plannerLocationRequest.id != recenterRequestID || next.followsUser {
                stopRecenter(on: map)
            }
            if map.showsCompass != next.followsUser { map.showsCompass = next.followsUser }
            if next.followsUser { plannerCompass?.isHidden = true }
            if map.showsUserLocation != next.showsUserLocation { map.showsUserLocation = next.showsUserLocation }
            let enteredPicker = next.showsCenterPin && previous?.showsCenterPin != true
            let exitedPicker = !next.showsCenterPin && previous?.showsCenterPin == true
            if enteredPicker {
                needsPickerCenter = true
                userClaimedPickerCamera = false
                reportedNeed = nil
            }
            if exitedPicker {
                appliedCenter = nil
                pickerCoordinate = nil
                moving = false
                gestureMove = false
                setPinLifted(false, animated: false)
                idleTask?.cancel()
            }
            pin.isHidden = !next.showsCenterPin
            shadow.isHidden = !next.showsCenterPin
            let pinLabel = next.centerPinAccessibilityName
                .flatMap { $0.isEmpty || $0 == Place.unnamedPinName ? nil : "地图，针在\($0)" } ?? "地图"
            if pin.accessibilityLabel != pinLabel { pin.accessibilityLabel = pinLabel }
            // Only the picker takes the camera over; followed navigation keeps MapKit's own gestures.
            setPickerGestures(next.showsCenterPin && !next.followsUser, on: map)
            let geometryChanged = render(next, on: map)
            updateDestinationPin(next.destinationPin, on: map)
            if next.followsUser { plannerViewport = nil } else { navigationInsets = nil }
            if next.followsUser || next.showsCenterPin { previewFitKey = nil }
            let insetChanged = next.followsUser && updateNavigationInsets(next, on: map)
            if !next.followsUser, previous?.followsUser == true {
                following = false
                clearFollowZoomRange(on: map)
                setTracking(.none, animated: false, on: map)
            }
            let cameraChanged = next.followsUser
                && (previous?.followsUser != true || previous?.navigationCamera != next.navigationCamera)
            if cameraChanged {
                switch next.navigationCamera {
                case .following:
                    following = true
                    setTracking(.followWithHeading, animated: !next.reduceMotion, on: map)
                    applyFollowZoomRange(on: map)
                case .overview, .manual:
                    following = false
                    clearFollowZoomRange(on: map)
                    setTracking(.none, animated: false, on: map)
                }
            }
            guard !map.bounds.isEmpty else { return }
            if let previous, previous.scaleResetRequest != next.scaleResetRequest {
                userClaimedPickerCamera = true
                resetScale(on: map)
            }
            if !next.followsUser {
                updatePlannerViewport(next, on: map)
                reportRecenterNeed(on: map)
            } else if next.navigationCamera == .overview,
                      (next.navigationCamera != previous?.navigationCamera || geometryChanged || insetChanged) {
                fitNavigationOverview(next, on: map)
            }
        }

        private func scheduleLayout(on map: LayoutMap) {
            layoutTask?.cancel()
            layoutTask = Task { @MainActor [weak self, weak map] in
                guard !Task.isCancelled, let self, let map, let input = self.input, !map.bounds.isEmpty else { return }
                if input.followsUser {
                    _ = self.updateNavigationInsets(input, on: map)
                    if self.following { self.applyFollowZoomRange(on: map) }
                    else if input.navigationCamera == .overview { self.fitNavigationOverview(input, on: map) }
                } else {
                    self.updatePlannerViewport(input, on: map)
                }
            }
        }

        private func updatePlannerViewport(_ input: RouteMapView, on map: LayoutMap) {
            // Compact maps are full bleed; use the window's hardware safe area rather than
            // local UIKit insets potentially affected by a presentation or keyboard.
            let safeArea = input.isWideLayout ? map.safeAreaInsets : map.window?.safeAreaInsets ?? .zero
            let viewport = PlannerMapViewport(bounds: map.bounds, safeArea: safeArea, isWideLayout: input.isWideLayout)
            let viewportChanged = plannerViewport != viewport
            if viewportChanged {
                plannerViewport = viewport
                setMargins(viewport.controlMargins, usingNativeSafeArea: false, on: map)
                Task { @MainActor [weak self] in
                    guard let self, self.plannerViewport == viewport else { return }
                    self.input?.onPlannerViewport(viewport)
                }
            }
            updatePlannerCompass(input, viewport: viewport, on: map)
            defer { schedulePlannerCommand(on: map) }

            if input.showsCenterPin {
                if viewportChanged || needsPickerCenter {
                    let anchor = viewport.pickerAnchor
                    pin.bounds = CGRect(origin: .zero, size: pin.image?.size ?? .zero)
                    pin.center = CGPoint(x: anchor.x, y: anchor.y - pin.bounds.height / 2)
                    shadow.center = anchor
                }
                let focusRequested = input.pickerFocusRequest != appliedFocusRequest
                if needsInitialCamera || needsPickerCenter || focusRequested || input.centerTarget != appliedCenter {
                    needsPickerCenter = false
                    appliedFocusRequest = input.pickerFocusRequest
                    if focusRequested, !needsInitialCamera, let target = input.centerTarget {
                        focusPicker(on: target, on: map)
                    } else if !userClaimedPickerCamera && input.plannerLocationRequest.id == nil {
                        applyPickerCenter(input.centerTarget, in: viewport, on: map)
                    } else {
                        // Consume a stale launch center without letting it snap back after a gesture.
                        needsInitialCamera = false
                        appliedCenter = input.centerTarget
                    }
                } else if viewportChanged, !moving, let pickerCoordinate {
                    align(pickerCoordinate, toPinOn: map, animated: false)
                }
            } else if let lastGeometry {
                let key = PlannerMapPreviewFitKey(viewport: viewport, page: input.plannerPage, geometry: lastGeometry)
                guard previewFitKey != key else { return }
                let enteredPage = previewFitKey?.page != key.page
                previewFitKey = key
                let padding = viewport.previewPadding(
                    sheetHeight: input.plannerSheetHeight,
                    transitionDetentFraction: enteredPage ? input.plannerTransitionDetentFraction : nil
                )
                fitCamera(padding: padding, on: map)
            }
        }

        private func updatePlannerCompass(_ input: RouteMapView, viewport: PlannerMapViewport, on map: LayoutMap) {
            let compass: MKCompassButton
            if let plannerCompass { compass = plannerCompass }
            else {
                compass = MKCompassButton(mapView: map)
                compass.compassVisibility = .adaptive
                // Observe taps without replacing or delaying MapKit's own interaction or accessibility.
                let tap = UITapGestureRecognizer(target: self, action: #selector(compassTap(_:)))
                tap.delegate = self
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                compass.addGestureRecognizer(tap)
                map.addSubview(compass)
                plannerCompass = compass
                compassTapGesture = tap
            }
            // With the pin shown the compass turn is ours, so the tap must win over MapKit's own center pivot.
            if let tap = compassTapGesture {
                let takesOver = input.showsCenterPin
                tap.cancelsTouchesInView = takesOver
                tap.delaysTouchesBegan = takesOver
                tap.delaysTouchesEnded = takesOver
            }
            let safeBounds = viewport.bounds.inset(by: viewport.safeArea)
            let size = compass.intrinsicContentSize
            let width = size.width > 0 ? size.width : 44
            let height = size.height > 0 ? size.height : 44
            let visible = viewport.visibleBounds(sheetHeight: plannerOcclusion(input, viewport: viewport))
            // 右上角是浮层「回到原位」让出来的位置：指南针占安全区顶下的第一格，
            // 浮层按钮要么在面板顶边上方（紧凑），要么在指南针下方（宽屏），两者不重叠。
            let y = safeBounds.minY + PlannerMapViewport.locationTop
            let x = map.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? safeBounds.minX + PlannerMapViewport.locationTrailing + (PlannerMapViewport.locationSize - width) / 2
                : safeBounds.maxX - PlannerMapViewport.locationTrailing - (PlannerMapViewport.locationSize + width) / 2
            compass.frame = CGRect(x: x, y: y, width: width, height: height)
            // 右上角那颗「回到原位」顶到这一格时，指南针让开，不把按钮钉住（12-09 三球）。
            let yields = input.plannerRecenterTop.map {
                RecenterOverlayLayout.compassYields(recenterTop: $0, safeTop: safeBounds.minY)
            } ?? false
            compass.isHidden = yields || compass.frame.maxY > visible.maxY
        }

        private func plannerOcclusion(_ input: RouteMapView, viewport: PlannerMapViewport) -> CGFloat {
            input.plannerSheetHeight > 0 ? input.plannerSheetHeight + viewport.safeArea.bottom : 0
        }

        private func schedulePlannerCommand(on map: LayoutMap) {
            guard input?.plannerMapInteractive == true, input?.plannerLocationRequest.phase == .refreshing,
                  plannerCommandTask == nil else { return }
            // This task is a wake-up, not a command for a captured request ID. If a
            // retry comes in before it runs, it services the latest input instead.
            plannerCommandTask = Task { @MainActor [weak self, weak map] in
                guard let self else { return }
                defer { self.plannerCommandTask = nil }
                // Use the blue dot as it is now; the request decides whether it is recent enough or needs a
                // correction. No blue dot yet, or refused: the next delivery wakes this again.
                guard !Task.isCancelled, let map, let input = self.input,
                      input.plannerMapInteractive, !input.followsUser, let id = input.plannerLocationRequest.id,
                      input.plannerLocationRequest.phase == .refreshing, self.cancelledPlannerRequest != id,
                      map.showsUserLocation else { return }
                let userLocation = map.userLocation
                guard let fix = userLocation.location.flatMap({ PlannerLocationFix(coordinate: userLocation.coordinate, location: $0) }),
                      input.claimPlannerLocation(id, fix) else { return }
                guard let viewport = self.plannerViewport else { return }
                let sheetHeight = self.plannerOcclusion(input, viewport: viewport)
                // Use the same validated native annotation snapshot, with no coordinate conversion.
                // On the picker the blue dot lands on the pin tip, so the pin keeps pointing at where you are.
                let anchor = viewport.recenterAnchor(showsCenterPin: input.showsCenterPin, sheetHeight: sheetHeight)
                // 页面已经判定按钮可用（地图上放得下，或落在面板标题行里）：这里不再按可见高度否决。
                let outcome = self.recenter(fix.coordinate, at: anchor, requestID: id, on: map,
                                            animated: !input.reduceMotion)
                if outcome != .failed, input.showsCenterPin { self.userClaimedPickerCamera = true }
                // An animated recenter reports when its flight ends.
                if outcome != .started { input.onPlannerLocationApplied(id, outcome == .done) }
            }
        }

        private enum RecenterOutcome { case failed, done, started }

        /// Put you at the anchor at the current scale; heading carries over. A correction replaces a flight
        /// still under way. With reduced motion it just lands.
        private func recenter(_ coordinate: CLLocationCoordinate2D, at anchor: CGPoint, requestID: UUID,
                              on map: LayoutMap, animated: Bool) -> RecenterOutcome {
            guard CLLocationCoordinate2DIsValid(coordinate), let shown = validCoordinate(at: anchor, on: map),
                  let width = visibleWidthMeters(at: anchor, on: map),
                  let move = PlannerMapCamera.recenterMove(center: map.camera.centerCoordinate, shown: shown, target: coordinate,
                                                           visibleWidthMeters: width) else { return .failed }
            return fly(move, requestID: requestID, on: map, animated: animated)
        }

        /// Back to the default scale about the recenter anchor; the place under it stays.
        private func resetScale(on map: LayoutMap) {
            guard let input, !input.followsUser, let viewport = plannerViewport else { return }
            let anchor = viewport.recenterAnchor(showsCenterPin: input.showsCenterPin,
                                                 sheetHeight: plannerOcclusion(input, viewport: viewport))
            guard let shown = validCoordinate(at: anchor, on: map), let width = visibleWidthMeters(at: anchor, on: map),
                  let move = PlannerMapCamera.scaleResetMove(center: map.camera.centerCoordinate, shown: shown,
                                                             visibleWidthMeters: width) else { return }
            _ = fly(move, requestID: nil, on: map, animated: !input.reduceMotion)
        }

        private func fly(_ move: PlannerMapCamera.CameraMove, requestID: UUID?, on map: LayoutMap, animated: Bool) -> RecenterOutcome {
            stopRecenter(on: map)
            interruptPickerMotion(on: map)
            let base = map.camera.copy() as! MKMapCamera
            let camera = base.copy() as! MKMapCamera
            camera.centerCoordinate = move.center
            camera.centerCoordinateDistance *= move.distanceScale
            guard animated, move.duration > 0 else {
                map.setCamera(camera, animated: false)
                return .done
            }
            recenterToken += 1
            recenterRequestID = requestID
            recenterStage = .moving
            let token = recenterToken
            animateCamera(from: base, to: camera, duration: move.duration, peak: move.peak,
                          curve: move.distanceScale == 1 ? .easeInOut : .easeOut, token: token, on: map) { [weak self, weak map] in
                guard let self, let map else { return }
                self.finishRecenter(requestID: requestID, token: token, on: map)
            }
            return .started
        }

        /// Ground width across the screen at the pin's height; unlike `visibleMapRect`, heading does not change it.
        private func visibleWidthMeters(at anchor: CGPoint, on map: LayoutMap) -> Double? {
            guard let left = validCoordinate(at: CGPoint(x: map.bounds.minX, y: anchor.y), on: map),
                  let right = validCoordinate(at: CGPoint(x: map.bounds.maxX, y: anchor.y), on: map) else { return nil }
            let meters = CLLocation(latitude: left.latitude, longitude: left.longitude)
                .distance(from: CLLocation(latitude: right.latitude, longitude: right.longitude))
            return meters.isFinite && meters > 0 ? meters : nil
        }

        /// Tells the page whether the blue dot is off the pin and the map off the default scale.
        private func reportRecenterNeed(on map: LayoutMap) {
            guard let input, !input.followsUser, recenterStage == .idle, let viewport = plannerViewport else { return }
            let anchor = viewport.recenterAnchor(showsCenterPin: input.showsCenterPin,
                                                 sheetHeight: plannerOcclusion(input, viewport: viewport))
            guard let width = visibleWidthMeters(at: anchor, on: map) else { return }
            var positionOff = true
            if map.showsUserLocation, map.userLocation.location != nil, CLLocationCoordinate2DIsValid(map.userLocation.coordinate) {
                let dot = map.convert(map.userLocation.coordinate, toPointTo: map)
                positionOff = hypot(dot.x - anchor.x, dot.y - anchor.y) > PlannerMapCamera.recenterSlop
            }
            let need = RecenterNeed(positionOff: positionOff, scaleOff: PlannerMapCamera.isScaleOff(visibleWidthMeters: width))
            guard need != reportedNeed else { return }
            reportedNeed = need
            // UIKit can call in while SwiftUI is updating the representable.
            Task { @MainActor [weak self] in
                guard let self, self.reportedNeed == need else { return }
                self.input?.onRecenterNeed(need)
            }
        }

        private enum CameraCurve {
            case easeInOut, easeOut

            func value(_ t: Double) -> Double {
                let t = min(1, max(0, t))
                switch self {
                case .easeInOut: return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                case .easeOut: return 1 - pow(1 - t, 3)
                }
            }
        }

        /// MapKit has no camera animation with a chosen duration, so each segment is stepped by hand:
        /// one camera write per frame, which also makes a user gesture stop exactly where the map is.
        private func animateCamera(from base: MKMapCamera, to camera: MKMapCamera, duration: TimeInterval, peak: Double = 1,
                                   curve: CameraCurve, token: Int, on map: LayoutMap, then next: @escaping () -> Void) {
            endTween()
            guard duration > 0 else { map.setCamera(camera, animated: false); next(); return }
            tweenFrom = base
            tweenTo = camera
            tweenDuration = duration
            tweenPeak = peak.isFinite ? max(1, peak) : 1
            tweenCurve = curve
            tweenStart = CACurrentMediaTime()
            tweenToken = token
            tweenCompletion = next
            let link = CADisplayLink(target: self, selector: #selector(stepTween))
            link.add(to: .main, forMode: .common)
            tweenLink = link
        }

        @objc private func stepTween() {
            guard let map = installedMap, let from = tweenFrom, let to = tweenTo else { endTween(); return }
            let raw = tweenDuration > 0 ? (CACurrentMediaTime() - tweenStart) / tweenDuration : 1
            applyTween(from: from, to: to, progress: tweenCurve.value(raw), lift: pow(tweenPeak, sin(.pi * min(1, max(0, raw)))), on: map)
            guard raw >= 1, recenterToken == tweenToken else { return }
            let completion = tweenCompletion
            endTween()
            completion?()
        }

        /// `lift` pulls the camera out mid-flight (1 at both ends), so a long move reads as out, across and in.
        private func applyTween(from: MKMapCamera, to: MKMapCamera, progress: Double, lift: Double = 1, on map: LayoutMap) {
            let camera = map.camera.copy() as! MKMapCamera
            let start = MKMapPoint(from.centerCoordinate), end = MKMapPoint(to.centerCoordinate)
            let world = MKMapRect.world.width
            var dx = end.x - start.x
            if dx > world / 2 { dx -= world } else if dx < -world / 2 { dx += world }
            var x = (start.x + dx * progress).truncatingRemainder(dividingBy: world)
            if x < 0 { x += world }
            let y = start.y + (end.y - start.y) * progress
            camera.centerCoordinate = MKMapPoint(x: x, y: y).coordinate
            // Distance grows geometrically, so the zoom reads as even rather than slow then sudden.
            let ratio = to.centerCoordinateDistance / from.centerCoordinateDistance
            camera.centerCoordinateDistance = min(PlannerMapCamera.pickerDistanceRange.upperBound,
                                                  from.centerCoordinateDistance * pow(ratio, progress) * lift)
            map.setCamera(camera, animated: false)
        }

        private func endTween() {
            tweenLink?.invalidate()
            tweenLink = nil
            tweenFrom = nil
            tweenTo = nil
            tweenCompletion = nil
        }

        private func finishRecenter(requestID: UUID?, token: Int, on map: LayoutMap) {
            guard recenterToken == token else { return }
            recenterStage = .idle
            recenterRequestID = nil
            setPinLifted(false, animated: true)
            reportIdle(on: map)
            if let requestID { input?.onPlannerLocationApplied(requestID, true) }
        }

        /// Stop where the camera is now. No next segment starts and nothing pulls the map back.
        private func stopRecenter(on map: LayoutMap) {
            guard recenterStage != .idle else { return }
            recenterToken += 1
            recenterStage = .idle
            recenterRequestID = nil
            endTween()
        }

        private let observedCameraGestures = NSHashTable<UIGestureRecognizer>.weakObjects()

        private func observeCameraGestures(in view: UIView) {
            for recognizer in view.gestureRecognizers ?? [] where !observedCameraGestures.contains(recognizer) {
                let cameraTap = (recognizer as? UITapGestureRecognizer).map {
                    $0.numberOfTapsRequired > 1 || $0.numberOfTouchesRequired > 1
                } ?? false
                if cameraTap || recognizer is UIPanGestureRecognizer || recognizer is UIPinchGestureRecognizer
                    || recognizer is UIRotationGestureRecognizer {
                    recognizer.addTarget(self, action: #selector(cameraGesture(_:)))
                    observedCameraGestures.add(recognizer)
                }
            }
            view.subviews.forEach(observeCameraGestures(in:))
        }

        @objc private func cameraGesture(_ gesture: UIGestureRecognizer) {
            if input?.followsUser == true {
                reportNavigationGesture(gesture)
                return
            }
            if gesture.state == .began || (gesture is UITapGestureRecognizer && gesture.state == .ended) {
                cancelForUserGesture()
            }
        }

        /// 导航中拖动、缩放、旋转或双击缩放：按下离开跟随，松手开始数 8 秒。
        private func reportNavigationGesture(_ gesture: UIGestureRecognizer) {
            guard let input else { return }
            if gesture is UITapGestureRecognizer {
                guard gesture.state == .ended else { return }
                input.onNavigationGesture(.began)
                input.onNavigationGesture(.ended)
                return
            }
            switch gesture.state {
            case .began: input.onNavigationGesture(.began)
            case .ended, .cancelled, .failed: input.onNavigationGesture(.ended)
            default: break
            }
        }

        @objc private func compassTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, input?.plannerMapInteractive == true else { return }
            cancelForUserGesture()
            // The pin keeps its place: turn the map under it instead of pivoting about the camera center.
            guard input?.showsCenterPin == true, let map = installedMap,
                  let anchor = plannerViewport?.pickerAnchor,
                  let coordinate = validCoordinate(at: anchor, on: map) else { return }
            startCompassTurn(pinning: coordinate, at: anchor, on: map)
        }

        private func cancelForUserGesture() {
            guard let input, !input.followsUser else { return }
            if let map = installedMap { stopRecenter(on: map) }
            userClaimedPickerCamera = true
            cancelledPlannerRequest = input.plannerLocationRequest.id
            input.onUserCameraGesture()
        }

        // MARK: Picker camera

        private func installPickerGestures(on map: LayoutMap) {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
            pan.minimumNumberOfTouches = 1
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
            let rotation = UIRotationGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
            // Tap once, then press and drag: one-finger zoom. Without a drag it is a plain double tap.
            let zoomDrag = UILongPressGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
            zoomDrag.numberOfTapsRequired = 1
            zoomDrag.minimumPressDuration = 0
            zoomDrag.allowableMovement = .greatestFiniteMagnitude
            let twoFingerTap = PickerTwoFingerTapRecognizer(target: self, action: #selector(pickerTwoFingerTapped(_:)))
            for recognizer in [pan, pinch, rotation, zoomDrag] as [UIGestureRecognizer] {
                recognizer.delegate = self
                recognizer.cancelsTouchesInView = false
                recognizer.isEnabled = false
                // Same observer as MapKit's own recognizers: a user gesture cancels a running recenter.
                recognizer.addTarget(self, action: #selector(cameraGesture(_:)))
                observedCameraGestures.add(recognizer)
                map.addGestureRecognizer(recognizer)
            }
            // The tap is handled once, when it ends: it stops a running camera move and zooms out about the pin.
            twoFingerTap.delegate = self
            twoFingerTap.cancelsTouchesInView = false
            twoFingerTap.isEnabled = false
            observedCameraGestures.add(twoFingerTap)
            map.addGestureRecognizer(twoFingerTap)
            pickerPan = pan
            pickerPinch = pinch
            pickerRotation = rotation
            pickerZoomDrag = zoomDrag
            pickerTwoFingerTap = twoFingerTap
        }

        private var pickerRecognizers: [UIGestureRecognizer] {
            [pickerPan, pickerPinch, pickerRotation, pickerZoomDrag, pickerTwoFingerTap].compactMap { $0 }
        }

        private func isPickerRecognizer(_ gesture: UIGestureRecognizer) -> Bool {
            pickerRecognizers.contains { $0 === gesture }
        }

        private func isActive(_ gesture: UIGestureRecognizer?) -> Bool {
            gesture.map { $0.state == .began || $0.state == .changed } ?? false
        }

        private var anyPickerGestureActive: Bool {
            isActive(pickerPan) || isActive(pickerPinch) || isActive(pickerRotation) || isActive(pickerZoomDrag)
        }

        private func setPickerGestures(_ enabled: Bool, on map: LayoutMap) {
            guard enabled != pickerGesturesEnabled else { return }
            pickerGesturesEnabled = enabled
            if enabled {
                savedMapGestureOptions = (map.isZoomEnabled, map.isScrollEnabled, map.isRotateEnabled)
                map.isZoomEnabled = false
                map.isScrollEnabled = false
                map.isRotateEnabled = false
            } else {
                endPickerSession(on: map)
                pickerMode = .idle
                map.isZoomEnabled = savedMapGestureOptions.zoom
                map.isScrollEnabled = savedMapGestureOptions.scroll
                map.isRotateEnabled = savedMapGestureOptions.rotate
            }
            pickerRecognizers.forEach { $0.isEnabled = enabled }
        }

        /// One handler for every picker recognizer. The mode is recomputed from the recognizers' states on each
        /// event, so a finger lifting out of a pinch stops the zoom right there and the remaining finger pans.
        @objc private func pickerGesture(_ gesture: UIGestureRecognizer) {
            guard pickerGesturesEnabled, let map = installedMap, let anchor = plannerViewport?.pickerAnchor else { return }
            if gesture.state == .began { stopRecenter(on: map) }
            guard recenterStage == .idle else { return }
            let mode = PickerGestureMode.resolve(
                zoomDragActive: isActive(pickerZoomDrag),
                pinchOrRotationActive: isActive(pickerPinch) || isActive(pickerRotation),
                panActive: isActive(pickerPan), panTouches: pickerPan?.numberOfTouches ?? 0)
            let previous = pickerMode
            pickerMode = mode
            if mode != .idle {
                stopPickerLink()
                beginPickerSession(on: map)
            }
            switch mode {
            case .pan:
                guard let pan = pickerPan else { break }
                let point = pan.location(in: map)
                if PickerGestureMode.regrabsPan(from: previous, to: mode) {
                    // A fresh pan holds the spot where the finger first touched; a resumed one holds where it is now.
                    let start = pan.state == .began ? CGPoint(x: point.x - pan.translation(in: map).x,
                                                              y: point.y - pan.translation(in: map).y) : point
                    guard let coordinate = validCoordinate(at: start, on: map) else { break }
                    pickerGrab = (start, coordinate)
                }
                if let grab = pickerGrab { applyPickerCamera(distance: nil, heading: nil, pinning: grab.coordinate, at: point, on: map) }
            case .twoFinger:
                updateTwoFinger(previous: previous, anchor: anchor, on: map)
            case .zoomDrag:
                updateZoomDrag(previous: previous, anchor: anchor, on: map)
            case .idle:
                // A double tap with no drag leaves the camera alone; only a lifted pan glides on.
                if previous == .pan, gesture === pickerPan, gesture.state == .ended, let pan = pickerPan {
                    startInertia(velocity: pan.velocity(in: map), on: map)
                }
                // A pinch/rotation glides only when both fingers left; one remaining finger pans instead.
                if previous == .twoFinger, !anyPickerGestureActive, (pickerPan?.numberOfTouches ?? 0) == 0 {
                    startGlide(on: map)
                }
                if !anyPickerGestureActive, pickerLink == nil { endPickerSession(on: map) }
            }
        }

        private func updateTwoFinger(previous: PickerGestureMode, anchor: CGPoint, on map: LayoutMap) {
            guard let pinch = pickerPinch, let rotation = pickerRotation else { return }
            let key = (pinch: isActive(pinch), rotation: isActive(rotation))
            if previous != .twoFinger || key != pickerTwoFingerKey ?? key {
                // New baseline (also when the second recognizer joins late) so nothing steps by its threshold.
                if previous != .twoFinger {
                    pickerPin = validCoordinate(at: anchor, on: map)
                    // A new gesture starts without the previous gesture's release speed.
                    pickerTwoFingerRates = nil
                }
                pickerBaseDistance = map.camera.centerCoordinateDistance
                pickerBaseHeading = map.camera.heading
                pickerPinchReference = pinch.scale
                // A rotation that is already turning the map keeps what it has applied; a fresh one starts at zero.
                let turning = previous == .twoFinger && (pickerTwoFingerKey?.rotation ?? false)
                pickerRotationReference = turning ? PlannerMapCamera.rotationBeyondDeadZone(rotation.rotation) : 0
                // The applied angle jumps when the reference is rebased, so the next sample starts a new interval.
                pickerTwoFingerSample = nil
            }
            pickerTwoFingerKey = key
            recordTwoFingerRates(key: key, pinch: pinch, rotation: rotation)
            guard let coordinate = pickerPin else { return }
            let distance = key.pinch
                ? PlannerMapCamera.pinchDistance(base: pickerBaseDistance, scale: pinch.scale / pickerPinchReference) : nil
            let heading = key.rotation
                ? PlannerMapCamera.pickerHeading(base: pickerBaseHeading, rotation: rotation.rotation, applied: pickerRotationReference) : nil
            applyPickerCamera(distance: distance, heading: heading, pinning: coordinate, at: anchor, on: map)
        }

        private func updateZoomDrag(previous: PickerGestureMode, anchor: CGPoint, on map: LayoutMap) {
            guard let drag = pickerZoomDrag else { return }
            let y = drag.location(in: map).y
            if previous != .zoomDrag {
                pickerPin = validCoordinate(at: anchor, on: map)
                pickerBaseDistance = map.camera.centerCoordinateDistance
                pickerZoomDragStartY = y
            }
            guard let coordinate = pickerPin else { return }
            let distance = PlannerMapCamera.dragDistance(base: pickerBaseDistance, dragUp: pickerZoomDragStartY - y)
            applyPickerCamera(distance: distance, heading: nil, pinning: coordinate, at: anchor, on: map)
        }

        /// One camera write per event: `PlannerMapCamera` solves the center that keeps `coordinate` under
        /// `point` for the new distance and heading before anything is set.
        private func applyPickerCamera(distance: Double?, heading: Double?, pinning coordinate: CLLocationCoordinate2D,
                                       at point: CGPoint, on map: LayoutMap) {
            guard let camera = PlannerMapCamera.pinnedCamera(on: map, pin: coordinate, at: point,
                                                             distance: distance, heading: heading) else { return }
            map.setCamera(camera, animated: false)
        }

        private func beginPickerSession(on map: LayoutMap) {
            guard !pickerSessionActive else { return }
            pickerSessionActive = true
            cameraRevision += 1
            idleTask?.cancel()
            moving = true
            gestureMove = true
            setPinLifted(true, animated: true)
            let token = cameraRevision
            Task { @MainActor [weak self] in
                guard let self, self.cameraRevision == token, self.moving, self.input?.showsCenterPin == true else { return }
                self.input?.onCameraMove()
            }
        }

        /// The gesture is over: report the stop once, so the pin place is looked up once.
        private func endPickerSession(on map: LayoutMap) {
            stopPickerLink()
            pickerGrab = nil
            pickerPin = nil
            pickerTwoFingerKey = nil
            pickerTwoFingerSample = nil
            pickerTwoFingerRates = nil
            guard pickerSessionActive else { return }
            pickerSessionActive = false
            guard input?.showsCenterPin == true else { return }
            moving = false
            gestureMove = false
            setPinLifted(false, animated: true)
            reportIdle(on: map)
        }

        private func interruptPickerMotion(on map: LayoutMap) {
            guard pickerLink != nil else { return }
            stopPickerLink()
            if !anyPickerGestureActive { endPickerSession(on: map) }
        }

        private func startPickerLink(_ step: @escaping (TimeInterval) -> Bool) {
            stopPickerLink()
            pickerStep = step
            pickerLinkTime = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(stepPickerLink))
            link.add(to: .main, forMode: .common)
            pickerLink = link
        }

        private func stopPickerLink() {
            pickerLink?.invalidate()
            pickerLink = nil
            pickerStep = nil
        }

        @objc private func stepPickerLink() {
            let now = CACurrentMediaTime()
            let dt = min(0.1, now - pickerLinkTime)
            pickerLinkTime = now
            guard let map = installedMap, let step = pickerStep else { stopPickerLink(); return }
            if !step(dt) {
                stopPickerLink()
                if !anyPickerGestureActive { endPickerSession(on: map) }
            }
        }

        /// The map keeps gliding after a one-finger pan lifts, holding the same coordinate under the sliding point.
        private func startInertia(velocity: CGPoint, on map: LayoutMap) {
            guard let grab = pickerGrab, PlannerMapCamera.inertia(velocity: velocity, dt: 1 / 60) != nil else { return }
            var speed = velocity
            var point = pickerPan?.location(in: map) ?? grab.point
            startPickerLink { [weak self, weak map] dt in
                guard let self, let map, let step = PlannerMapCamera.inertia(velocity: speed, dt: dt) else { return false }
                speed = step.velocity
                point = CGPoint(x: point.x + step.offset.x, y: point.y + step.offset.y)
                self.applyPickerCamera(distance: nil, heading: nil, pinning: grab.coordinate, at: point, on: map)
                return true
            }
        }

        /// Speed of the pinch and rotation recognizers between two events: zoom in ln(scale)/s, rotation in rad/s.
        /// Rotation is measured past the dead zone, so a release inside it never glides the map into turning.
        private func recordTwoFingerRates(key: (pinch: Bool, rotation: Bool),
                                          pinch: UIPinchGestureRecognizer, rotation: UIRotationGestureRecognizer) {
            let now = CACurrentMediaTime()
            let scale = key.pinch ? Double(pinch.scale) : 0
            let angle = key.rotation
                ? PlannerMapCamera.rotationBeyondDeadZone(rotation.rotation) - pickerRotationReference : 0
            if let last = pickerTwoFingerSample, now > last.time {
                let dt = now - last.time
                let zoom = key.pinch && last.pinch && scale > 0 && last.scale > 0
                    ? (log(scale) - log(last.scale)) / dt : 0
                let turn = key.rotation && last.rotation ? (angle - last.angle) / dt : 0
                pickerTwoFingerRates = (zoom, turn)
            }
            pickerTwoFingerSample = (now, scale, angle, key.pinch, key.rotation)
        }

        /// Both fingers of a pinch/rotation left: keep zooming and turning for up to 0.4 s, slowing to a stop,
        /// still about the pin. The finger was already still, so nothing happens.
        private func startGlide(on map: LayoutMap) {
            guard let rates = pickerTwoFingerRates, let sample = pickerTwoFingerSample,
                  CACurrentMediaTime() - sample.time <= 0.1,
                  let pin = pickerPin, let anchor = plannerViewport?.pickerAnchor,
                  let glide = PlannerMapCamera.glide(zoomRate: rates.zoom, rotationRate: rates.rotation) else { return }
            let baseDistance = map.camera.centerCoordinateDistance
            let baseHeading = map.camera.heading
            let start = CACurrentMediaTime()
            startPickerLink { [weak self, weak map] _ in
                guard let self, let map else { return false }
                let progress = (CACurrentMediaTime() - start) / PlannerMapCamera.glideDuration
                let zoomTravel = PlannerMapCamera.glideTravel(rate: glide.zoomRate, progress: progress)
                let rotationTravel = PlannerMapCamera.glideTravel(rate: glide.rotationRate, progress: progress)
                let distance = glide.zoomRate == 0 ? nil
                    : PlannerMapCamera.pinchDistance(base: baseDistance, scale: exp(zoomTravel))
                let heading = glide.rotationRate == 0 ? nil
                    : PlannerMapCamera.rotatedHeading(base: baseHeading, rotation: rotationTravel)
                self.applyPickerCamera(distance: distance, heading: heading, pinning: pin, at: anchor, on: map)
                return progress < 1
            }
        }

        /// Two fingers tapped: zoom out one doubling about the pin, 0.25 s ease-out.
        @objc private func pickerTwoFingerTapped(_ gesture: PickerTwoFingerTapRecognizer) {
            guard gesture.state == .ended, pickerGesturesEnabled, let map = installedMap,
                  let anchor = plannerViewport?.pickerAnchor else { return }
            cancelForUserGesture()
            guard recenterStage == .idle, let coordinate = validCoordinate(at: anchor, on: map) else { return }
            let base = map.camera.centerCoordinateDistance
            let target = PlannerMapCamera.pinchDistance(base: base, scale: 0.5)
            guard target != base else { return }
            startPickerZoom(pinning: coordinate, at: anchor, to: target, duration: 0.25, on: map)
        }

        /// VoiceOver adjust on the pin: one swipe zooms one doubling about the pin, like a two-finger tap.
        private func adjustPicker(zoomIn: Bool, pinning coordinate: CLLocationCoordinate2D,
                                  at anchor: CGPoint, on map: LayoutMap) {
            guard input?.showsCenterPin == true, pickerGesturesEnabled else { return }
            cancelForUserGesture()
            guard recenterStage == .idle else { return }
            let base = map.camera.centerCoordinateDistance
            let target = PlannerMapCamera.pinchDistance(base: base, scale: zoomIn ? 2 : 0.5)
            guard target != base else { return }
            startPickerZoom(pinning: coordinate, at: anchor, to: target, duration: 0.25, on: map)
        }

        /// A camera zoom from the current distance to `target`, holding `coordinate` under `anchor` every frame.
        private func startPickerZoom(pinning coordinate: CLLocationCoordinate2D, at anchor: CGPoint,
                                     to target: Double, duration: TimeInterval, on map: LayoutMap) {
            let base = map.camera.centerCoordinateDistance
            guard base.isFinite, base > 0, target.isFinite, target > 0 else { return }
            guard duration > 0, input?.reduceMotion != true else {
                applyPickerCamera(distance: target, heading: nil, pinning: coordinate, at: anchor, on: map)
                reportIdle(on: map)
                return
            }
            beginPickerSession(on: map)
            let start = CACurrentMediaTime()
            startPickerLink { [weak self, weak map] _ in
                guard let self, let map else { return false }
                let progress = (CACurrentMediaTime() - start) / duration
                let distance = base * pow(target / base, PlannerMapCamera.easeOut(progress))
                self.applyPickerCamera(distance: distance, heading: nil, pinning: coordinate, at: anchor, on: map)
                return progress < 1
            }
        }

        /// The compass tapped with the pin shown: turn the map north the short way about the pin, 0.3 s ease-in-out.
        private func startCompassTurn(pinning coordinate: CLLocationCoordinate2D, at anchor: CGPoint, on map: LayoutMap) {
            let base = map.camera.heading
            let delta = PlannerMapCamera.turnToNorth(from: base)
            guard abs(delta) > 0.01 else { return }
            guard input?.reduceMotion != true else {
                applyPickerCamera(distance: nil, heading: Self.normalizedHeading(base + delta),
                                  pinning: coordinate, at: anchor, on: map)
                reportIdle(on: map)
                return
            }
            let duration: TimeInterval = 0.3
            beginPickerSession(on: map)
            let start = CACurrentMediaTime()
            startPickerLink { [weak self, weak map] _ in
                guard let self, let map else { return false }
                let progress = (CACurrentMediaTime() - start) / duration
                let heading = Self.normalizedHeading(base + delta * PlannerMapCamera.easeInOut(progress))
                self.applyPickerCamera(distance: nil, heading: heading, pinning: coordinate, at: anchor, on: map)
                return progress < 1
            }
        }

        private static func normalizedHeading(_ degrees: Double) -> Double {
            let heading = degrees.truncatingRemainder(dividingBy: 360)
            return heading < 0 ? heading + 360 : heading
        }

        private func setMargins(_ margins: UIEdgeInsets, usingNativeSafeArea: Bool, on map: LayoutMap) {
            if map.insetsLayoutMarginsFromSafeArea != usingNativeSafeArea {
                map.insetsLayoutMarginsFromSafeArea = usingNativeSafeArea
            }
            if map.layoutMargins != margins { map.layoutMargins = margins }
        }

        private func updateNavigationInsets(_ input: RouteMapView, on map: LayoutMap) -> Bool {
            let safe = map.safeAreaInsets
            let insets = UIEdgeInsets(top: max(input.navigationObscuredTop, safe.top), left: 0,
                                     bottom: max(safe.bottom, min(input.navigationObscuredBottom, map.bounds.height * 0.6)), right: 0)
            let changed = navigationInsets != insets
            navigationInsets = insets
            setMargins(UIEdgeInsets(top: insets.top + 8, left: max(8, safe.left),
                                   bottom: insets.bottom + 8, right: max(8, safe.right)),
                       usingNativeSafeArea: true, on: map)
            return changed
        }

        private var navigationPadding: UIEdgeInsets {
            let insets = navigationInsets ?? .zero
            let padding = NavigationOverview.padding(obscuredTop: insets.top, obscuredBottom: insets.bottom)
            return UIEdgeInsets(top: padding.top, left: padding.leading, bottom: padding.bottom, right: padding.trailing)
        }

        /// 总览：剩余路线包围盒加内边距；没有剩余路线时退回整条路线与起终点。
        private func fitNavigationOverview(_ input: RouteMapView, on map: LayoutMap) {
            let points = input.navigationOverviewBox.map {
                [Coordinate(latitude: $0.minLatitude, longitude: $0.minLongitude),
                 Coordinate(latitude: $0.maxLatitude, longitude: $0.maxLongitude)]
            }
            fitCamera(padding: navigationPadding, points: points, on: map)
        }

        private func applyPickerCenter(_ target: Coordinate?, in viewport: PlannerMapViewport, on map: LayoutMap) {
            appliedCenter = target
            let initial = needsInitialCamera
            needsInitialCamera = false
            // Fixed default region when the system location is unavailable; not a guessed prior location.
            let fallback = Coordinate(latitude: 31.2304, longitude: 121.4737)
            if initial || target != nil {
                let point = MapKitCoordinates.toMap(target ?? fallback)
                let span = target == nil ? 6_000.0 : 1_000.0
                let safeHeight = map.bounds.height - viewport.safeArea.top - viewport.safeArea.bottom
                let width = span * max(1, map.bounds.width / max(1, safeHeight))
                let height = width * max(1, map.bounds.height) / max(1, map.bounds.width)
                map.setRegion(MKCoordinateRegion(center: point, latitudinalMeters: height, longitudinalMeters: width), animated: false)
                align(point, toPinOn: map, animated: false)
            }
            reportIdle(on: map)
        }

        /// A chosen search result: slide the map so it lands under the pin, keeping the zoom.
        /// It is the user's choice, so it wins over an earlier gesture and the launch center.
        private func focusPicker(on target: Coordinate, on map: LayoutMap) {
            appliedCenter = target
            needsInitialCamera = false
            stopRecenter(on: map)
            interruptPickerMotion(on: map)
            userClaimedPickerCamera = true
            let animated = input?.reduceMotion == false
            align(MapKitCoordinates.toMap(target), toPinOn: map, animated: animated)
            // An animated move reports idle from regionDidChange; a jump has to report it here.
            if !animated { reportIdle(on: map) }
        }

        /// MKMapView has no public screen-anchor setter. Translate its visible rect so the target
        /// sits under the fixed picker pin.
        private func align(_ coordinate: CLLocationCoordinate2D, toPinOn map: LayoutMap, animated: Bool) {
            guard let anchor = plannerViewport?.pickerAnchor, let current = validCoordinate(at: anchor, on: map) else { return }
            let target = MKMapPoint(coordinate)
            let shown = MKMapPoint(current)
            let rect = map.visibleMapRect
            guard !rect.isNull, !rect.isEmpty else { return }
            let world = MKMapRect.world.width
            var dx = target.x - shown.x
            if dx > world / 2 { dx -= world }
            if dx < -world / 2 { dx += world }
            let dy = target.y - shown.y
            guard dx != 0 || dy != 0 else { return }
            map.setVisibleMapRect(MKMapRect(x: rect.origin.x + dx, y: rect.origin.y + dy,
                                           width: rect.width, height: rect.height), animated: animated)
        }

        private func validCoordinate(at point: CGPoint, on map: LayoutMap) -> CLLocationCoordinate2D? {
            let coordinate = map.convert(point, toCoordinateFrom: map)
            return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
        }

        private func setPinLifted(_ value: Bool, animated: Bool) {
            guard value != pinLifted else { return }
            pinLifted = value
            let changes = { [self] in
                shadow.alpha = value ? 1 : 0.6
                pin.transform = value && input?.reduceMotion == false ? .init(translationX: 0, y: -8) : .identity
            }
            if animated && input?.reduceMotion == false {
                UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
            } else { changes() }
        }

        /// Reads the place under the pin once motion has settled: a short wait, then only if no newer gesture
        /// or camera change has superseded this request.
        private func reportIdle(on map: LayoutMap) {
            idleTask?.cancel()
            let token = cameraRevision
            idleTask = Task { @MainActor [weak self, weak map] in
                try? await Task.sleep(for: .seconds(PlannerMapCamera.pickerIdleDelay))
                guard !Task.isCancelled, let self, let map, self.cameraRevision == token,
                      self.input?.showsCenterPin == true,
                      let anchor = self.plannerViewport?.pickerAnchor,
                      let point = self.validCoordinate(at: anchor, on: map) else { return }
                self.pickerCoordinate = point
                self.input?.onCameraIdle(MapKitCoordinates.fromMap(point))
                self.reportRecenterNeed(on: map)
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard input?.showsCenterPin == true else { return }
            // A picker gesture writes the camera every frame: the session reports one move and one stop.
            guard !pickerSessionActive else { return }
            cameraRevision += 1
            idleTask?.cancel()
            moving = true
            if !gestureMove {
                gestureMove = hasActiveCameraGesture(in: mapView)
                if gestureMove { feedback.prepare() }
            }
            setPinLifted(true, animated: true)
            // UIKit can also call this synchronously while SwiftUI is updating the representable.
            let token = cameraRevision
            Task { @MainActor [weak self] in
                guard let self, self.cameraRevision == token, self.moving, self.input?.showsCenterPin == true else { return }
                self.input?.onCameraMove()
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            guard input?.showsCenterPin == true, let map = mapView as? LayoutMap else { return }
            guard !pickerSessionActive else { return }
            // Between the pan and the zoom the camera is not at rest: no address lookup, pin stays lifted.
            guard recenterStage == .idle else { if gestureMove { feedback.impactOccurred() }; gestureMove = false; return }
            if gestureMove { feedback.impactOccurred() }
            moving = false
            gestureMove = false
            setPinLifted(false, animated: true)
            reportIdle(on: map)
        }

        private func hasActiveCameraGesture(in view: UIView) -> Bool {
            (view.gestureRecognizers ?? []).contains { gesture in
                (gesture is UIPanGestureRecognizer || gesture is UIPinchGestureRecognizer || gesture is UIRotationGestureRecognizer)
                    && (gesture.state == .began || gesture.state == .changed)
            } || view.subviews.contains(where: hasActiveCameraGesture(in:))
        }

        private func setTracking(_ mode: MKUserTrackingMode, animated: Bool, on map: LayoutMap) {
            transitioningTrackingMode = true
            map.setUserTrackingMode(mode, animated: animated)
            transitioningTrackingMode = false
        }

        func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            guard !transitioningTrackingMode, following, mode == .none else { return }
            following = false
            Task { @MainActor [weak self] in
                guard let self, self.input?.followsUser == true, !self.following,
                      self.input?.navigationCamera == .following else { return }
                self.input?.onNavigationGesture(.trackingLost)
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard let map = mapView as? LayoutMap else { return }
            if following, map.userTrackingMode != .none {
                // 跟随中不写镜头，只保证区间还在：距离交给 MapKit 自己在区间里调整。
                // 以前这里每秒 setCamera 一次，会和跟随镜头自己的距离来回抢，人站着不动屏幕也一秒缩一下。
                applyFollowZoomRange(on: map)
            } else {
                schedulePlannerCommand(on: map)
                reportRecenterNeed(on: map)
            }
        }

        /// 跟随时的缩放区间交给 MapKit 自己夹紧：可见宽度约 285–475 米（相机距离 1200–2000 米），
        /// 中间那档就是原来想要的「眼前约 400 米」。只设一次，之后不再碰镜头。
        private func applyFollowZoomRange(on map: LayoutMap) {
            guard zoomRangeMap !== map else { return }
            map.cameraZoomRange = MKMapView.CameraZoomRange(
                minCenterCoordinateDistance: NavigationFollowZoom.minDistance,
                maxCenterCoordinateDistance: NavigationFollowZoom.maxDistance)
            zoomRangeMap = map
        }

        /// 离开跟随（总览、手动、结束导航）时放开区间，否则总览拉不远。
        private func clearFollowZoomRange(on map: LayoutMap) {
            guard zoomRangeMap === map else { zoomRangeMap = nil; return }
            map.cameraZoomRange = nil
            zoomRangeMap = nil
        }

        private func render(_ input: RouteMapView, on map: LayoutMap) -> Bool {
            let geometry = PlannerMapPreviewFitKey.Geometry(routes: input.routes.map(\.id), origin: input.origin, destination: input.destination)
            let changed = geometry != lastGeometry
            let followChanged = lastFollowsUser != input.followsUser
            guard changed || followChanged || lastSelection != input.selectedRouteID else { return false }
            lastGeometry = geometry
            lastSelection = input.selectedRouteID
            lastFollowsUser = input.followsUser
            map.removeOverlays(lines)
            lines = (input.routes.filter { $0.id != input.selectedRouteID } + input.routes.filter { $0.id == input.selectedRouteID }).compactMap { route in
                let points = route.coordinates.map(MapKitCoordinates.toMap)
                guard points.count >= 2 else { return nil }
                let line = RouteLine(coordinates: points, count: points.count)
                line.routeID = route.id
                line.highlighted = route.id == input.selectedRouteID || input.routes.count == 1
                return line
            }
            map.addOverlays(lines, level: .aboveRoads)
            if changed || followChanged {
                map.removeAnnotations(endpoints)
                endpoints = [(input.origin, true), (input.destination, false)].compactMap { coordinate, isOrigin in
                    guard let coordinate else { return nil }
                    if isOrigin, !RouteEndpointVisibility.showsOrigin(followsUser: input.followsUser) { return nil }
                    let annotation = Endpoint()
                    annotation.coordinate = MapKitCoordinates.toMap(coordinate)
                    annotation.title = isOrigin ? "起点" : "终点"
                    annotation.isOrigin = isOrigin
                    return annotation
                }
                map.addAnnotations(endpoints)
                fitPoints = input.routes.flatMap(\.coordinates) + [input.origin, input.destination].compactMap { $0 }
            }
            return changed
        }

        private func updateDestinationPin(_ coordinate: Coordinate?, on map: LayoutMap) {
            let point = coordinate.map(MapKitCoordinates.toMap)
            if let current = destinationPin {
                if let point, current.coordinate.latitude == point.latitude,
                   current.coordinate.longitude == point.longitude { return }
                map.removeAnnotation(current)
                destinationPin = nil
            }
            guard let point else { return }
            let annotation = DestinationPin()
            annotation.coordinate = point
            map.addAnnotation(annotation)
            destinationPin = annotation
        }

        private func fitCamera(padding: UIEdgeInsets, points: [Coordinate]? = nil, on map: LayoutMap) {
            let fitPoints = points ?? self.fitPoints
            guard !following, !map.bounds.isEmpty, !fitPoints.isEmpty else { return }
            let rect = fitPoints.map { MKMapPoint(MapKitCoordinates.toMap($0)) }.reduce(MKMapRect.null) { result, point in
                result.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            guard let center = fitPoints.first else { return }
            let metersPerPoint = MKMetersPerMapPointAtLatitude(center.latitude)
            let minimumSize = 500 / metersPerPoint
            let bounds = rect.insetBy(dx: min(0, (rect.width - minimumSize) / 2), dy: min(0, (rect.height - minimumSize) / 2))
            map.setVisibleMapRect(bounds, edgePadding: padding, animated: input?.reduceMotion == false)
        }

        @objc private func routeTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let map = gesture.view as? LayoutMap,
                  input?.showsCenterPin == false, input?.followsUser == false else { return }
            let tap = gesture.location(in: map)
            var best: (UUID, CGFloat)?
            for line in lines.reversed() {
                guard let id = line.routeID else { continue }
                let vertices = line.points()
                let points = (0..<line.pointCount).map { map.convert(vertices[$0].coordinate, toPointTo: map) }
                for (a, b) in zip(points, points.dropFirst()) {
                    let dx = b.x - a.x, dy = b.y - a.y
                    let length = dx * dx + dy * dy
                    let t = length > 0 ? min(1, max(0, ((tap.x - a.x) * dx + (tap.y - a.y) * dy) / length)) : 0
                    let distance = hypot(tap.x - a.x - t * dx, tap.y - a.y - t * dy)
                    if distance <= 22, distance < (best?.1 ?? .infinity) { best = (id, distance) }
                }
            }
            if let id = best?.0 { input?.onSelectRoute(id) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // The map's route tap recognizer must not also select a route behind the compass.
            if let compass = plannerCompass, gestureRecognizer.view !== compass,
               let hit = touch.view, hit === compass || hit.isDescendant(of: compass) { return false }
            // A new touch stops a running zoom animation or pan inertia where the camera is.
            if isPickerRecognizer(gestureRecognizer), let map = installedMap {
                stopRecenter(on: map)
                interruptPickerMotion(on: map)
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if annotation is DestinationPin {
                let identifier = "destination-pin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                view.annotation = annotation
                view.image = Theme.centerPinImage
                // The stem's foot sits on the destination, above the 18pt destination dot.
                view.centerOffset = CGPoint(x: 0, y: -Theme.centerPinImage.size.height / 2)
                view.zPriority = .max
                view.displayPriority = .required
                // The destination dot already reads 「终点」 to VoiceOver.
                view.isAccessibilityElement = false
                return view
            }
            guard let endpoint = annotation as? Endpoint else { return nil }
            let identifier = endpoint.isOrigin ? "origin" : "destination"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: endpoint, reuseIdentifier: identifier)
            view.annotation = endpoint
            let dot = EndpointDotStyle.self
            view.frame.size = CGSize(width: dot.diameter, height: dot.diameter)
            view.layer.cornerRadius = dot.cornerRadius(for: dot.diameter)
            view.layer.borderWidth = endpoint.isOrigin ? dot.originBorder : dot.destinationBorder
            view.layer.borderColor = UIColor.white.cgColor
            view.backgroundColor = endpoint.isOrigin ? Theme.origin : Theme.accent
            let hasShadow = endpoint.isOrigin ? dot.originHasShadow : dot.destinationHasShadow
            view.layer.shadowColor = hasShadow ? UIColor.black.cgColor : nil
            view.layer.shadowOpacity = hasShadow ? Float(dot.shadowOpacity) : 0
            view.layer.shadowRadius = dot.shadowRadius
            view.layer.shadowOffset = CGSize(width: 0, height: dot.shadowOffsetY)
            view.isAccessibilityElement = true
            view.accessibilityLabel = endpoint.title
            return view
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = line.highlighted ? Theme.accent : Theme.alternateRoute.withAlphaComponent(0.85)
            renderer.lineWidth = line.highlighted ? 7 : 5
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
    }
}

// MARK: - Picker gesture recognizers

/// One-finger pan that starts after 3 pt of travel (UIKit's own pan waits about 10 pt). The map does not move
/// for those first 3 pt; the caller grabs the coordinate under the finger where the pan begins.
final class PickerPanRecognizer: UIPanGestureRecognizer {
    static let startDistance: CGFloat = 3
    private var origin = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if numberOfTouches == 1 { origin = location(in: view) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard state == .possible, numberOfTouches == 1 else { return }
        let point = location(in: view)
        if hypot(point.x - origin.x, point.y - origin.y) > Self.startDistance { state = .began }
    }
}

/// Tap, then press and drag vertically. First tap: up within 0.25 s and moved at most 10 pt. Second touch: down
/// within 0.3 s and 30 pt of the first. The zoom starts once the second finger has moved more than 3 pt
/// vertically; lifting without moving does nothing. A touch that stopped a moving map never counts as the
/// first tap.
final class PickerDoubleTapDragRecognizer: UIGestureRecognizer {
    static let maxFirstTapDuration: TimeInterval = 0.25
    static let maxFirstTapMovement: CGFloat = 10
    static let maxGap: TimeInterval = 0.3
    static let maxDistance: CGFloat = 30
    static let startDistance: CGFloat = 3

    /// Answers whether this touch is the one that just stopped inertia or an animation.
    var touchStoppedMotion: ((UITouch) -> Bool)?

    private enum Phase { case idle, firstDown, firstDone, secondDown, dragging }
    private var phase = Phase.idle
    private var firstDownTime: TimeInterval = 0
    private var firstDownLocation = CGPoint.zero
    private var firstUpTime: TimeInterval = 0
    private var secondDownLocation = CGPoint.zero
    private weak var tracked: UITouch?

    private func fail() {
        let wasDragging = phase == .dragging
        phase = .idle
        if wasDragging || state == .began || state == .changed {
            state = .cancelled
        } else if state == .possible {
            state = .failed
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard numberOfTouches == 1, let touch = touches.first else { fail(); return }
        tracked = touch
        let location = touch.location(in: view)
        if touchStoppedMotion?(touch) == true {
            phase = .idle
            return
        }
        if phase == .firstDone,
           touch.timestamp - firstUpTime <= Self.maxGap,
           hypot(location.x - firstDownLocation.x, location.y - firstDownLocation.y) <= Self.maxDistance {
            phase = .secondDown
            secondDownLocation = location
        } else {
            phase = .firstDown
            firstDownTime = touch.timestamp
            firstDownLocation = location
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first(where: { $0 === tracked }) else { return }
        let location = touch.location(in: view)
        switch phase {
        case .firstDown:
            if hypot(location.x - firstDownLocation.x, location.y - firstDownLocation.y) > Self.maxFirstTapMovement {
                phase = .idle
            }
        case .secondDown:
            if abs(location.y - secondDownLocation.y) > Self.startDistance {
                phase = .dragging
                state = .began
            }
        case .dragging:
            state = .changed
        case .idle, .firstDone:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first(where: { $0 === tracked }) else { return }
        switch phase {
        case .firstDown:
            firstUpTime = touch.timestamp
            phase = touch.timestamp - firstDownTime <= Self.maxFirstTapDuration ? .firstDone : .idle
        case .secondDown:
            phase = .idle
            state = .failed
        case .dragging:
            phase = .idle
            state = .ended
        case .idle, .firstDone:
            break
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        fail()
    }

    override func reset() {
        // `firstDone` must survive: the second touch of a double tap arrives after this reset.
        if phase != .firstDone { phase = .idle }
        tracked = nil
    }
}

/// Two fingers land together, lift together, each moving at most 10 pt, all within 0.25 s. A third finger
/// makes it fail.
final class PickerTwoFingerTapRecognizer: UIGestureRecognizer {
    static let maxDuration: TimeInterval = 0.25
    static let maxMovement: CGFloat = 10
    static let maxLandingGap: TimeInterval = 0.15

    private var starts: [ObjectIdentifier: CGPoint] = [:]
    private var ended = Set<ObjectIdentifier>()
    private var firstDown: TimeInterval = 0
    private var failedSequence = false

    private func fail() {
        failedSequence = true
        if state == .possible { state = .failed }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if starts.isEmpty, let first = touches.map(\.timestamp).min() { firstDown = first }
        for touch in touches { starts[ObjectIdentifier(touch)] = touch.location(in: view) }
        if starts.count > 2 { fail(); return }
        if starts.count == 2, let last = touches.map(\.timestamp).max(), last - firstDown > Self.maxLandingGap { fail() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !failedSequence else { return }
        for touch in touches {
            guard let start = starts[ObjectIdentifier(touch)] else { continue }
            let point = touch.location(in: view)
            if hypot(point.x - start.x, point.y - start.y) > Self.maxMovement { fail(); return }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !failedSequence else { return }
        for touch in touches { ended.insert(ObjectIdentifier(touch)) }
        if let last = touches.map(\.timestamp).max(), last - firstDown > Self.maxDuration { fail(); return }
        if starts.count < 2 { fail(); return }
        if ended.count == 2 { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        fail()
    }

    override func reset() {
        starts.removeAll()
        ended.removeAll()
        failedSequence = false
    }
}

/// The center pin as one VoiceOver element: adjustable, so swiping up or down zooms about the pin.
final class PickerPinView: UIImageView {
    var onAdjust: ((_ zoomIn: Bool) -> Void)?
    override func accessibilityIncrement() { onAdjust?(true) }
    override func accessibilityDecrement() { onAdjust?(false) }
}
