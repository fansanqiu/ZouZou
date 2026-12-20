import MapKit
import UIKit

extension RouteMapView {
    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var input: RouteMapView?
        private weak var installedMap: LayoutMap?
        private var plannerViewport: PlannerMapViewport?
        private var previewFitKey: PlannerMapPreviewFitKey?
        private var navigationInsets: UIEdgeInsets?
        private var plannerCompass: MKCompassButton?
        private var compassTapGesture: UITapGestureRecognizer?
        private let drawing = RouteMapDrawing()
        private let tracking = NavigationMapTracking()
        private lazy var picker: PickerMapCamera = {
            let camera = PickerMapCamera(
                input: { [weak self] in self?.input },
                anchor: { [weak self] in self?.plannerViewport?.pickerAnchor }
            )
            camera.onReturnPinCleared = { [weak self] in
                guard let self, let map = self.installedMap, let input = self.input else { return }
                self.drawing.updateDestinationPin(input.destinationPin, on: map)
            }
            return camera
        }()
        private var layoutTask: Task<Void, Never>?

        func install(on map: LayoutMap) {
            installedMap = map
            picker.installPin(on: map)
            let tap = UITapGestureRecognizer(target: self, action: #selector(routeTap(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            map.addGestureRecognizer(tap)
            picker.installGestures(on: map, delegate: self, observe: observeCameraGesture)
            // Observe native recognizers without adding competing gestures (including double taps).
            observeCameraGestures(in: map)
            map.onLayoutChange = { [weak self, weak map] in
                guard let self, let map else { return }
                self.observeCameraGestures(in: map)
                self.scheduleLayout(on: map)
            }
        }

        func invalidate() {
            picker.invalidate()
            layoutTask?.cancel()
            input = nil
        }

        func update(_ next: RouteMapView, on map: LayoutMap) {
            let previous = input
            input = next
            if map.showsCompass != next.followsUser { map.showsCompass = next.followsUser }
            if next.followsUser { plannerCompass?.isHidden = true }
            if map.showsUserLocation != next.showsUserLocation { map.showsUserLocation = next.showsUserLocation }
            let selectableFeatures: MKMapFeatureOptions = next.onSelectPointOfInterest == nil ? [] : .pointsOfInterest
            if map.selectableMapFeatures != selectableFeatures { map.selectableMapFeatures = selectableFeatures }
            picker.updatePin(next, wasVisible: previous?.showsCenterPin == true,
                             previousDestinationPin: previous?.destinationPin)
            // Only the picker takes the camera over; followed navigation keeps MapKit's own gestures.
            picker.setGesturesEnabled(next.showsCenterPin && !next.followsUser, on: map)
            let geometryChanged = drawing.update(routes: next.routes, selectedRouteID: next.selectedRouteID,
                                                 origin: next.origin, destination: next.destination,
                                                 destinationPin: next.destinationPin ?? picker.returnPinCoordinate, on: map)
            if next.followsUser { plannerViewport = nil } else { navigationInsets = nil }
            if next.followsUser || next.showsCenterPin { previewFitKey = nil }
            let insetChanged = next.followsUser && updateNavigationInsets(next, on: map)
            if !next.followsUser, previous?.followsUser == true {
                tracking.setFollowing(false, animated: false, on: map)
            }
            let cameraChanged = next.followsUser
                && (previous?.followsUser != true || previous?.navigationCamera != next.navigationCamera)
            if cameraChanged {
                tracking.setFollowing(next.navigationCamera == .following, animated: !next.reduceMotion, on: map)
            }
            guard !map.bounds.isEmpty else { return }
            if !next.followsUser {
                updatePlannerViewport(next, on: map)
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
                    if self.tracking.isFollowing { self.tracking.applyZoomRange(on: map) }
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
            }
            updatePlannerCompass(input, viewport: viewport, on: map)

            if input.showsCenterPin {
                picker.updateViewport(input, viewport: viewport, viewportChanged: viewportChanged, on: map)
            } else if let geometry = drawing.geometry {
                let key = PlannerMapPreviewFitKey(viewport: viewport, page: input.plannerPage, geometry: geometry)
                guard previewFitKey != key else { return }
                previewFitKey = key
                let padding = viewport.previewPadding(sheetHeight: plannerOcclusion(input, viewport: viewport))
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
            // 指南针占安全区顶下的第一格，右上角不放别的控件。
            let y = safeBounds.minY + PlannerMapViewport.locationTop
            let x = map.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? safeBounds.minX + PlannerMapViewport.locationTrailing + (PlannerMapViewport.locationSize - width) / 2
                : safeBounds.maxX - PlannerMapViewport.locationTrailing - (PlannerMapViewport.locationSize + width) / 2
            compass.frame = CGRect(x: x, y: y, width: width, height: height)
            compass.isHidden = compass.frame.maxY > visible.maxY
        }

        private func plannerOcclusion(_ input: RouteMapView, viewport: PlannerMapViewport) -> CGFloat {
            input.plannerSheetHeight > 0 ? input.plannerSheetHeight + viewport.safeArea.bottom : 0
        }

        private let observedCameraGestures = NSHashTable<UIGestureRecognizer>.weakObjects()

        private func observeCameraGestures(in view: UIView) {
            for recognizer in view.gestureRecognizers ?? [] where !observedCameraGestures.contains(recognizer) {
                let cameraTap = (recognizer as? UITapGestureRecognizer).map {
                    $0.numberOfTapsRequired > 1 || $0.numberOfTouchesRequired > 1
                } ?? false
                if cameraTap || recognizer is UIPanGestureRecognizer || recognizer is UIPinchGestureRecognizer
                    || recognizer is UIRotationGestureRecognizer {
                    observeCameraGesture(recognizer)
                }
            }
            view.subviews.forEach(observeCameraGestures(in:))
        }

        private func observeCameraGesture(_ recognizer: UIGestureRecognizer) {
            recognizer.addTarget(self, action: #selector(cameraGesture(_:)))
            observedCameraGestures.add(recognizer)
        }

        @objc private func cameraGesture(_ gesture: UIGestureRecognizer) {
            if input?.followsUser == true {
                reportNavigationGesture(gesture)
                return
            }
            if gesture.state == .began || (gesture is UITapGestureRecognizer && gesture.state == .ended) {
                picker.claimForUserGesture()
            }
        }

        /// 导航中拖动、缩放、旋转或双击缩放：按下离开跟随，松手开始计时。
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
            picker.claimForUserGesture()
            picker.turnNorth()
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

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            picker.regionWillChange(on: mapView)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            picker.regionDidChange(on: mapView)
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
            guard let feature = annotation as? MKMapFeatureAnnotation, feature.featureType == .pointOfInterest,
                  let select = input?.onSelectPointOfInterest else { return }
            mapView.deselectAnnotation(feature, animated: false)
            select(feature)
        }

        func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            guard tracking.didChangeMode(to: mode) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.input?.followsUser == true, !self.tracking.isFollowing,
                      self.input?.navigationCamera == .following else { return }
                self.input?.onNavigationGesture(.trackingLost)
            }
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            if tracking.isFollowing, mapView.userTrackingMode != .none {
                tracking.applyZoomRange(on: mapView)
            }
        }

        private func fitCamera(padding: UIEdgeInsets, points: [Coordinate]? = nil, on map: LayoutMap) {
            let fitPoints = points ?? drawing.fitPoints
            guard !tracking.isFollowing, !map.bounds.isEmpty, !fitPoints.isEmpty else { return }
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
                  let input, !input.showsCenterPin, !input.followsUser,
                  let id = drawing.routeID(at: gesture.location(in: map), on: map) else { return }
            input.onSelectRoute(id)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // The map's route tap recognizer must not also select a route behind the compass.
            if let compass = plannerCompass, gestureRecognizer.view !== compass,
               let hit = touch.view, hit === compass || hit.isDescendant(of: compass) { return false }
            picker.interruptMotionForNewTouch(on: gestureRecognizer)
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            drawing.view(for: annotation, on: mapView)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            drawing.renderer(for: overlay)
        }
    }
}
