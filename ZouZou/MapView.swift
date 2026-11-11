import MapLibre
import SwiftUI
import UIKit

struct RouteMapView: UIViewRepresentable {
    let routes: [RouteCandidate]
    let selectedRouteID: UUID?
    let origin: Coordinate?
    let destination: Coordinate?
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
        map.showsUserLocation = true
        map.automaticallyAdjustsContentInset = false
        context.coordinator.installPin(on: map)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.showsCenterPin = showsCenterPin
        coordinator.onCameraMove = onCameraMove
        coordinator.onCameraIdle = onCameraIdle
        coordinator.onSelectRoute = onSelectRoute
        coordinator.onFollowChange = onFollowChange
        coordinator.reduceMotion = reduceMotion
        coordinator.applyInsets(top: obscuredTop, bottom: obscuredBottom, on: map)
        coordinator.render(
            routes: routes,
            selectedRouteID: selectedRouteID,
            origin: origin,
            destination: destination,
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

        func installPin(on map: MLNMapView) {
            map.addLayoutGuide(viewport)
            let top = viewport.topAnchor.constraint(equalTo: map.topAnchor)
            let bottom = viewport.bottomAnchor.constraint(equalTo: map.bottomAnchor)
            viewportTop = top
            viewportBottom = bottom
            let config = UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold)
            pinView.image = UIImage(systemName: "mappin", withConfiguration: config)?
                .withTintColor(.systemRed, renderingMode: .alwaysOriginal)
            pinView.translatesAutoresizingMaskIntoConstraints = false
            pinView.isUserInteractionEnabled = false
            pinView.isHidden = true
            pinView.isAccessibilityElement = true
            pinView.accessibilityLabel = "终点大头针，拖动地图调整位置"
            pinShadow.translatesAutoresizingMaskIntoConstraints = false
            pinShadow.isUserInteractionEnabled = false
            pinShadow.isHidden = true
            pinShadow.backgroundColor = UIColor.black.withAlphaComponent(0.3)
            pinShadow.layer.cornerRadius = 3
            pinShadow.alpha = 0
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
                pinShadow.widthAnchor.constraint(equalToConstant: 14),
                pinShadow.heightAnchor.constraint(equalToConstant: 6)
            ])
        }

        /// 抬起：大头针上移并在地面留下阴影；落下：临界阻尼弹簧回到原位。减少动态效果时只淡入淡出阴影。
        private func setPinLifted(_ lifted: Bool, animated: Bool) {
            guard lifted != isPinLifted else { return }
            isPinLifted = lifted
            let changes = { [self] in
                pinShadow.alpha = lifted ? 1 : 0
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
            map.setCenter(target.clLocationCoordinate, zoomLevel: max(map.zoomLevel, 16), animated: !reduceMotion)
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
            } else {
                map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
                cameraSignature = ""
                fitCamera(on: map)
            }
        }

        private var visibleCoordinates: [Coordinate] = []

        func render(
            routes: [RouteCandidate],
            selectedRouteID: UUID?,
            origin: Coordinate?,
            destination: Coordinate?,
            on map: MLNMapView
        ) {
            let endpoints = "\(origin?.latitude ?? 0)-\(origin?.longitude ?? 0)-\(destination?.latitude ?? 0)-\(destination?.longitude ?? 0)"
            let routeIDs = routes.map(\.id.uuidString).joined(separator: ",")
            let nextAnnotationSignature = "\(routeIDs)|\(selectedRouteID?.uuidString ?? "none")|\(endpoints)"
            guard nextAnnotationSignature != annotationSignature else { return }
            annotationSignature = nextAnnotationSignature
            if let annotations = map.annotations { map.removeAnnotations(annotations) }

            var annotations: [MLNAnnotation] = []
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
                ? [origin, destination].compactMap { $0 }
                : routes.flatMap(\.coordinates)
            let nextCameraSignature = "\(routeIDs)|\(endpoints)"
            guard nextCameraSignature != cameraSignature else { return }
            cameraSignature = nextCameraSignature
            fitCamera(on: map)
        }

        private func fitCamera(on map: MLNMapView) {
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
            view.backgroundColor = endpoint.kind == .origin ? .systemGreen : .systemRed
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOpacity = 0.25
            view.layer.shadowRadius = 3
            view.layer.shadowOffset = CGSize(width: 0, height: 1)
            view.isAccessibilityElement = true
            view.accessibilityLabel = endpoint.title
            return view
        }

        func mapView(_ mapView: MLNMapView, strokeColorForShapeAnnotation annotation: MLNShape) -> UIColor {
            UIColor.systemBlue
        }

        func mapView(_ mapView: MLNMapView, alphaForShapeAnnotation annotation: MLNShape) -> CGFloat {
            (annotation as? RoutePolyline)?.isSelected == false ? 0.4 : 1
        }

        func mapView(_ mapView: MLNMapView, lineWidthForPolylineAnnotation annotation: MLNPolyline) -> CGFloat {
            (annotation as? RoutePolyline)?.isSelected == false ? 4 : 6
        }
    }
}
