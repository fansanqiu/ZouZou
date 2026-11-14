#if !targetEnvironment(simulator)
@preconcurrency import MAMapKit
import SwiftUI
import UIKit

struct AMapRouteMapView: UIViewRepresentable {
    let routes: [RouteCandidate]
    let selectedRouteID: UUID?
    let origin: Coordinate?
    let destination: Coordinate?
    /// 运动设置：浅绿圈；其余时候为 nil。
    var reach: ReachCircle? = nil
    /// 同意地图服务之后才显示我的位置：打开它会触发系统定位权限弹窗。
    var showsUserLocation: Bool = false
    /// 浅绿圈顶端在地图视图里的位置（放「30 分钟能跑到」标签）；没有圈时为 nil。
    var onReachTopChange: (CGPoint?) -> Void = { _ in }
    /// 选点页：地图中心显示固定的大头针，停止移动后回报中心坐标。
    let showsCenterPin: Bool
    /// 选点页的镜头目标；值变化时把地图中心移到这里。
    let centerTarget: Coordinate?
    /// Follows the user's position and heading; used while navigating.
    let followsUser: Bool
    /// Incremented by the caller to snap the camera back to the user while navigating.
    let recenterRequest: Int
    /// Height of UI floating over the top and bottom map edges, measured from those edges.
    let obscuredTop: CGFloat
    let obscuredBottom: CGFloat
    let reduceMotion: Bool
    /// 选点页：地图开始移动（大头针抬起）。
    let onCameraMove: () -> Void
    let onCameraIdle: (Coordinate) -> Void
    let onSelectRoute: (UUID) -> Void
    let onFollowChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        guard let map = view as? MAMapView else { return }
        map.showsUserLocation = false
        map.delegate = nil
    }

    func makeUIView(context: Context) -> UIView {
        do { try AMapConfiguration.prepare() } catch {
            let label = UILabel()
            label.text = error.localizedDescription
            label.numberOfLines = 0
            label.textAlignment = .center
            return label
        }
        let map = MAMapView(frame: .zero)
        map.delegate = context.coordinator
        map.touchPOIEnabled = false
        context.coordinator.installPin(on: map)
        return map
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let map = view as? MAMapView else { return }
        if map.showsUserLocation != showsUserLocation { map.showsUserLocation = showsUserLocation }
        let coordinator = context.coordinator
        coordinator.showsCenterPin = showsCenterPin
        coordinator.onCameraMove = onCameraMove
        coordinator.onCameraIdle = onCameraIdle
        coordinator.onSelectRoute = onSelectRoute
        coordinator.onFollowChange = onFollowChange
        coordinator.reduceMotion = reduceMotion
        coordinator.onReachTopChange = onReachTopChange
        coordinator.applyInsets(top: obscuredTop, bottom: obscuredBottom, on: map)
        coordinator.render(
            routes: routes,
            selectedRouteID: selectedRouteID,
            origin: origin,
            destination: destination,
            reach: reach,
            on: map
        )
        coordinator.applyFollow(followsUser, recenterRequest: recenterRequest, on: map)
        coordinator.applyCenterTarget(showsCenterPin ? centerTarget : nil, on: map)
    }

    /// Carries route identity and emphasis through AMap's delegate callbacks.
    final class RoutePolyline: MAPolyline {
        var routeID: UUID?
        var isSelected = false
    }

    final class EndpointAnnotation: MAPointAnnotation {
        enum Kind: String { case origin, destination }
        var kind: Kind = .origin
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MAMapViewDelegate {
        private var annotationSignature = ""
        private var cameraSignature = ""
        private var appliedInsets = UIEdgeInsets.zero
        private var isFollowing = false
        private var lastRecenterRequest = 0
        var showsCenterPin = false {
            didSet {
                pinView.isHidden = !showsCenterPin
                pinShadow.isHidden = !showsCenterPin
                if !showsCenterPin { setPinLifted(false, animated: false) }
            }
        }
        var reduceMotion = false
        var onCameraMove: (() -> Void)?
        var onCameraIdle: ((Coordinate) -> Void)?
        private var appliedCenterTarget: Coordinate?
        private let pinView = UIImageView()
        /// 大头针抬起时落在地面上的阴影。
        private let pinShadow = UIView()
        private var isPinLifted = false
        /// 这次移动是否由手势引起；只有手势移动停下时才给触感。
        private var isGestureMove = false
        private let dropFeedback = UIImpactFeedbackGenerator(style: .light)
        /// 抬起时大头针上移的距离。
        private static let pinLift: CGFloat = 8
        /// 地图可见区域（扣除浮层后）；大头针尖端固定在它的中心。
        private let viewport = UILayoutGuide()
        private var viewportTop: NSLayoutConstraint?
        private var viewportBottom: NSLayoutConstraint?
        var onSelectRoute: ((UUID) -> Void)?
        var onFollowChange: ((Bool) -> Void)?
        var onReachTopChange: ((CGPoint?) -> Void)?
        private var reach: ReachCircle?
        private var lastReportedReachTop: CGPoint?

        /// 把圈顶的屏幕位置告诉界面；不在视图更新里直接改状态。
        func reportReachTop(on map: MAMapView) {
            let point = reach.map { reach -> CGPoint in
                let top = reach.center.point(bearingDegrees: 0, distanceMeters: reach.radiusMeters)
                return map.convert(ChinaCoordinates.toGCJ(top).clLocationCoordinate, toPointTo: map)
            }
            guard point != lastReportedReachTop else { return }
            lastReportedReachTop = point
            let callback = onReachTopChange
            DispatchQueue.main.async { callback?(point) }
        }

        func mapViewRegionChanged(_ mapView: MAMapView) {
            reportReachTop(on: mapView)
        }

        func installPin(on map: MAMapView) {
            map.addLayoutGuide(viewport)
            let top = viewport.topAnchor.constraint(equalTo: map.topAnchor)
            let bottom = viewport.bottomAnchor.constraint(equalTo: map.bottomAnchor)
            viewportTop = top
            viewportBottom = bottom
            pinView.image = Theme.centerPinImage
            pinView.translatesAutoresizingMaskIntoConstraints = false
            pinView.isUserInteractionEnabled = false
            pinView.isHidden = true
            pinView.isAccessibilityElement = true
            pinView.accessibilityLabel = "终点大头针，拖动地图调整位置"
            pinShadow.translatesAutoresizingMaskIntoConstraints = false
            pinShadow.isUserInteractionEnabled = false
            pinShadow.isHidden = true
            // 杆底的小阴影点 6×3；抬起时更深一点。
            pinShadow.backgroundColor = UIColor.black.withAlphaComponent(0.35)
            pinShadow.layer.cornerRadius = 1.5
            pinShadow.alpha = 0.6
            map.addSubview(pinShadow)
            map.addSubview(pinView)
            NSLayoutConstraint.activate([
                top, bottom,
                viewport.leadingAnchor.constraint(equalTo: map.leadingAnchor),
                viewport.trailingAnchor.constraint(equalTo: map.trailingAnchor),
                pinView.centerXAnchor.constraint(equalTo: viewport.centerXAnchor),
                pinView.bottomAnchor.constraint(equalTo: viewport.centerYAnchor),
                pinShadow.centerXAnchor.constraint(equalTo: viewport.centerXAnchor),
                pinShadow.centerYAnchor.constraint(equalTo: viewport.centerYAnchor),
                pinShadow.widthAnchor.constraint(equalToConstant: 6),
                pinShadow.heightAnchor.constraint(equalToConstant: 3)
            ])
        }

        /// 抬起：大头针上移并在地面留下阴影；落下：临界阻尼弹簧回到原位。减少动态效果时只淡入淡出阴影。
        private func setPinLifted(_ lifted: Bool, animated: Bool) {
            guard lifted != isPinLifted else { return }
            isPinLifted = lifted
            let changes = { [self] in
                pinShadow.alpha = lifted ? 1 : 0.6
                if !reduceMotion {
                    pinView.transform = lifted ? CGAffineTransform(translationX: 0, y: -Self.pinLift) : .identity
                }
            }
            guard animated else { changes(); return }
            if reduceMotion {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
            } else {
                UIView.animate(
                    withDuration: 0.3, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction], animations: changes
                )
            }
        }

        func applyCenterTarget(_ target: Coordinate?, on map: MAMapView) {
            // 离开选点页后清空，回来时同一个目标也会重新生效。
            guard let target else { appliedCenterTarget = nil; return }
            guard target != appliedCenterTarget else { return }
            appliedCenterTarget = target
            let viewport = min(map.bounds.width, map.bounds.height - appliedInsets.top - appliedInsets.bottom)
            let zoom = MapZoom.level(
                forSpanMeters: MapZoom.centerSpanMeters,
                currentZoom: Double(map.zoomLevel),
                currentMetersPerPoint: map.metersPerPointForCurrentZoom,
                viewportPoints: Double(viewport > 0 ? viewport : map.bounds.width)
            )
            map.setZoomLevel(CGFloat(zoom), animated: false)
            map.setCenter(ChinaCoordinates.toGCJ(target).clLocationCoordinate, animated: !reduceMotion)
        }

        func mapView(_ mapView: MAMapView, regionWillChangeAnimated animated: Bool, wasUserAction: Bool) {
            guard showsCenterPin else { return }
            isGestureMove = wasUserAction
            if wasUserAction { dropFeedback.prepare() }
            setPinLifted(true, animated: true)
            onCameraMove?()
        }

        func mapView(_ mapView: MAMapView, regionDidChangeAnimated animated: Bool, wasUserAction: Bool) {
            reportReachTop(on: mapView)
            guard showsCenterPin else { return }
            if isPinLifted, isGestureMove { dropFeedback.impactOccurred() }
            isGestureMove = false
            setPinLifted(false, animated: true)
            let point = CGPoint(x: mapView.bounds.midX, y: (appliedInsets.top + mapView.bounds.height - appliedInsets.bottom) / 2)
            let center = mapView.convert(point, toCoordinateFrom: mapView)
            onCameraIdle?(ChinaCoordinates.toWGS(Coordinate(latitude: center.latitude, longitude: center.longitude)))
        }

        /// Keeps the camera viewport and the map ornaments clear of the floating sheet and cards.
        func applyInsets(top: CGFloat, bottom: CGFloat, on map: MAMapView) {
            let safe = map.safeAreaInsets
            // A full-height sheet would leave no viewport; cap the bottom at 60% of the map.
            let cappedBottom = min(bottom, map.bounds.height * 0.6)
            let insets = UIEdgeInsets(
                top: max(top, safe.top),
                left: 0,
                bottom: max(cappedBottom, safe.bottom),
                right: 0
            )
            guard insets != appliedInsets else { return }
            appliedInsets = insets
            viewportTop?.constant = insets.top
            viewportBottom?.constant = -insets.bottom
            guard map.bounds.height > 0 else { return }
            applyScreenAnchor(on: map)
            map.compassOrigin = CGPoint(x: max(8, map.bounds.width - 48), y: insets.top + 8)
            map.scaleOrigin = CGPoint(x: 12, y: map.bounds.height - insets.bottom - 30)
            map.logoCenter = CGPoint(x: 55, y: map.bounds.height - insets.bottom - 58)
            fitCamera(on: map)
        }

        /// 平常锚在可见区域中心；导航时人下移到屏幕 65%，把前方路线露出来。
        private func applyScreenAnchor(on map: MAMapView) {
            guard map.bounds.height > 0 else { return }
            let insets = appliedInsets
            let anchorY = isFollowing
                ? Self.navigationAnchorFraction
                : (insets.top + map.bounds.height - insets.bottom) / (2 * map.bounds.height)
            map.screenAnchor = CGPoint(x: 0.5, y: anchorY)
        }

        func applyFollow(_ follows: Bool, recenterRequest: Int, on map: MAMapView) {
            let recenter = recenterRequest != lastRecenterRequest
            lastRecenterRequest = recenterRequest
            guard follows != isFollowing || (follows && recenter) else { return }
            isFollowing = follows
            if follows {
                applyScreenAnchor(on: map)
                map.setUserTrackingMode(.followWithHeading, animated: !reduceMotion)
                applyNavigationZoom(on: map)
            } else {
                applyScreenAnchor(on: map)
                map.setUserTrackingMode(.none, animated: false)
                cameraSignature = ""
                fitCamera(on: map)
            }
        }

        /// 导航视野：屏幕宽度约 400 米；人放在屏幕高度 65%（屏幕锚点已按浮层留白算好）。
        private static let navigationWidthMeters: Double = 400
        static let navigationAnchorFraction: CGFloat = 0.65

        func applyNavigationZoom(on map: MAMapView) {
            let width = Double(map.bounds.width)
            guard width > 0, map.metersPerPointForCurrentZoom > 0 else { return }
            let zoom = MapZoom.level(
                forSpanMeters: Self.navigationWidthMeters,
                currentZoom: Double(map.zoomLevel),
                currentMetersPerPoint: map.metersPerPointForCurrentZoom,
                viewportPoints: width
            )
            guard abs(zoom - Double(map.zoomLevel)) > 0.01 else { return }
            map.setZoomLevel(CGFloat(zoom), animated: !reduceMotion)
        }

        private var visibleCoordinates: [Coordinate] = []
        private var lines: [RoutePolyline] = []
        private var reachOverlay: MACircle?

        func render(
            routes: [RouteCandidate],
            selectedRouteID: UUID?,
            origin: Coordinate?,
            destination: Coordinate?,
            reach: ReachCircle?,
            on map: MAMapView
        ) {
            let endpoints = "\(origin?.latitude ?? 0)-\(origin?.longitude ?? 0)-\(destination?.latitude ?? 0)-\(destination?.longitude ?? 0)-\(Int(reach?.radiusMeters ?? 0))"
            let routeIDs = routes.map(\.id.uuidString).joined(separator: ",")
            let nextAnnotationSignature = "\(routeIDs)|\(selectedRouteID?.uuidString ?? "none")|\(endpoints)"
            guard nextAnnotationSignature != annotationSignature else { return }
            annotationSignature = nextAnnotationSignature
            if let annotations = map.annotations { map.removeAnnotations(annotations.filter { !($0 is MAUserLocation) }) }
            map.removeOverlays(lines)
            lines = []
            self.reach = reach
            if let reachOverlay { map.remove(reachOverlay) }
            reachOverlay = nil
            if let reach, let circle = MACircle(center: ChinaCoordinates.toGCJ(reach.center).clLocationCoordinate, radius: reach.radiusMeters) {
                reachOverlay = circle
                map.add(circle)
            }

            var annotations: [any MAAnnotation] = []
            // Alternatives first, so the selected route draws on top.
            let ordered = routes.filter { $0.id != selectedRouteID } + routes.filter { $0.id == selectedRouteID }
            for route in ordered {
                var coordinates = route.coordinates.map { ChinaCoordinates.toGCJ($0).clLocationCoordinate }
                guard let line = RoutePolyline(coordinates: &coordinates, count: UInt(coordinates.count)) else { continue }
                line.routeID = route.id
                line.isSelected = route.id == selectedRouteID || routes.count == 1
                lines.append(line)
            }
            if let origin {
                let point = EndpointAnnotation()
                point.kind = .origin
                point.coordinate = ChinaCoordinates.toGCJ(origin).clLocationCoordinate
                point.title = "起点"
                annotations.append(point)
            }
            if let destination {
                let point = EndpointAnnotation()
                point.kind = .destination
                point.coordinate = ChinaCoordinates.toGCJ(destination).clLocationCoordinate
                point.title = "终点"
                annotations.append(point)
            }
            map.addOverlays(lines)
            map.addAnnotations(annotations)

            // Switching between routes of the same plan keeps the camera still: all routes are already in view.
            visibleCoordinates = routes.isEmpty
                ? [origin, destination].compactMap { $0 } + (reach?.outline(segments: 8) ?? [])
                : routes.flatMap(\.coordinates)
            let nextCameraSignature = "\(routeIDs)|\(endpoints)"
            guard nextCameraSignature != cameraSignature else { return }
            cameraSignature = nextCameraSignature
            fitCamera(on: map)
            reportReachTop(on: map)
        }

        private func fitCamera(on map: MAMapView) {
            guard !isFollowing else { return }
            let visible = visibleCoordinates
            guard visible.count > 1 else {
                if let only = visible.first {
                    map.setCenter(ChinaCoordinates.toGCJ(only).clLocationCoordinate, animated: !reduceMotion)
                    map.setZoomLevel(14, animated: !reduceMotion)
                }
                return
            }
            var points = visible.map { ChinaCoordinates.toGCJ($0).clLocationCoordinate }
            let bounds = MAPolyline(coordinates: &points, count: UInt(points.count)).boundingMapRect
            map.setVisibleMapRect(bounds, edgePadding: UIEdgeInsets(
                top: appliedInsets.top + 40, left: 32,
                bottom: appliedInsets.bottom + 40, right: 32
            ), animated: !reduceMotion)
        }

        func mapView(_ mapView: MAMapView, didChange mode: MAUserTrackingMode, animated: Bool) {
            let following = mode != .none
            guard isFollowing, !following else { return }
            // The user panned away while navigating; let the UI offer a way back.
            onFollowChange?(false)
        }

        func mapView(_ mapView: MAMapView, didSingleTappedAt coordinate: CLLocationCoordinate2D) {
            guard !showsCenterPin else { return }
            let tap = mapView.convert(coordinate, toPointTo: mapView)
            var best: (UUID, CGFloat)?
            for line in lines {
                guard let id = line.routeID, let vertices = line.points else { continue }
                let points = (0..<Int(line.pointCount)).map { index in
                    let coordinate = MACoordinateForMapPoint(vertices[index])
                    return mapView.convert(coordinate, toPointTo: mapView)
                }
                for (a, b) in zip(points, points.dropFirst()) {
                    let dx = b.x - a.x, dy = b.y - a.y
                    let length = dx * dx + dy * dy
                    let t = length > 0 ? min(1, max(0, ((tap.x - a.x) * dx + (tap.y - a.y) * dy) / length)) : 0
                    let distance = hypot(tap.x - a.x - t * dx, tap.y - a.y - t * dy)
                    if distance <= 22, distance < (best?.1 ?? .infinity) { best = (id, distance) }
                }
            }
            if let id = best?.0 { onSelectRoute?(id) }
        }

        func mapView(_ mapView: MAMapView, viewFor annotation: (any MAAnnotation)!) -> MAAnnotationView? {
            guard let endpoint = annotation as? EndpointAnnotation else { return nil }
            let identifier = endpoint.kind.rawValue
            if let reused = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) { return reused }
            let size: CGFloat = 18
            let view = MAAnnotationView(annotation: annotation, reuseIdentifier: identifier)!
            view.frame = CGRect(x: 0, y: 0, width: size, height: size)
            view.layer.cornerRadius = size / 2
            view.layer.borderWidth = 3
            view.layer.borderColor = UIColor.white.cgColor
            view.backgroundColor = endpoint.kind == .origin ? Theme.origin : Theme.accent
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOpacity = 0.25
            view.layer.shadowRadius = 3
            view.layer.shadowOffset = CGSize(width: 0, height: 1)
            view.isAccessibilityElement = true
            view.accessibilityLabel = endpoint.title
            return view
        }

        func mapView(_ mapView: MAMapView, rendererFor overlay: (any MAOverlay)!) -> MAOverlayRenderer? {
            if let circle = overlay as? MACircle {
                let renderer = MACircleRenderer(circle: circle)!
                renderer.fillColor = Theme.accent.withAlphaComponent(0.12)
                renderer.strokeColor = Theme.accent
                renderer.lineWidth = 2
                renderer.lineDashType = kMALineDashTypeSquare
                return renderer
            }
            guard let line = overlay as? RoutePolyline else { return nil }
            let renderer = MAPolylineRenderer(polyline: line)!
            renderer.strokeColor = line.isSelected ? Theme.accent : Theme.alternateRoute.withAlphaComponent(0.85)
            renderer.lineWidth = line.isSelected ? 7 : 5
            return renderer
        }
    }
}

#endif
