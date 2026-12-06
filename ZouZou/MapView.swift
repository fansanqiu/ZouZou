import MapKit
import SwiftUI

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

enum PlannerMapCamera {
    /// Visible map width, in meters, that the recenter zooms in to (about a 200 m scale bar).
    static let recenterWidthMeters: Double = 1_000

    /// Camera-distance factor for a recenter: zoom in to `recenterWidthMeters`, never out.
    static func recenterDistanceScale(visibleWidthMeters: Double) -> Double {
        guard visibleWidthMeters.isFinite, visibleWidthMeters > recenterWidthMeters else { return 1 }
        return recenterWidthMeters / visibleWidthMeters
    }

    /// Beyond this distance the recenter lands directly: no long glide across the map.
    static let recenterFarMeters: Double = 20_000

    /// Length of the pan segment; nil when the distance is too far to animate.
    static func recenterPanDuration(distanceMeters: Double) -> TimeInterval? {
        guard distanceMeters.isFinite, distanceMeters >= 0 else { return nil }
        switch distanceMeters {
        case ...300: return 0.25
        case ...3_000: return 0.40
        case ...recenterFarMeters: return 0.60
        default: return nil
        }
    }

    /// Length of the zoom segment for a camera-distance factor below 1 (zooming in); 0 when not zooming.
    static func recenterZoomDuration(distanceScale: Double) -> TimeInterval {
        guard distanceScale.isFinite, distanceScale > 0, distanceScale < 1 else { return 0 }
        return min(1.2, max(0.4, 0.4 + 0.15 * log2(1 / distanceScale)))
    }

    /// What a recenter does: nothing, land directly, or pan and then zoom as two separate camera moves.
    struct RecenterPlan {
        enum Mode { case none, jump, animated }
        let mode: Mode
        /// Same distance as now, centered so the blue dot sits at the anchor. nil: no pan segment.
        let panCenter: CLLocationCoordinate2D?
        let panDuration: TimeInterval
        /// Final center, with the blue dot at the anchor at the final distance.
        let finalCenter: CLLocationCoordinate2D
        let zoomScale: Double
        let zoomDuration: TimeInterval
    }

    /// `shown` is the coordinate under the anchor now. `metersPerPoint` sets what counts as already there (1 pt).
    static func recenterPlan(center: CLLocationCoordinate2D, shown: CLLocationCoordinate2D, target: CLLocationCoordinate2D,
                             visibleWidthMeters: Double, metersPerPoint: Double) -> RecenterPlan? {
        let zoom = recenterDistanceScale(visibleWidthMeters: visibleWidthMeters)
        guard let final = translatedCenter(from: center, showing: shown, to: target, distanceScale: zoom) else { return nil }
        let distance = CLLocation(latitude: shown.latitude, longitude: shown.longitude)
            .distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude))
        guard distance.isFinite else { return nil }
        let epsilon = max(0.5, metersPerPoint.isFinite ? metersPerPoint : 0.5)
        let needsPan = distance >= epsilon
        if !needsPan && zoom == 1 {
            return RecenterPlan(mode: .none, panCenter: nil, panDuration: 0, finalCenter: final, zoomScale: 1, zoomDuration: 0)
        }
        guard let panDuration = needsPan ? recenterPanDuration(distanceMeters: distance) : 0 else {
            return RecenterPlan(mode: .jump, panCenter: nil, panDuration: 0, finalCenter: final, zoomScale: zoom, zoomDuration: 0)
        }
        var pan: CLLocationCoordinate2D?
        if needsPan {
            guard let c = translatedCenter(from: center, showing: shown, to: target) else {
                return RecenterPlan(mode: .jump, panCenter: nil, panDuration: 0, finalCenter: final, zoomScale: zoom, zoomDuration: 0)
            }
            pan = c
        }
        return RecenterPlan(mode: .animated, panCenter: pan, panDuration: panDuration, finalCenter: final,
                            zoomScale: zoom, zoomDuration: recenterZoomDuration(distanceScale: zoom))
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

struct RouteMapView: UIViewRepresentable {
    let routes: [RouteCandidate]
    let selectedRouteID: UUID?
    let origin: Coordinate?
    let destination: Coordinate?
    let showsUserLocation: Bool
    let showsCenterPin: Bool
    let centerTarget: Coordinate?
    let followsUser: Bool
    let recenterRequest: Int
    let plannerPage: PlannerPage
    let isWideLayout: Bool
    let plannerSheetHeight: CGFloat
    let plannerMapInteractive: Bool
    let plannerLocationRequest: PlannerLocationRequest
    let plannerTransitionDetentFraction: CGFloat?
    let navigationObscuredTop: CGFloat
    let navigationObscuredBottom: CGFloat
    let reduceMotion: Bool
    let onPlannerViewport: (PlannerMapViewport) -> Void
    let onUserCameraGesture: () -> Void
    let claimPlannerLocation: (UUID, PlannerLocationFix) -> Bool
    let onPlannerLocationApplied: (UUID, Bool) -> Void
    let onCameraMove: () -> Void
    let onCameraIdle: (Coordinate) -> Void
    let onSelectRoute: (UUID) -> Void
    let onFollowChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LayoutMap {
        let map = LayoutMap(frame: .zero)
        let config = MKStandardMapConfiguration(elevationStyle: .flat)
        map.preferredConfiguration = config
        map.isPitchEnabled = false
        map.showsCompass = true
        map.showsScale = true
        map.tintColor = Theme.origin
        let coordinator = context.coordinator
        coordinator.install(on: map)
        map.delegate = coordinator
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

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var input: RouteMapView?
        private var pin = UIImageView(image: Theme.centerPinImage)
        private let shadow = UIView()
        private let feedback = UIImpactFeedbackGenerator(style: .light)
        private var plannerViewport: PlannerMapViewport?
        private var pickerCoordinate: CLLocationCoordinate2D?
        private var previewFitKey: PlannerMapPreviewFitKey?
        private var navigationInsets: UIEdgeInsets?
        private var appliedCenter: Coordinate?
        private var plannerCompass: MKCompassButton?
        private var userClaimedPickerCamera = false
        private var cancelledPlannerRequest: UUID?
        private var plannerCommandTask: Task<Void, Never>?
        /// One camera writer at a time: pan, then zoom. `recenterToken` voids a stale animation completion.
        private enum RecenterStage { case idle, panning, zooming }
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
        private var tweenToken = 0
        private var tweenCompletion: (() -> Void)?
        private var following = false
        private var pinLifted = false
        private var gestureMove = false
        private var moving = false
        private var transitioningTrackingMode = false
        private var cameraRevision = 0
        private var lines: [RouteLine] = []
        private var endpoints: [Endpoint] = []
        private var fitPoints: [Coordinate] = []
        private var lastGeometry: PlannerMapPreviewFitKey.Geometry?
        private var lastSelection: UUID?
        private var layoutTask: Task<Void, Never>?
        private var idleTask: Task<Void, Never>?
        private var needsInitialCamera = true
        private var needsPickerCenter = false

        func install(on map: LayoutMap) {
            installedMap = map
            pin.isUserInteractionEnabled = false
            pin.isAccessibilityElement = true
            pin.accessibilityLabel = "地图大头针，拖动地图调整位置"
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
            // Observe native recognizers without adding competing gestures (including double taps).
            observeCameraGestures(in: map)
            map.onLayoutChange = { [weak self, weak map] in
                guard let self, let map else { return }
                self.observeCameraGestures(in: map)
                self.scheduleLayout(on: map)
            }
        }

        func invalidate() {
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
            let geometryChanged = render(next, on: map)
            if next.followsUser { plannerViewport = nil } else { navigationInsets = nil }
            if next.followsUser || next.showsCenterPin { previewFitKey = nil }
            let insetChanged = next.followsUser && updateNavigationInsets(next, on: map)
            if !next.followsUser, previous?.followsUser == true {
                following = false
                setTracking(.none, animated: false, on: map)
            }
            if next.followsUser && (previous?.followsUser != true || previous?.recenterRequest != next.recenterRequest) {
                following = true
                setTracking(.followWithHeading, animated: !next.reduceMotion, on: map)
                applyNavigationZoom(on: map)
            }
            guard !map.bounds.isEmpty else { return }
            if !next.followsUser {
                updatePlannerViewport(next, on: map)
            } else if !following && (geometryChanged || insetChanged) {
                fitCamera(padding: navigationPadding, on: map)
            }
        }

        private func scheduleLayout(on map: LayoutMap) {
            layoutTask?.cancel()
            layoutTask = Task { @MainActor [weak self, weak map] in
                guard !Task.isCancelled, let self, let map, let input = self.input, !map.bounds.isEmpty else { return }
                if input.followsUser {
                    _ = self.updateNavigationInsets(input, on: map)
                    if self.following { self.applyNavigationZoom(on: map) }
                    else { self.fitCamera(padding: self.navigationPadding, on: map) }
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
                if needsInitialCamera || needsPickerCenter || input.centerTarget != appliedCenter {
                    needsPickerCenter = false
                    if !userClaimedPickerCamera && input.plannerLocationRequest.id == nil {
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
            }
            let safeBounds = viewport.bounds.inset(by: viewport.safeArea)
            let size = compass.intrinsicContentSize
            let width = size.width > 0 ? size.width : 44
            let height = size.height > 0 ? size.height : 44
            let visible = viewport.visibleBounds(sheetHeight: plannerOcclusion(input, viewport: viewport))
            let y = safeBounds.minY + PlannerMapViewport.locationTop
                + PlannerMapViewport.locationSize + PlannerMapViewport.controlGap
            let x = map.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? safeBounds.minX + PlannerMapViewport.locationTrailing + (PlannerMapViewport.locationSize - width) / 2
                : safeBounds.maxX - PlannerMapViewport.locationTrailing - (PlannerMapViewport.locationSize + width) / 2
            compass.frame = CGRect(x: x, y: y, width: width, height: height)
            compass.isHidden = compass.frame.maxY > visible.maxY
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
                // Standing still, the blue dot stops updating and its last snapshot predates the tap.
                // Give a delivery that is about to arrive (someone walking) a short head start, then
                // fall back to that snapshot. Each step re-reads the latest input and blue dot.
                var fix: PlannerLocationFix?
                var claimedID: UUID?
                while claimedID == nil {
                    guard !Task.isCancelled, let map, let input = self.input,
                          input.plannerMapInteractive, !input.followsUser, let id = input.plannerLocationRequest.id,
                          input.plannerLocationRequest.phase == .refreshing, self.cancelledPlannerRequest != id,
                          map.showsUserLocation, let tappedAt = input.plannerLocationRequest.tappedAt else { return }
                    let userLocation = map.userLocation
                    let snapshot = userLocation.location.flatMap {
                        PlannerLocationFix(coordinate: userLocation.coordinate, location: $0)
                    }
                    let waiting = snapshot.map { PlannerLocationRequest.isPreTap($0, tappedAt: tappedAt) } ?? true
                    if waiting, Date.now < tappedAt + PlannerLocationRequest.stillHeadStart {
                        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                        continue
                    }
                    guard let snapshot, input.claimPlannerLocation(id, snapshot) else { return }
                    fix = snapshot
                    claimedID = id
                }
                guard let map, let input = self.input, let viewport = self.plannerViewport,
                      let fix, let id = claimedID else { return }
                let sheetHeight = self.plannerOcclusion(input, viewport: viewport)
                let visible = viewport.visibleBounds(sheetHeight: sheetHeight)
                // Use the same validated native annotation snapshot, with no coordinate conversion.
                // On the picker the blue dot lands on the pin tip, so the pin keeps pointing at where you are.
                let anchor = input.showsCenterPin ? viewport.pickerAnchor : CGPoint(x: visible.midX, y: visible.midY)
                let outcome = viewport.hasRoomForLocationButton(sheetHeight: sheetHeight)
                    ? self.recenter(fix.coordinate, at: anchor, requestID: id, on: map, animated: !input.reduceMotion)
                    : .failed
                if outcome != .failed, input.showsCenterPin { self.userClaimedPickerCamera = true }
                // An animated recenter reports when its last segment ends; the request stays in
                // `.applying` until then, so a second tap is ignored.
                if outcome != .started { input.onPlannerLocationApplied(id, outcome == .done) }
            }
        }

        private enum RecenterOutcome { case failed, done, started }

        /// The screen conversion samples the current heading and pitch. Move the center to put you at the
        /// anchor, then zoom in to about 200 m when farther out; heading and pitch carry over. Pan and zoom
        /// are separate camera moves, never at the same time. Far away, or with reduced motion, it just lands.
        private func recenter(_ coordinate: CLLocationCoordinate2D, at anchor: CGPoint, requestID: UUID,
                              on map: LayoutMap, animated: Bool) -> RecenterOutcome {
            guard recenterStage == .idle, CLLocationCoordinate2DIsValid(coordinate),
                  let shown = validCoordinate(at: anchor, on: map) else { return .failed }
            let camera = map.camera
            let metersPerPoint = MKMetersPerMapPointAtLatitude(camera.centerCoordinate.latitude)
            let widthMeters = map.visibleMapRect.width * metersPerPoint
            let pointScale = map.bounds.width > 0 ? widthMeters / map.bounds.width : 1
            guard let plan = PlannerMapCamera.recenterPlan(center: camera.centerCoordinate, shown: shown, target: coordinate,
                                                           visibleWidthMeters: widthMeters, metersPerPoint: pointScale) else { return .failed }
            switch plan.mode {
            case .none:
                return .done
            case .jump:
                camera.centerCoordinate = plan.finalCenter
                camera.centerCoordinateDistance *= plan.zoomScale
                map.setCamera(camera, animated: false)
                return .done
            case .animated:
                guard animated else {
                    camera.centerCoordinate = plan.finalCenter
                    camera.centerCoordinateDistance *= plan.zoomScale
                    map.setCamera(camera, animated: false)
                    return .done
                }
                recenterToken += 1
                recenterRequestID = requestID
                runRecenter(plan, requestID: requestID, token: recenterToken, on: map)
                return .started
            }
        }

        private func runRecenter(_ plan: PlannerMapCamera.RecenterPlan, requestID: UUID, token: Int, on map: LayoutMap) {
            func zoom() {
                guard plan.zoomScale < 1 else { finishRecenter(requestID: requestID, token: token, on: map); return }
                recenterStage = .zooming
                let base = map.camera.copy() as! MKMapCamera
                let camera = base.copy() as! MKMapCamera
                camera.centerCoordinate = plan.finalCenter
                camera.centerCoordinateDistance *= plan.zoomScale
                animateCamera(from: base, to: camera, duration: plan.zoomDuration, curve: .easeOut, token: token, on: map) { [weak self, weak map] in
                    guard let self, let map else { return }
                    self.finishRecenter(requestID: requestID, token: token, on: map)
                }
            }
            guard let panCenter = plan.panCenter else { zoom(); return }
            recenterStage = .panning
            let base = map.camera.copy() as! MKMapCamera
            let camera = base.copy() as! MKMapCamera
            camera.centerCoordinate = panCenter
            animateCamera(from: base, to: camera, duration: plan.panDuration, curve: .easeInOut, token: token, on: map) { zoom() }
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
        private func animateCamera(from base: MKMapCamera, to camera: MKMapCamera, duration: TimeInterval, curve: CameraCurve,
                                   token: Int, on map: LayoutMap, then next: @escaping () -> Void) {
            endTween()
            guard duration > 0 else { map.setCamera(camera, animated: false); next(); return }
            tweenFrom = base
            tweenTo = camera
            tweenDuration = duration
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
            applyTween(from: from, to: to, progress: tweenCurve.value(raw), on: map)
            guard raw >= 1, recenterToken == tweenToken else { return }
            let completion = tweenCompletion
            endTween()
            completion?()
        }

        private func applyTween(from: MKMapCamera, to: MKMapCamera, progress: Double, on map: LayoutMap) {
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
            camera.centerCoordinateDistance = from.centerCoordinateDistance * pow(ratio, progress)
            map.setCamera(camera, animated: false)
        }

        private func endTween() {
            tweenLink?.invalidate()
            tweenLink = nil
            tweenFrom = nil
            tweenTo = nil
            tweenCompletion = nil
        }

        private func finishRecenter(requestID: UUID, token: Int, on map: LayoutMap) {
            guard recenterToken == token else { return }
            recenterStage = .idle
            recenterRequestID = nil
            setPinLifted(false, animated: true)
            reportIdle(on: map)
            input?.onPlannerLocationApplied(requestID, true)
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
            if gesture.state == .began || (gesture is UITapGestureRecognizer && gesture.state == .ended) {
                cancelForUserGesture()
            }
        }

        @objc private func compassTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, input?.plannerMapInteractive == true else { return }
            cancelForUserGesture()
        }

        private func cancelForUserGesture() {
            guard let input, !input.followsUser else { return }
            if let map = installedMap { stopRecenter(on: map) }
            userClaimedPickerCamera = true
            cancelledPlannerRequest = input.plannerLocationRequest.id
            input.onUserCameraGesture()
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
            return UIEdgeInsets(top: insets.top + 30, left: 32, bottom: insets.bottom + 30, right: 32)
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

        private func reportIdle(on map: LayoutMap) {
            idleTask?.cancel()
            let token = cameraRevision
            idleTask = Task { @MainActor [weak self, weak map] in
                guard !Task.isCancelled, let self, let map, self.cameraRevision == token,
                      self.input?.showsCenterPin == true,
                      let anchor = self.plannerViewport?.pickerAnchor,
                      let point = self.validCoordinate(at: anchor, on: map) else { return }
                self.pickerCoordinate = point
                self.input?.onCameraIdle(MapKitCoordinates.fromMap(point))
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard input?.showsCenterPin == true else { return }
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
            let request = input?.recenterRequest
            Task { @MainActor [weak self] in
                guard let self, self.input?.followsUser == true, !self.following, request == self.input?.recenterRequest else { return }
                self.input?.onFollowChange(false)
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard let map = mapView as? LayoutMap else { return }
            if following, map.userTrackingMode != .none {
                applyNavigationZoom(on: map)
            } else {
                schedulePlannerCommand(on: map)
            }
        }

        private func applyNavigationZoom(on map: LayoutMap) {
            guard let location = map.userLocation.location,
                  CLLocationCoordinate2DIsValid(location.coordinate), !map.bounds.isEmpty else { return }
            let point = MapKitCoordinates.toMap(Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
            // Preserve Apple's native tracking/heading; changing the visible rect would turn it off.
            let camera = map.camera
            let metersPerPoint = MKMetersPerMapPointAtLatitude(point.latitude)
            let width = map.visibleMapRect.width * metersPerPoint
            guard width.isFinite, width > 0, width > 650 || width < 200 else { return }
            camera.centerCoordinateDistance *= 400 / width
            transitioningTrackingMode = true
            map.setCamera(camera, animated: false)
            if map.userTrackingMode == .none { map.setUserTrackingMode(.followWithHeading, animated: false) }
            transitioningTrackingMode = false
        }

        private func render(_ input: RouteMapView, on map: LayoutMap) -> Bool {
            let geometry = PlannerMapPreviewFitKey.Geometry(routes: input.routes.map(\.id), origin: input.origin, destination: input.destination)
            let changed = geometry != lastGeometry
            guard changed || lastSelection != input.selectedRouteID else { return false }
            lastGeometry = geometry
            lastSelection = input.selectedRouteID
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
            if changed {
                map.removeAnnotations(endpoints)
                endpoints = [(input.origin, true), (input.destination, false)].compactMap { coordinate, isOrigin in
                    guard let coordinate else { return nil }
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

        private func fitCamera(padding: UIEdgeInsets, on map: LayoutMap) {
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
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let endpoint = annotation as? Endpoint else { return nil }
            let identifier = endpoint.isOrigin ? "origin" : "destination"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: endpoint, reuseIdentifier: identifier)
            view.annotation = endpoint
            view.frame.size = CGSize(width: 18, height: 18)
            view.layer.cornerRadius = 9
            view.layer.borderWidth = 3
            view.layer.borderColor = UIColor.white.cgColor
            view.backgroundColor = endpoint.isOrigin ? Theme.origin : Theme.accent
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
