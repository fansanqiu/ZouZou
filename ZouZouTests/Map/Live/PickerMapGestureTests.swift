import CoreGraphics
import CoreLocation
import MapKit
import Testing
@testable import ZouZou

struct PickerMapGestureTests {
    // MARK: Pinch scale and clamp

    @Test func pinchScaleDividesCameraDistance() {
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: 2) == 500)
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: 0.5) == 2_000)
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: 1) == 1_000)
    }

    @Test func pinchDistanceIsClamped() {
        let range = PlannerMapCamera.pickerDistanceRange
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: 1_000) == range.lowerBound)
        #expect(PlannerMapCamera.pinchDistance(base: 1_000_000, scale: 0.0001) == range.upperBound)
    }

    @Test func unusableScaleKeepsDistance() {
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: 0) == 1_000)
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: .nan) == 1_000)
        #expect(PlannerMapCamera.pinchDistance(base: 1_000, scale: -1) == 1_000)
    }

    // MARK: One-finger zoom

    @Test func dragDoublesAndHalvesPer120Points() {
        #expect(PlannerMapCamera.zoomDragPointsPerDoubling == 120)
        #expect(abs(PlannerMapCamera.dragDistance(base: 1_000, dragUp: 120) - 500) < 1e-9)
        #expect(abs(PlannerMapCamera.dragDistance(base: 1_000, dragUp: 240) - 250) < 1e-9)
        #expect(abs(PlannerMapCamera.dragDistance(base: 1_000, dragUp: -120) - 2_000) < 1e-9)
        #expect(abs(PlannerMapCamera.dragDistance(base: 1_000, dragUp: 60) - 1_000 / 2.0.squareRoot()) < 1e-9)
        #expect(PlannerMapCamera.dragDistance(base: 1_000, dragUp: 0) == 1_000)
    }

    @Test func dragDistanceIsClamped() {
        let range = PlannerMapCamera.pickerDistanceRange
        #expect(PlannerMapCamera.dragDistance(base: 1_000, dragUp: 10_000) == range.lowerBound)
        #expect(PlannerMapCamera.dragDistance(base: 1_000, dragUp: -10_000) == range.upperBound)
        #expect(PlannerMapCamera.dragDistance(base: 1_000, dragUp: .infinity) == 1_000)
    }

    // MARK: Rotation

    @Test func rotationTurnsHeadingTheOtherWayAndWraps() {
        #expect(abs(PlannerMapCamera.rotatedHeading(base: 90, rotation: .pi / 2)) < 1e-9)
        #expect(abs(PlannerMapCamera.rotatedHeading(base: 10, rotation: .pi / 2) - 280) < 1e-9)
        #expect(abs(PlannerMapCamera.rotatedHeading(base: 350, rotation: -.pi / 2) - 80) < 1e-9)
        #expect(PlannerMapCamera.rotatedHeading(base: 42, rotation: .nan) == 42)
    }

    // MARK: Rotation dead zone

    private func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }

    @Test func rotationInsideTheDeadZoneTurnsNothing() {
        #expect(PlannerMapCamera.rotationBeyondDeadZone(rad(7.9)) == 0)
        #expect(PlannerMapCamera.rotationBeyondDeadZone(rad(-7.9)) == 0)
        #expect(PlannerMapCamera.rotationBeyondDeadZone(rad(8)) == 0)
        #expect(PlannerMapCamera.pickerHeading(base: 100, rotation: rad(7.9)) == 100)
        #expect(PlannerMapCamera.rotationBeyondDeadZone(.nan) == 0)
    }

    @Test func rotationPastTheDeadZoneStartsFromItsEdge() {
        #expect(abs(PlannerMapCamera.rotationBeyondDeadZone(rad(9)) - rad(1)) < 1e-12)
        #expect(abs(PlannerMapCamera.rotationBeyondDeadZone(rad(-9)) + rad(1)) < 1e-12)
        #expect(abs(PlannerMapCamera.rotationBeyondDeadZone(rad(8.0001)) - rad(0.0001)) < 1e-12)
        // 9 degrees clockwise turns the camera heading back 1 degree; no jump of 9 or 8 degrees.
        #expect(abs(PlannerMapCamera.pickerHeading(base: 100, rotation: rad(9)) - 99) < 1e-9)
        #expect(abs(PlannerMapCamera.pickerHeading(base: 100, rotation: rad(-9)) - 101) < 1e-9)
        #expect(abs(PlannerMapCamera.pickerHeading(base: 100, rotation: rad(48)) - 60) < 1e-9)
    }

    @Test func rebasedRotationKeepsWhatWasAlreadyTurned() {
        let applied = PlannerMapCamera.rotationBeyondDeadZone(rad(20))
        let heading = PlannerMapCamera.pickerHeading(base: 100, rotation: rad(20))
        #expect(abs(heading - 88) < 1e-9)
        // New baseline at 88 with the 12 degrees marked applied: same heading, then 5 more degrees turn on.
        #expect(abs(PlannerMapCamera.pickerHeading(base: heading, rotation: rad(20), applied: applied) - 88) < 1e-9)
        #expect(abs(PlannerMapCamera.pickerHeading(base: heading, rotation: rad(25), applied: applied) - 83) < 1e-9)
    }

    // MARK: Pinning the coordinate

    /// The map point under a screen offset from the camera center, for a flat camera with the given heading.
    private func mapPoint(at center: MKMapPoint, offset: CGPoint, heading: Double, scale: Double) -> MKMapPoint {
        let h = heading * .pi / 180
        return MKMapPoint(x: center.x + (Double(offset.x) * cos(h) - Double(offset.y) * sin(h)) * scale,
                          y: center.y + (Double(offset.x) * sin(h) + Double(offset.y) * cos(h)) * scale)
    }

    @Test func pinnedCenterPutsThePinUnderThePoint() {
        let pin = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        let offset = CGPoint(x: 0, y: -160)
        for heading in [0.0, 37, 90, 200, 359] {
            let center = PlannerMapCamera.pinnedCenter(pin: pin, offset: offset, heading: heading,
                                                       mapPointsPerPoint: 5, referenceLatitude: 31.23, distanceRatio: 0.5)!
            let scale = 5 * 0.5 * MKMapPointsPerMeterAtLatitude(center.latitude) / MKMapPointsPerMeterAtLatitude(31.23)
            let under = mapPoint(at: MKMapPoint(center), offset: offset, heading: heading, scale: scale)
            #expect(hypot(under.x - MKMapPoint(pin).x, under.y - MKMapPoint(pin).y) < 1e-3)
        }
    }

    @Test func pinnedCenterIsTheSimilarityWhenTheScaleDoesNotChange() {
        // Same latitude, no zoom, heading 0: the center is the pin moved by the opposite of the offset.
        let pin = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let center = PlannerMapCamera.pinnedCenter(pin: pin, offset: CGPoint(x: 10, y: -20), heading: 0,
                                                   mapPointsPerPoint: 100, referenceLatitude: 0, distanceRatio: 1)!
        let c = MKMapPoint(center), p = MKMapPoint(pin)
        #expect(abs(c.x - (p.x - 1_000)) < 1)
        #expect(abs(c.y - (p.y + 2_000)) < 1)
    }

    @Test func pinnedCenterTakesTheShortWayAcrossTheDateLine() {
        let pin = CLLocationCoordinate2D(latitude: 0, longitude: 179.99)
        let center = PlannerMapCamera.pinnedCenter(pin: pin, offset: CGPoint(x: -200, y: 0), heading: 0,
                                                   mapPointsPerPoint: 500, referenceLatitude: 0, distanceRatio: 1)!
        #expect(center.longitude > 179.9 || center.longitude < -179)
        #expect(abs(MKMapPoint(center).x - MKMapPoint(pin).x - 100_000) < 1
                || abs(MKMapPoint(center).x - MKMapPoint(pin).x + MKMapRect.world.width - 100_000) < 1)
    }

    @Test func pinnedCenterRejectsOffWorldResultAndBadInput() {
        let pin = CLLocationCoordinate2D(latitude: 84, longitude: 0)
        #expect(PlannerMapCamera.pinnedCenter(pin: pin, offset: CGPoint(x: 0, y: 1_000_000), heading: 0,
                                              mapPointsPerPoint: 1_000_000, referenceLatitude: 84, distanceRatio: 1) == nil)
        #expect(PlannerMapCamera.pinnedCenter(pin: pin, offset: .zero, heading: .nan,
                                              mapPointsPerPoint: 1, referenceLatitude: 84, distanceRatio: 1) == nil)
        #expect(PlannerMapCamera.pinnedCenter(pin: pin, offset: .zero, heading: 0,
                                              mapPointsPerPoint: 1, referenceLatitude: 84, distanceRatio: 0) == nil)
    }

    /// The pan deceleration runs through the same single write as a live pan, holding the grabbed coordinate
    /// under the sliding point every step, so the map ends with no residual offset and nothing to re-solve.
    @Test @MainActor func inertiaStepsKeepTheGrabbedCoordinateUnderTheFingerPoint() throws {
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        map.layoutIfNeeded()
        let camera = map.camera.copy() as! MKMapCamera
        camera.centerCoordinate = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        camera.centerCoordinateDistance = 4_000
        camera.heading = 25
        camera.pitch = 0
        map.setCamera(camera, animated: false)
        map.layoutIfNeeded()
        let anchor = CGPoint(x: 195, y: 240)
        let grab = map.convert(anchor, toCoordinateFrom: map)
        var speed = CGPoint(x: 1_200, y: -900)
        var point = anchor
        for _ in 0..<600 {
            guard let step = PlannerMapCamera.inertia(velocity: speed, dt: 1.0 / 60) else { break }
            speed = step.velocity
            point = CGPoint(x: point.x + step.offset.x, y: point.y + step.offset.y)
            let next = try #require(PlannerMapCamera.pinnedCamera(on: map, pin: grab, at: point,
                                                                  distance: nil, heading: nil))
            map.setCamera(next, animated: false)
            let landed = map.convert(grab, toPointTo: map)
            #expect(hypot(landed.x - point.x, landed.y - point.y) < 0.5)
        }
        // The last write is all there is: the coordinate under the pin is the one the final camera shows.
        let under = map.convert(CLLocationCoordinate2D(latitude: 0, longitude: 0), toPointTo: map)
        #expect(under.x.isFinite)
        let landed = map.convert(grab, toPointTo: map)
        #expect(hypot(landed.x - point.x, landed.y - point.y) < 0.5)
    }

    // MARK: The solve on a real map view

    @Test @MainActor func focusingSearchResultFromDefaultViewportShowsItUnderThePin() {
        let map = RouteMapView.LayoutMap(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = RouteMapView.Coordinator()
        coordinator.install(on: map)
        map.delegate = coordinator
        defer { RouteMapView.dismantleUIView(map, coordinator: coordinator) }

        func update(target: PickerCameraTarget?, focusRequest: Int) {
            coordinator.update(RouteMapView(
                routes: [], selectedRouteID: nil, origin: nil, destination: nil, destinationPin: nil,
                showsUserLocation: false, showsCenterPin: true, centerPinAccessibilityName: nil,
                centerTarget: target, pickerFocusRequest: focusRequest, followsUser: false,
                navigationCamera: .overview, navigationOverviewBox: nil, plannerPage: .home,
                isWideLayout: false, plannerSheetHeight: 200, plannerMapInteractive: true,
                navigationObscuredTop: 0, navigationObscuredBottom: 0, reduceMotion: true,
                onUserCameraGesture: {}, onCameraMove: {}, onCameraIdle: { _ in },
                onSelectRoute: { _ in }, onNavigationGesture: { _ in }
            ), on: map)
            map.layoutIfNeeded()
        }

        update(target: nil, focusRequest: 0)
        #expect(map.region.span.longitudeDelta > 10)

        let station = Coordinate(latitude: 35.6812, longitude: 139.7671)
        update(target: PickerCameraTarget(coordinate: station), focusRequest: 1)

        #expect(map.region.span.longitudeDelta < 1)
        let anchor = PlannerMapViewport(bounds: map.bounds, safeArea: .zero, isWideLayout: false).pickerAnchor
        let landed = map.convert(MapKitCoordinates.toMap(station), toPointTo: map)
        #expect(hypot(landed.x - anchor.x, landed.y - anchor.y) < 2)
    }

    private final class SafeAreaWindow: UIWindow {
        var stubSafeAreaInsets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        override var safeAreaInsets: UIEdgeInsets { stubSafeAreaInsets }
    }

    @Test @MainActor func returningFromNavigationToHomeSnapsPinToCurrentLocationNorthUp() {
        let window = SafeAreaWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let vc = UIViewController()
        window.rootViewController = vc
        window.makeKeyAndVisible()

        let map = RouteMapView.LayoutMap(frame: window.bounds)
        vc.view.addSubview(map)
        let coordinator = RouteMapView.Coordinator()
        coordinator.install(on: map)
        map.delegate = coordinator
        defer {
            RouteMapView.dismantleUIView(map, coordinator: coordinator)
            map.removeFromSuperview()
            window.isHidden = true
        }

        let start = Coordinate(latitude: 31.2304, longitude: 121.4737)
        let arrival = Coordinate(latitude: 31.2404, longitude: 121.4837)
        let route = RouteCandidate(distanceMeters: 1_500, durationSeconds: 900, coordinates: [start, arrival])

        func makeView(
            routes: [RouteCandidate] = [],
            origin: Coordinate? = nil,
            destination: Coordinate? = nil,
            showsCenterPin: Bool,
            centerTarget: PickerCameraTarget?,
            followsUser: Bool
        ) -> RouteMapView {
            RouteMapView(
                routes: routes, selectedRouteID: routes.first?.id, origin: origin, destination: destination,
                destinationPin: nil, showsUserLocation: false, showsCenterPin: showsCenterPin,
                centerPinAccessibilityName: nil, centerTarget: centerTarget, pickerFocusRequest: 0,
                followsUser: followsUser, navigationCamera: .following, navigationOverviewBox: nil,
                plannerPage: .home, isWideLayout: false, plannerSheetHeight: showsCenterPin ? 200 : 0,
                plannerMapInteractive: showsCenterPin, navigationObscuredTop: followsUser ? 120 : 0,
                navigationObscuredBottom: followsUser ? 260 : 0, reduceMotion: false,
                onUserCameraGesture: {}, onCameraMove: {}, onCameraIdle: { _ in },
                onSelectRoute: { _ in }, onNavigationGesture: { _ in }
            )
        }

        // 1. Home initial viewport
        coordinator.update(makeView(showsCenterPin: true, centerTarget: PickerCameraTarget(coordinate: start), followsUser: false), on: map)
        map.layoutIfNeeded()

        // 2. Active navigation with a rotated camera
        coordinator.update(makeView(routes: [route], origin: start, destination: arrival, showsCenterPin: false, centerTarget: PickerCameraTarget(coordinate: start), followsUser: true), on: map)
        map.layoutIfNeeded()
        let rotated = map.camera.copy() as! MKMapCamera
        rotated.heading = 75
        map.setCamera(rotated, animated: false)

        // 3. End navigation directly back to picker at the latest arrival location (under full-screen end card)
        coordinator.update(makeView(showsCenterPin: true, centerTarget: PickerCameraTarget(coordinate: arrival), followsUser: false), on: map)
        map.layoutIfNeeded()

        let anchor = PlannerMapViewport(bounds: map.bounds, safeArea: window.safeAreaInsets, isWideLayout: false).pickerAnchor
        let landed = map.convert(MapKitCoordinates.toMap(arrival), toPointTo: map)
        #expect(hypot(landed.x - anchor.x, landed.y - anchor.y) < 1)
        #expect(abs(map.camera.heading) < 0.5)
    }

    /// Writes the solved camera once and measures where the pin actually lands.
    @Test @MainActor func pinnedCameraPutsThePinOnTheAnchorOnAMapView() throws {
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        map.layoutIfNeeded()
        let anchor = CGPoint(x: 195, y: 240)
        let pin = CLLocationCoordinate2D(latitude: 31.2304 + 0.004, longitude: 121.4737 + 0.003)
        let moves: [(distance: Double?, heading: Double?)] = [(3_000, 0), (3_000, 60), (120_000, 215), (nil, nil)]
        for (distance, heading) in moves {
            let camera = map.camera.copy() as! MKMapCamera
            camera.centerCoordinate = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
            camera.centerCoordinateDistance = 4_000
            camera.heading = 20
            camera.pitch = 0
            map.setCamera(camera, animated: false)
            map.layoutIfNeeded()
            let solved = try #require(PlannerMapCamera.pinnedCamera(on: map, pin: pin, at: anchor,
                                                                    distance: distance, heading: heading))
            map.setCamera(solved, animated: false)
            map.layoutIfNeeded()
            let landed = map.convert(pin, toPointTo: map)
            #expect(hypot(landed.x - anchor.x, landed.y - anchor.y) < 0.5)
            #expect(abs(map.camera.centerCoordinateDistance - (distance ?? 4_000)) < 1)
            #expect(abs(map.camera.heading - (heading ?? 20)) < 0.01)
        }
    }

    // MARK: Inertia

    @Test func inertiaDecaysAndStopsWhenSlow() {
        let step = PlannerMapCamera.inertia(velocity: CGPoint(x: 1_000, y: 0), dt: 1.0 / 60)
        #expect(step != nil)
        #expect(step!.velocity.x < 1_000 && step!.velocity.x > 0)
        #expect(step!.offset.x > 0 && step!.offset.x < 1_000.0 / 60)
        #expect(PlannerMapCamera.inertia(velocity: CGPoint(x: 10, y: 0), dt: 1.0 / 60) == nil)
        #expect(PlannerMapCamera.inertia(velocity: CGPoint(x: 1_000, y: 0), dt: 0) == nil)
    }

    // MARK: Address lookup timing

    @Test func idleLookupWaitsForTheGlideToSettle() {
        #expect(PlannerMapCamera.pickerIdleDelay == 0.3)
    }

    // MARK: Gesture mode handoff

    @Test func twoFingerPinchMovesNothingUntilPinchOrRotationBegins() {
        #expect(PickerGestureMode.resolve(zoomDragActive: false, pinchOrRotationActive: false, panActive: true, panTouches: 2) == .idle)
        #expect(PickerGestureMode.resolve(zoomDragActive: false, pinchOrRotationActive: false, panActive: true, panTouches: 1) == .pan)
        #expect(PickerGestureMode.resolve(zoomDragActive: false, pinchOrRotationActive: true, panActive: true, panTouches: 2) == .twoFinger)
        #expect(PickerGestureMode.resolve(zoomDragActive: true, pinchOrRotationActive: false, panActive: false, panTouches: 1) == .zoomDrag)
    }

    @Test func liftingOneFingerMidZoomHandsOverToPanThatRegrabs() {
        let zooming = PickerGestureMode.resolve(zoomDragActive: false, pinchOrRotationActive: true, panActive: true, panTouches: 2)
        // The pinch ends the moment a finger lifts; the pan now has one touch.
        let afterLift = PickerGestureMode.resolve(zoomDragActive: false, pinchOrRotationActive: false, panActive: true, panTouches: 1)
        #expect(zooming == .twoFinger)
        #expect(afterLift == .pan)
        #expect(PickerGestureMode.regrabsPan(from: zooming, to: afterLift))
    }

    @Test func continuingPanDoesNotRegrab() {
        #expect(!PickerGestureMode.regrabsPan(from: .pan, to: .pan))
        #expect(PickerGestureMode.regrabsPan(from: .idle, to: .pan))
        #expect(PickerGestureMode.regrabsPan(from: .zoomDrag, to: .pan))
        #expect(!PickerGestureMode.regrabsPan(from: .pan, to: .twoFinger))
    }

    // MARK: Release glide

    @Test func glideIgnoresSlowReleasesAndClampsFastOnes() {
        #expect(PlannerMapCamera.glide(zoomRate: 0.1, rotationRate: 0.1) == nil)
        #expect(PlannerMapCamera.glide(zoomRate: .nan, rotationRate: .nan) == nil)
        let fast = PlannerMapCamera.glide(zoomRate: 10, rotationRate: -10)!
        #expect(fast.zoomRate == PlannerMapCamera.glideMaxZoomRate)
        #expect(fast.rotationRate == -PlannerMapCamera.glideMaxRotationRate)
        let zoomOnly = PlannerMapCamera.glide(zoomRate: 1, rotationRate: 0)!
        #expect(zoomOnly.rotationRate == 0)
        let rotationOnly = PlannerMapCamera.glide(zoomRate: 0, rotationRate: 1)!
        #expect(rotationOnly.zoomRate == 0)
    }

    @Test func glideTravelStopsAtTheEndAndSlowsDown() {
        #expect(PlannerMapCamera.glideDuration <= 0.4)
        #expect(PlannerMapCamera.glideTravel(rate: 2, progress: 0) == 0)
        #expect(abs(PlannerMapCamera.glideTravel(rate: 2, progress: 1) - 0.4) < 1e-12)
        // Halfway through the travel time the map has covered 3/4 of the distance: it decelerates.
        #expect(abs(PlannerMapCamera.glideTravel(rate: 2, progress: 0.5) - 0.3) < 1e-12)
        #expect(PlannerMapCamera.glideTravel(rate: 2, progress: 1.5)
                == PlannerMapCamera.glideTravel(rate: 2, progress: 1))
        #expect(PlannerMapCamera.glideTravel(rate: 2, progress: -1) == 0)
    }

    // MARK: Animation curves

    @Test func easeOutStartsFastAndSettles() {
        #expect(PlannerMapCamera.easeOut(0) == 0)
        #expect(PlannerMapCamera.easeOut(1) == 1)
        #expect(abs(PlannerMapCamera.easeOut(0.5) - 0.875) < 1e-12)
        #expect(PlannerMapCamera.easeOut(-1) == 0)
        #expect(PlannerMapCamera.easeOut(2) == 1)
    }

    @Test func easeInOutIsSymmetric() {
        #expect(PlannerMapCamera.easeInOut(0) == 0)
        #expect(PlannerMapCamera.easeInOut(1) == 1)
        #expect(abs(PlannerMapCamera.easeInOut(0.25) - 0.125) < 1e-12)
        #expect(abs(PlannerMapCamera.easeInOut(0.5) - 0.5) < 1e-12)
        #expect(abs(PlannerMapCamera.easeInOut(0.75) - 0.875) < 1e-12)
    }

    // MARK: Compass turn

    @Test func turnToNorthTakesTheShortWay() {
        #expect(PlannerMapCamera.turnToNorth(from: 0) == 0)
        #expect(PlannerMapCamera.turnToNorth(from: 30) == -30)
        #expect(PlannerMapCamera.turnToNorth(from: 330) == 30)
        #expect(PlannerMapCamera.turnToNorth(from: 90) == -90)
        #expect(abs(PlannerMapCamera.turnToNorth(from: 270) - 90) < 1e-12)
        #expect(abs(PlannerMapCamera.turnToNorth(from: -30) - 30) < 1e-12)
        #expect(abs(PlannerMapCamera.turnToNorth(from: 730) + 10) < 1e-12)
        #expect(PlannerMapCamera.turnToNorth(from: .nan) == 0)
    }
}
