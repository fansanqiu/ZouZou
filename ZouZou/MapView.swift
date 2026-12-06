import MapKit
import SwiftUI

/// Planner camera geometry comes from the map and device, never from the sheet.
struct PlannerMapViewport: Equatable {
    let bounds: CGRect
    let safeArea: UIEdgeInsets
    let isWideLayout: Bool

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
    let plannerTransitionDetentFraction: CGFloat?
    let navigationObscuredTop: CGFloat
    let navigationObscuredBottom: CGFloat
    let reduceMotion: Bool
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
            map.onLayoutChange = { [weak self, weak map] in
                guard let self, let map else { return }
                self.scheduleLayout(on: map)
            }
        }

        func invalidate() {
            layoutTask?.cancel()
            idleTask?.cancel()
            input = nil
        }

        func update(_ next: RouteMapView, on map: LayoutMap) {
            let previous = input
            input = next
            if map.showsUserLocation != next.showsUserLocation { map.showsUserLocation = next.showsUserLocation }
            let enteredPicker = next.showsCenterPin && previous?.showsCenterPin != true
            let exitedPicker = !next.showsCenterPin && previous?.showsCenterPin == true
            if enteredPicker { needsPickerCenter = true }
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
            }

            if input.showsCenterPin {
                if viewportChanged || needsPickerCenter {
                    let anchor = viewport.pickerAnchor
                    pin.bounds = CGRect(origin: .zero, size: pin.image?.size ?? .zero)
                    pin.center = CGPoint(x: anchor.x, y: anchor.y - pin.bounds.height / 2)
                    shadow.center = anchor
                }
                if needsInitialCamera || needsPickerCenter || input.centerTarget != appliedCenter {
                    needsPickerCenter = false
                    applyPickerCenter(input.centerTarget, in: viewport, on: map)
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
            guard following, let map = mapView as? LayoutMap, map.userTrackingMode != .none else { return }
            applyNavigationZoom(on: map)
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
