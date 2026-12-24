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
        private var compassButton: MKCompassButton?
        private var compassTapGesture: UITapGestureRecognizer?
        private let drawing = RouteMapDrawing()
        private let tracking = NavigationMapTracking()
        private let headingCone = NavigationHeadingConeController()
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
            map.onTraitChange = { [weak self, weak map] in
                guard let self, let map else { return }
                self.drawing.updateAppearance(on: map)
            }
        }

        func invalidate() {
            drawing.invalidate()
            tracking.stop()
            headingCone.stop()
            activeNavigationGestures.removeAll()
            picker.invalidate()
            layoutTask?.cancel()
            input = nil
        }

        func update(_ next: RouteMapView, on map: LayoutMap) {
            let previous = input
            input = next
            // 首页与导航页共用唯一一个原生 MKCompassButton，避免双实例抢绑定，按页面切换位置。
            if map.showsCompass { map.showsCompass = false }
            // 导航中隐藏左上角比例尺。
            if map.showsScale != !next.followsUser { map.showsScale = !next.followsUser }
            if !next.followsUser { activeNavigationGestures.removeAll() }
            if map.showsUserLocation != next.showsUserLocation { map.showsUserLocation = next.showsUserLocation }
            let selectableFeatures: MKMapFeatureOptions = next.onSelectPointOfInterest == nil ? [] : .pointsOfInterest
            if map.selectableMapFeatures != selectableFeatures { map.selectableMapFeatures = selectableFeatures }
            picker.updatePin(next, wasVisible: previous?.showsCenterPin == true,
                             previousDestinationPin: previous?.destinationPin)
            // Only the picker takes the camera over; followed navigation keeps MapKit's own gestures.
            picker.setGesturesEnabled(next.showsCenterPin && !next.followsUser, on: map)
            drawing.updateAccessibility(language: next.language, on: map)
            let geometryChanged = drawing.update(routes: next.routes, selectedRouteID: next.selectedRouteID,
                                                 origin: next.origin, destination: next.destination,
                                                 destinationPin: next.destinationPin ?? picker.returnPinCoordinate,
                                                 isNavigating: next.followsUser,
                                                 navigationRouteProgress: next.followsUser ? next.navigationRouteProgress : nil,
                                                 on: map)
            drawing.updateScale(on: map)
            if next.followsUser { plannerViewport = nil } else { navigationInsets = nil }
            if next.followsUser || next.showsCenterPin { previewFitKey = nil }
            let insetChanged = next.followsUser && updateNavigationInsets(next, on: map)
            headingCone.setActive(next.followsUser, on: map)
            if !next.followsUser, previous?.followsUser == true {
                tracking.setFollowing(false, animated: false, on: map)
            }
            let enteringNavigation = next.followsUser && previous?.followsUser != true
            let cameraChanged = next.followsUser
                && (enteringNavigation || previous?.navigationCamera != next.navigationCamera)
            let switchingToOverview = cameraChanged && next.navigationCamera == .overview && !map.bounds.isEmpty
            if cameraChanged, !switchingToOverview {
                tracking.setFollowing(
                    next.navigationCamera == .following,
                    animated: !next.reduceMotion && !enteringNavigation,
                    fallbackCoordinate: next.origin,
                    on: map
                )
            }
            guard !map.bounds.isEmpty else { return }
            if !next.followsUser {
                updatePlannerViewport(next, on: map)
            } else if next.navigationCamera == .overview,
                      (next.navigationCamera != previous?.navigationCamera || geometryChanged || insetChanged) {
                if !fitNavigationOverview(next, on: map), switchingToOverview {
                    tracking.setFollowing(false, animated: false, on: map)
                }
            }
        }

        private func scheduleLayout(on map: LayoutMap) {
            layoutTask?.cancel()
            layoutTask = Task { @MainActor [weak self, weak map] in
                guard !Task.isCancelled, let self, let map, let input = self.input, !map.bounds.isEmpty else { return }
                if input.followsUser {
                    _ = self.updateNavigationInsets(input, on: map)
                    if input.navigationCamera == .overview {
                        self.fitNavigationOverview(input, on: map)
                    }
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

        private func ensureCompassButton(on map: LayoutMap) -> MKCompassButton {
            if let compassButton { return compassButton }
            let compass = MKCompassButton(mapView: map)
            compass.compassVisibility = .adaptive
            // Observe taps without replacing or delaying MapKit's own interaction or accessibility.
            let tap = UITapGestureRecognizer(target: self, action: #selector(compassTap(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            compass.addGestureRecognizer(tap)
            map.addSubview(compass)
            compassButton = compass
            compassTapGesture = tap
            return compass
        }

        private func updateCompassTapBehavior(takesOver: Bool) {
            guard let tap = compassTapGesture else { return }
            tap.cancelsTouchesInView = takesOver
            tap.delaysTouchesBegan = takesOver
            tap.delaysTouchesEnded = takesOver
        }

        private func updatePlannerCompass(_ input: RouteMapView, viewport: PlannerMapViewport, on map: LayoutMap) {
            let compass = ensureCompassButton(on: map)
            // With the pin shown the compass turn is ours, so the tap must win over MapKit's own center pivot.
            updateCompassTapBehavior(takesOver: input.showsCenterPin)
            let safeBounds = viewport.bounds.inset(by: viewport.safeArea)
            let size = compass.intrinsicContentSize
            let width = size.width > 0 ? size.width : 44
            let height = size.height > 0 ? size.height : 44
            let visible = viewport.visibleBounds(sheetHeight: plannerOcclusion(input, viewport: viewport))
            // 首页指南针占安全区顶下的第一格，右上角不放别的控件。
            let y = safeBounds.minY + PlannerMapViewport.locationTop
            let x = map.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? safeBounds.minX + PlannerMapViewport.locationTrailing + (PlannerMapViewport.locationSize - width) / 2
                : safeBounds.maxX - PlannerMapViewport.locationTrailing - (PlannerMapViewport.locationSize + width) / 2
            compass.frame = CGRect(x: x, y: y, width: width, height: height)
            let visibility: MKFeatureVisibility = compass.frame.maxY > visible.maxY ? .hidden : .adaptive
            if compass.compassVisibility != visibility { compass.compassVisibility = visibility }
        }

        /// 导航页复用同一个原生 MKCompassButton：挪到顶部玻璃指示卡下方 12pt，与右侧大号按钮列垂直居中对齐。
        private func updateNavigationCompass(_ input: RouteMapView, insets: UIEdgeInsets, on map: LayoutMap) {
            let compass = ensureCompassButton(on: map)
            updateCompassTapBehavior(takesOver: false)
            guard !map.bounds.isEmpty else {
                if compass.compassVisibility != .hidden { compass.compassVisibility = .hidden }
                return
            }
            let safe = input.isWideLayout ? map.safeAreaInsets : map.window?.safeAreaInsets ?? map.safeAreaInsets
            let size = compass.intrinsicContentSize
            let width = size.width > 0 ? size.width : 44
            let height = size.height > 0 ? size.height : 44
            let trailing = max(safe.right, NavigationButtonColumnLayout.trailing)
            let leading = max(safe.left, NavigationButtonColumnLayout.trailing)
            let columnWidth: CGFloat = 50
            let y = insets.top + NavigationButtonColumnLayout.spacing
            let x = map.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? leading + (columnWidth - width) / 2
                : map.bounds.maxX - trailing - (columnWidth + width) / 2
            compass.frame = CGRect(x: x, y: y, width: width, height: height)
            let visibility: MKFeatureVisibility = compass.frame.maxY > map.bounds.maxY - insets.bottom ? .hidden : .adaptive
            if compass.compassVisibility != visibility { compass.compassVisibility = visibility }
        }

        private func plannerOcclusion(_ input: RouteMapView, viewport: PlannerMapViewport) -> CGFloat {
            input.plannerSheetHeight > 0 ? input.plannerSheetHeight + viewport.safeArea.bottom : 0
        }

        private let observedCameraGestures = NSHashTable<UIGestureRecognizer>.weakObjects()
        private var activeNavigationGestures = Set<ObjectIdentifier>()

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
            // The picker disables native tap zoom and handles its own two-finger tap.
            let nativeZoomTap = input?.showsCenterPin != true && gesture is UITapGestureRecognizer && gesture.state == .ended
            if gesture.state == .began || nativeZoomTap {
                picker.claimForUserGesture()
            }
        }

        /// 导航中无论是跟随还是总览，移动、旋转或缩放都会进入手动偏离态（按钮变为 `location.fill`），
        /// 同步释放跟随与缩放区间以保证从第一帧起自由交互，所有手指松开后再启动 9 秒自动回正倒计时。
        private func reportNavigationGesture(_ gesture: UIGestureRecognizer) {
            guard let input else { return }
            if gesture is UITapGestureRecognizer {
                if gesture.state == .ended {
                    if let map = installedMap { tracking.releaseForUserGesture(on: map) }
                    input.onNavigationGesture(.began)
                    input.onNavigationGesture(.ended)
                }
                return
            }
            let id = ObjectIdentifier(gesture)
            switch gesture.state {
            case .began:
                activeNavigationGestures.insert(id)
                if let map = installedMap { tracking.releaseForUserGesture(on: map) }
                input.onNavigationGesture(.began)
            case .ended, .cancelled, .failed:
                guard activeNavigationGestures.remove(id) != nil else { return }
                if activeNavigationGestures.isEmpty {
                    input.onNavigationGesture(.ended)
                }
            default:
                break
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
            let safe = input.isWideLayout ? map.safeAreaInsets : map.window?.safeAreaInsets ?? map.safeAreaInsets
            let obscuredTopInMap: CGFloat = if input.navigationObscuredTop > 0 {
                map.window != nil
                    ? max(0, map.convert(CGPoint(x: 0, y: input.navigationObscuredTop), from: nil).y)
                    : input.navigationObscuredTop
            } else {
                0
            }
            let insets = UIEdgeInsets(top: max(obscuredTopInMap, safe.top), left: 0,
                                     bottom: max(safe.bottom, min(input.navigationObscuredBottom, map.bounds.height * 0.6)), right: 0)
            let changed = navigationInsets != insets
            navigationInsets = insets
            // insets.top / bottom 已包含顶部转向卡与底部面板（含安全区），不再叠加原生 safeArea。
            setMargins(UIEdgeInsets(top: insets.top + 8, left: max(8, safe.left),
                                   bottom: insets.bottom + 8, right: max(8, safe.right)),
                       usingNativeSafeArea: false, on: map)
            updateNavigationCompass(input, insets: insets, on: map)
            return changed
        }

        private var navigationPadding: UIEdgeInsets {
            let insets = navigationInsets ?? .zero
            let padding = NavigationOverview.padding(obscuredTop: insets.top, obscuredBottom: insets.bottom)
            return UIEdgeInsets(top: padding.top, left: padding.leading, bottom: padding.bottom, right: padding.trailing)
        }

        /// 总览：剩余路线包围盒加内边距；没有剩余路线时退回整条路线与起终点。
        @discardableResult
        private func fitNavigationOverview(_ input: RouteMapView, on map: LayoutMap) -> Bool {
            let points = input.navigationOverviewBox.map {
                [Coordinate(latitude: $0.minLatitude, longitude: $0.minLongitude),
                 Coordinate(latitude: $0.maxLatitude, longitude: $0.maxLongitude)]
            }
            return fitCamera(padding: navigationPadding, points: points, useNavigationCurve: true, on: map)
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            picker.regionWillChange(on: mapView)
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            headingCone.didAddAnnotationViews(views, on: mapView)
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard input?.followsUser == true else { return }
            drawing.updateLiveUserLocation(userLocation.coordinate, on: mapView)
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            headingCone.updateRotation(on: mapView)
            drawing.updateScale(on: mapView)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            picker.regionDidChange(on: mapView)
            headingCone.updateRotation(on: mapView)
            drawing.updateScale(on: mapView)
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

        @discardableResult
        private func fitCamera(padding: UIEdgeInsets, points: [Coordinate]? = nil, useNavigationCurve: Bool = false, on map: LayoutMap) -> Bool {
            let fitPoints = points ?? drawing.fitPoints
            guard (useNavigationCurve || !tracking.isFollowing), !map.bounds.isEmpty, !fitPoints.isEmpty else { return false }
            let rect = fitPoints.map { MKMapPoint(MapKitCoordinates.toMap($0)) }.reduce(MKMapRect.null) { result, point in
                result.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            guard let center = fitPoints.first else { return false }
            let metersPerPoint = MKMetersPerMapPointAtLatitude(center.latitude)
            let minimumSize = 500 / metersPerPoint
            let bounds = rect.insetBy(dx: min(0, (rect.width - minimumSize) / 2), dy: min(0, (rect.height - minimumSize) / 2))
            let animated = input?.reduceMotion == false
            if useNavigationCurve {
                tracking.animateToOverview(bounds: bounds, edgePadding: padding, animated: animated, on: map)
            } else {
                map.setVisibleMapRect(bounds, edgePadding: padding, animated: animated)
            }
            return true
        }

        @objc private func routeTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let map = gesture.view as? LayoutMap,
                  let input, !input.showsCenterPin, !input.followsUser,
                  let id = drawing.routeID(at: gesture.location(in: map), on: map) else { return }
            input.onSelectRoute(id)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // The map's route tap recognizer must not also select a route behind the compass.
            if let compass = compassButton, gestureRecognizer.view !== compass,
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
            drawing.renderer(for: overlay, on: mapView)
        }
    }
}
