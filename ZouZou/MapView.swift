import MapLibre
import SwiftUI
import UIKit

/// 运动设置地图上的浅绿圈：以起点为圆心、这段时间能跑/骑到的距离为半径。
struct ReachCircle: Equatable {
    let center: Coordinate
    let radiusMeters: Double

    /// 圆周上的点（米制近似），用于画圈与镜头取景。
    func outline(segments: Int = 72) -> [Coordinate] {
        (0..<segments).map { center.point(bearingDegrees: Double($0) * 360 / Double(segments), distanceMeters: radiusMeters) }
    }
}

struct RouteMapView: UIViewRepresentable {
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

    static func dismantleUIView(_ map: MLNMapView, coordinator: Coordinator) {
        map.showsUserLocation = false
        map.delegate = nil
    }

    func makeUIView(context: Context) -> MLNMapView {
        let styleURL = URL(string: "https://tiles.openfreemap.org/styles/liberty")
        let map = MLNMapView(frame: .zero, styleURL: styleURL)
        map.delegate = context.coordinator
        map.automaticallyAdjustsContentInset = false
        // 我的位置一律系统蓝；绿色只留给路线和按钮。
        map.tintColor = Theme.origin
        context.coordinator.installPin(on: map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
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

    /// Carries route identity and emphasis through MapLibre's delegate callbacks.
    final class RoutePolyline: MLNPolyline {
        var routeID: UUID?
        var isSelected = false
    }

    final class EndpointAnnotation: MLNPointAnnotation {
        enum Kind: String { case origin, destination }
        var kind: Kind = .origin
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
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
        /// 当前要画的浅绿圈；样式还没加载完时先记下，加载完再画。
        private var reach: ReachCircle?
        private var lastReportedReachTop: CGPoint?
        private static let reachSourceID = "reach-source"
        private static let reachFillID = "reach-fill"
        private static let reachLineID = "reach-line"

        /// 浅绿圈：tintSoft 填充 + 主色 2pt 虚线 [6,6]。用样式图层画，形状标注画不了虚线。
        func applyReach(on map: MLNMapView) {
            guard let style = map.style else { return }
            let outline = reach?.outline() ?? []
            var coordinates = outline.map(\.clLocationCoordinate)
            let shape: MLNShape
            if coordinates.isEmpty {
                shape = MLNShapeCollectionFeature(shapes: [])
            } else {
                shape = MLNPolygonFeature(coordinates: &coordinates, count: UInt(coordinates.count))
            }
            // 主色按当前深浅色解析成固定颜色：动态颜色交给地图图层会被当成灰色。
            let isDark = map.traitCollection.userInterfaceStyle == .dark
            let tint = Theme.accent.resolvedColor(with: map.traitCollection)
            if let source = style.source(withIdentifier: Self.reachSourceID) as? MLNShapeSource {
                source.shape = shape
                (style.layer(withIdentifier: Self.reachFillID) as? MLNFillStyleLayer)?.fillOpacity = NSExpression(forConstantValue: isDark ? 0.18 : 0.12)
                return
            }
            let source = MLNShapeSource(identifier: Self.reachSourceID, shape: shape, options: nil)
            style.addSource(source)
            let fill = MLNFillStyleLayer(identifier: Self.reachFillID, source: source)
            fill.fillColor = NSExpression(forConstantValue: tint)
            fill.fillOpacity = NSExpression(forConstantValue: isDark ? 0.18 : 0.12)
            style.addLayer(fill)
            let line = MLNLineStyleLayer(identifier: Self.reachLineID, source: source)
            line.lineColor = NSExpression(forConstantValue: tint)
            line.lineWidth = NSExpression(forConstantValue: 2)
            // 虚线长度以线宽为单位：线宽 2 时 [3, 3] 即 6pt 实 6pt 空。
            line.lineDashPattern = NSExpression(forConstantValue: [3, 3])
            style.addLayer(line)
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            Self.applyChineseLabels(to: style)
            applyReach(on: mapView)
            reportReachTop(on: mapView)
        }

        /// 底图只留中文地名，去掉公交站和兴趣点图标：路线和大头针不该被淹没。
        /// 备用图层的标注是「拼音 + 中文」两行，这里把文本改成只取中文名。
        static func applyChineseLabels(to style: MLNStyle) {
            let chineseOnly: NSExpression = NSExpression(mglJSONObject: [
                "coalesce", ["get", "name:zh-Hans"], ["get", "name:zh"], ["get", "name:nonlatin"], ["get", "name"]
            ])
            for layer in style.layers {
                guard let symbol = layer as? MLNSymbolStyleLayer else { continue }
                let identifier = symbol.identifier
                if identifier.hasPrefix("poi_") || identifier == "airport" {
                    style.removeLayer(symbol)
                    continue
                }
                // 只有标注名字的图层才动；路口箭头、路牌编号保持原样。
                guard symbol.text != nil else { continue }
                symbol.text = chineseOnly
            }
        }

        /// 把圈顶的屏幕位置告诉界面；不在主线程的视图更新里直接改状态。
        func reportReachTop(on map: MLNMapView) {
            let point = reach.map { reach -> CGPoint in
                let top = reach.center.point(bearingDegrees: 0, distanceMeters: reach.radiusMeters)
                return map.convert(top.clLocationCoordinate, toPointTo: map)
            }
            guard point != lastReportedReachTop else { return }
            lastReportedReachTop = point
            let callback = onReachTopChange
            DispatchQueue.main.async { callback?(point) }
        }

        func mapViewRegionIsChanging(_ mapView: MLNMapView) {
            reportReachTop(on: mapView)
        }

        func installPin(on map: MLNMapView) {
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

        func applyCenterTarget(_ target: Coordinate?, on map: MLNMapView) {
            // 离开选点页后清空，回来时同一个目标也会重新生效。
            guard let target else { appliedCenterTarget = nil; return }
            guard target != appliedCenterTarget else { return }
            appliedCenterTarget = target
            let viewport = min(map.bounds.width, map.bounds.height - appliedInsets.top - appliedInsets.bottom)
            let zoom = MapZoom.level(
                forSpanMeters: MapZoom.centerSpanMeters,
                currentZoom: map.zoomLevel,
                currentMetersPerPoint: map.metersPerPoint(atLatitude: target.latitude),
                viewportPoints: Double(viewport > 0 ? viewport : map.bounds.width)
            )
            map.setCenter(target.clLocationCoordinate, zoomLevel: zoom, animated: !reduceMotion)
        }

        func mapView(_ mapView: MLNMapView, regionWillChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            guard showsCenterPin else { return }
            let gestures: MLNCameraChangeReason = [.gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut, .gestureOneFingerZoom, .gestureTilt]
            isGestureMove = !reason.intersection(gestures).isEmpty
            if isGestureMove { dropFeedback.prepare() }
            setPinLifted(true, animated: true)
            onCameraMove?()
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason, animated: Bool) {
            reportReachTop(on: mapView)
            guard showsCenterPin else { return }
            if isPinLifted, isGestureMove { dropFeedback.impactOccurred() }
            isGestureMove = false
            setPinLifted(false, animated: true)
            let center = mapView.centerCoordinate
            onCameraIdle?(Coordinate(latitude: center.latitude, longitude: center.longitude))
        }

        /// Keeps the camera viewport and the map ornaments clear of the floating sheet and cards.
        func applyInsets(top: CGFloat, bottom: CGFloat, on map: MLNMapView) {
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
            map.setContentInset(insets, animated: false, completionHandler: nil)
            // MapLibre lays out the logo, attribution and compass inside the content inset, so they ride above the sheet.
        }

        func applyFollow(_ follows: Bool, recenterRequest: Int, on map: MLNMapView) {
            let recenter = recenterRequest != lastRecenterRequest
            lastRecenterRequest = recenterRequest
            guard follows != isFollowing || (follows && recenter) else { return }
            isFollowing = follows
            if follows {
                map.setUserTrackingMode(.followWithCourse, animated: !reduceMotion, completionHandler: nil)
                applyNavigationZoom(on: map)
            } else {
                map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
                cameraSignature = ""
                fitCamera(on: map)
            }
        }

        /// 导航视野：屏幕宽度约 400 米，人放在屏幕高度 65% 处，前方路线留在转向卡下方。
        private static let navigationWidthMeters: Double = 400
        static let navigationAnchorFraction: CGFloat = 0.65

        func applyNavigationZoom(on map: MLNMapView) {
            let width = Double(map.bounds.width)
            guard width > 0 else { return }
            let metersPerPoint = map.metersPerPoint(atLatitude: map.centerCoordinate.latitude)
            let zoom = MapZoom.level(
                forSpanMeters: Self.navigationWidthMeters,
                currentZoom: map.zoomLevel,
                currentMetersPerPoint: metersPerPoint,
                viewportPoints: width
            )
            guard abs(zoom - map.zoomLevel) > 0.01 else { return }
            map.setZoomLevel(zoom, animated: !reduceMotion)
        }

        func mapViewUserLocationAnchorPoint(_ mapView: MLNMapView) -> CGPoint {
            CGPoint(x: mapView.bounds.midX, y: mapView.bounds.height * Self.navigationAnchorFraction)
        }

        private var visibleCoordinates: [Coordinate] = []

        func render(
            routes: [RouteCandidate],
            selectedRouteID: UUID?,
            origin: Coordinate?,
            destination: Coordinate?,
            reach: ReachCircle?,
            on map: MLNMapView
        ) {
            let endpoints = "\(origin?.latitude ?? 0)-\(origin?.longitude ?? 0)-\(destination?.latitude ?? 0)-\(destination?.longitude ?? 0)-\(Int(reach?.radiusMeters ?? 0))"
            let routeIDs = routes.map(\.id.uuidString).joined(separator: ",")
            let nextAnnotationSignature = "\(routeIDs)|\(selectedRouteID?.uuidString ?? "none")|\(endpoints)"
            guard nextAnnotationSignature != annotationSignature else { return }
            annotationSignature = nextAnnotationSignature
            if let annotations = map.annotations { map.removeAnnotations(annotations) }

            var annotations: [MLNAnnotation] = []
            let reachOutline = reach?.outline() ?? []
            self.reach = reach
            applyReach(on: map)
            // Alternatives first, so the selected route draws on top.
            let ordered = routes.filter { $0.id != selectedRouteID } + routes.filter { $0.id == selectedRouteID }
            for route in ordered {
                var coordinates = route.coordinates.map(\.clLocationCoordinate)
                let line = RoutePolyline(coordinates: &coordinates, count: UInt(coordinates.count))
                line.routeID = route.id
                line.isSelected = route.id == selectedRouteID || routes.count == 1
                annotations.append(line)
            }
            if let origin {
                let point = EndpointAnnotation()
                point.kind = .origin
                point.coordinate = origin.clLocationCoordinate
                point.title = "起点"
                annotations.append(point)
            }
            if let destination {
                let point = EndpointAnnotation()
                point.kind = .destination
                point.coordinate = destination.clLocationCoordinate
                point.title = "终点"
                annotations.append(point)
            }
            map.addAnnotations(annotations)

            // Switching between routes of the same plan keeps the camera still: all routes are already in view.
            visibleCoordinates = routes.isEmpty
                ? [origin, destination].compactMap { $0 } + reachOutline
                : routes.flatMap(\.coordinates)
            let nextCameraSignature = "\(routeIDs)|\(endpoints)"
            guard nextCameraSignature != cameraSignature else { return }
            // 只有圈的半径变了（拨转盘、换配速）：镜头 0.18 秒跟上，不再等面板动画。
            let isReachOnlyChange = reach != nil && routes.isEmpty && cameraSignature.hasPrefix("|")
                && cameraSignature.split(separator: "-").dropLast().joined(separator: "-")
                    == nextCameraSignature.split(separator: "-").dropLast().joined(separator: "-")
            cameraSignature = nextCameraSignature
            fitCamera(on: map, quick: isReachOnlyChange)
            reportReachTop(on: map)
            // 面板升起的动画过程中地图尺寸和留白还在变：稍后再取一次景。
            guard !isReachOnlyChange else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak map] in
                guard let self, let map, self.cameraSignature == nextCameraSignature else { return }
                self.fitCamera(on: map)
            }
        }

        /// quick：浅绿圈随时长、配速变化时，镜头 0.18 秒 easeOut 跟上。
        private func fitCamera(on map: MLNMapView, quick: Bool = false) {
            guard !isFollowing else { return }
            let visible = visibleCoordinates
            guard visible.count > 1 else {
                if let only = visible.first {
                    map.setCenter(only.clLocationCoordinate, zoomLevel: 14, animated: !reduceMotion)
                }
                return
            }
            let bounds = MLNCoordinateBounds(
                sw: CLLocationCoordinate2D(
                    latitude: visible.map(\.latitude).min()!,
                    longitude: visible.map(\.longitude).min()!
                ),
                ne: CLLocationCoordinate2D(
                    latitude: visible.map(\.latitude).max()!,
                    longitude: visible.map(\.longitude).max()!
                )
            )
            // Content insets already exclude the floating UI; this is breathing room around the route.
            if quick, !reduceMotion {
                let camera = map.cameraThatFitsCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 40, left: 32, bottom: 40, right: 32))
                map.setCamera(camera, withDuration: 0.18, animationTimingFunction: CAMediaTimingFunction(name: .easeOut))
                return
            }
            map.setVisibleCoordinateBounds(
                bounds,
                edgePadding: UIEdgeInsets(top: 40, left: 32, bottom: 40, right: 32),
                animated: !reduceMotion,
                completionHandler: nil
            )
        }

        func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
            let following = mode != .none
            guard isFollowing, !following else { return }
            // The user panned away while navigating; let the UI offer a way back.
            onFollowChange?(false)
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            guard !showsCenterPin,
                  let line = annotation as? RoutePolyline,
                  let id = line.routeID,
                  !line.isSelected else { return }
            onSelectRoute?(id)
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            guard let endpoint = annotation as? EndpointAnnotation else { return nil }
            let identifier = endpoint.kind.rawValue
            if let reused = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) { return reused }
            let size: CGFloat = 18
            let view = MLNAnnotationView(reuseIdentifier: identifier)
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

        func mapView(_ mapView: MLNMapView, strokeColorForShapeAnnotation annotation: MLNShape) -> UIColor {
            return (annotation as? RoutePolyline)?.isSelected == false ? Theme.alternateRoute : Theme.accent
        }

        /// 备选路线 altRoute 不透明度 0.85，选中路线不透明。
        func mapView(_ mapView: MLNMapView, alphaForShapeAnnotation annotation: MLNShape) -> CGFloat {
            (annotation as? RoutePolyline)?.isSelected == false ? 0.85 : 1
        }

        /// 选中线宽 7，其余 5。
        func mapView(_ mapView: MLNMapView, lineWidthForPolylineAnnotation annotation: MLNPolyline) -> CGFloat {
            (annotation as? RoutePolyline)?.isSelected == false ? 5 : 7
        }
    }
}
