import SwiftUI
import MapKit

/// 过场波浪要卷走的旧屏内容：点「开始」那一刻地图的静态副本——相机、候选路线、起终点与终点针。
/// 只画不交互：不响应手势、不跟定位、不显示指北针与比例尺，波浪盖满后随旧屏一起消散。
struct WaveContentMap: UIViewRepresentable {
    var camera: MKMapCamera?
    var routes: [RouteCandidate]
    var selectedRouteID: UUID?
    var origin: Coordinate?
    var destination: Coordinate?
    var destinationPin: Coordinate?
    /// 相机缺失时（理论上到不了）用主地图最后停下的中心兜底。
    var centerFallback: Coordinate?

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        let config = MKStandardMapConfiguration(elevationStyle: .flat)
        map.preferredConfiguration = config
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsScale = false
        map.showsUserLocation = false
        map.isUserInteractionEnabled = false
        map.delegate = context.coordinator
        apply(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.routes = routes
        context.coordinator.selectedRouteID = selectedRouteID
        apply(map)
    }

    private func apply(_ map: MKMapView) {
        if let camera {
            let copy = camera.copy() as? MKMapCamera
            copy?.pitch = 0
            map.camera = copy ?? camera
        } else if let centerFallback {
            let center = MapKitCoordinates.toMap(centerFallback)
            map.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: 2000, longitudinalMeters: 2000),
                          animated: false)
        }
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        for route in routes where route.coordinates.count > 1 {
            let points = route.coordinates.map(MapKitCoordinates.toMap)
            let line = RouteLine(coordinates: points, count: points.count)
            line.routeID = route.id
            line.highlighted = route.id == selectedRouteID
            map.addOverlay(line)
        }
        if let origin {
            let annotation = Endpoint()
            annotation.coordinate = MapKitCoordinates.toMap(origin)
            annotation.title = "起点"
            annotation.isOrigin = true
            map.addAnnotation(annotation)
        }
        if let destination {
            let annotation = Endpoint()
            annotation.coordinate = MapKitCoordinates.toMap(destination)
            annotation.title = "终点"
            annotation.isOrigin = false
            map.addAnnotation(annotation)
        }
        if let destinationPin {
            let annotation = DestinationPin()
            annotation.coordinate = MapKitCoordinates.toMap(destinationPin)
            map.addAnnotation(annotation)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var routes: [RouteCandidate] = []
        var selectedRouteID: UUID?

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = line.highlighted ? Theme.accent : Theme.alternateRoute.withAlphaComponent(0.85)
            renderer.lineWidth = line.highlighted ? 7 : 5
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if annotation is DestinationPin {
                let identifier = "wave-destination-pin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                view.annotation = annotation
                view.image = Theme.centerPinImage
                view.centerOffset = CGPoint(x: 0, y: -Theme.centerPinImage.size.height / 2)
                view.zPriority = .max
                view.displayPriority = .required
                return view
            }
            guard let endpoint = annotation as? Endpoint else { return nil }
            let identifier = endpoint.isOrigin ? "wave-origin" : "wave-destination"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: endpoint, reuseIdentifier: identifier)
            view.annotation = endpoint
            view.frame.size = CGSize(width: EndpointDotStyle.diameter, height: EndpointDotStyle.diameter)
            view.layer.cornerRadius = EndpointDotStyle.cornerRadius(for: EndpointDotStyle.diameter)
            view.layer.borderWidth = endpoint.isOrigin ? EndpointDotStyle.originBorder : EndpointDotStyle.destinationBorder
            view.layer.borderColor = UIColor.white.cgColor
            view.backgroundColor = endpoint.isOrigin ? Theme.origin : Theme.accent
            let hasShadow = endpoint.isOrigin ? EndpointDotStyle.originHasShadow : EndpointDotStyle.destinationHasShadow
            view.layer.shadowColor = hasShadow ? UIColor.black.cgColor : nil
            view.layer.shadowOpacity = hasShadow ? Float(EndpointDotStyle.shadowOpacity) : 0
            view.layer.shadowRadius = EndpointDotStyle.shadowRadius
            view.layer.shadowOffset = CGSize(width: 0, height: EndpointDotStyle.shadowOffsetY)
            view.isAccessibilityElement = false
            return view
        }
    }
}

/// 复刻 RouteMapView 的路线与端点：波浪卷走的旧屏和用户刚看到的地图同一套视觉。
private typealias RouteLine = RouteMapView.RouteLine
private typealias Endpoint = RouteMapView.Endpoint
private typealias DestinationPin = RouteMapView.DestinationPin