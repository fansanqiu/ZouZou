import MapKit
import UIKit

@MainActor
final class RouteMapDrawing {
    private var lines: [RouteLine] = []
    private var borderLines: [RouteBorderLine] = []
    private var endpoints: [Endpoint] = []
    private var destinationPin: DestinationPin?
    private var lastSelection: UUID?
    private var language: AppLanguage = .simplifiedChinese
    private(set) var geometry: PlannerMapPreviewFitKey.Geometry?
    private(set) var fitPoints: [Coordinate] = []

    private var destinationTitle: String {
        language.string("map.destination", defaultValue: "终点", table: "Planning")
    }

    func updateAccessibility(language: AppLanguage, on map: MKMapView) {
        guard self.language != language else { return }
        self.language = language
        for annotation in endpoints {
            annotation.title = destinationTitle
            if let view = map.view(for: annotation) { labelDestination(view) }
        }
        if let destinationPin, let view = map.view(for: destinationPin) { labelDestination(view) }
    }

    private func labelDestination(_ view: MKAnnotationView) {
        view.accessibilityLabel = destinationTitle
        view.accessibilityLanguage = language.rawValue
    }

    func update(routes: [RouteCandidate], selectedRouteID: UUID?, origin: Coordinate?, destination: Coordinate?,
                destinationPin: Coordinate?, on map: MKMapView) -> Bool {
        let geometryChanged = updateRoutes(routes, selectedRouteID: selectedRouteID, origin: origin, destination: destination, on: map)
        updateDestinationPin(destinationPin, on: map)
        return geometryChanged
    }

    private func updateRoutes(_ routes: [RouteCandidate], selectedRouteID: UUID?, origin: Coordinate?,
                              destination: Coordinate?, on map: MKMapView) -> Bool {
        let geometry = PlannerMapPreviewFitKey.Geometry(routes: routes.map(\.id), origin: origin, destination: destination)
        let changed = geometry != self.geometry
        guard changed || lastSelection != selectedRouteID else { return false }
        self.geometry = geometry
        lastSelection = selectedRouteID
        map.removeOverlays(borderLines)
        map.removeOverlays(lines)
        borderLines = []
        var orderedOverlays: [MKOverlay] = []
        lines = (routes.filter { $0.id != selectedRouteID } + routes.filter { $0.id == selectedRouteID }).compactMap { route in
            let points = route.coordinates.map(MapKitCoordinates.toMap)
            guard points.count >= 2 else { return nil }
            let highlighted = route.id == selectedRouteID || routes.count == 1
            if highlighted {
                let border = RouteBorderLine(coordinates: points, count: points.count)
                borderLines.append(border)
                orderedOverlays.append(border)
            }
            let line = RouteLine(coordinates: points, count: points.count)
            line.routeID = route.id
            line.highlighted = highlighted
            orderedOverlays.append(line)
            return line
        }
        map.addOverlays(orderedOverlays, level: .aboveRoads)
        if changed {
            map.removeAnnotations(endpoints)
            endpoints = [destination].compactMap { coordinate in
                guard let coordinate else { return nil }
                let annotation = Endpoint()
                annotation.coordinate = MapKitCoordinates.toMap(coordinate)
                annotation.title = destinationTitle
                return annotation
            }
            map.addAnnotations(endpoints)
            fitPoints = routes.flatMap(\.coordinates) + [origin, destination].compactMap { $0 }
        }
        return changed
    }

    func updateDestinationPin(_ coordinate: Coordinate?, on map: MKMapView) {
        let point = coordinate.map(MapKitCoordinates.toMap)
        if let current = destinationPin {
            if let point, current.coordinate.latitude == point.latitude,
               current.coordinate.longitude == point.longitude { return }
            map.removeAnnotation(current)
            destinationPin = nil
        }
        if let point {
            let annotation = DestinationPin()
            annotation.coordinate = point
            map.addAnnotation(annotation)
            destinationPin = annotation
        }
        // 有图钉时由它承担「终点」旁白，脚下的 6pt 落点让出，避免同一处读两遍。
        for endpoint in endpoints {
            map.view(for: endpoint)?.isAccessibilityElement = point == nil
        }
    }

    func routeID(at tap: CGPoint, on map: MKMapView) -> UUID? {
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
        return best?.0
    }

    func view(for annotation: any MKAnnotation, on map: MKMapView) -> MKAnnotationView? {
        if annotation is DestinationPin {
            let identifier = "destination-pin"
            let view = map.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.image = Theme.centerPinImage
            // The stem's foot sits on the destination, above the 6pt destination dot.
            view.centerOffset = CGPoint(x: 0, y: -Theme.centerPinImage.size.height / 2)
            view.zPriority = .max
            view.displayPriority = .required
            view.isAccessibilityElement = true
            labelDestination(view)
            return view
        }
        guard let endpoint = annotation as? Endpoint else { return nil }
        let identifier = "destination"
        let view = map.dequeueReusableAnnotationView(withIdentifier: identifier)
            ?? MKAnnotationView(annotation: endpoint, reuseIdentifier: identifier)
        view.annotation = endpoint
        let dot = EndpointDotStyle.self
        view.frame.size = CGSize(width: dot.diameter, height: dot.diameter)
        view.layer.cornerRadius = dot.cornerRadius(for: dot.diameter)
        view.layer.borderWidth = dot.destinationBorder
        view.layer.borderColor = UIColor.white.cgColor
        view.backgroundColor = Theme.accent
        view.layer.shadowColor = dot.destinationHasShadow ? UIColor.black.cgColor : nil
        view.layer.shadowOpacity = dot.destinationHasShadow ? Float(dot.shadowOpacity) : 0
        view.layer.shadowRadius = dot.shadowRadius
        view.layer.shadowOffset = CGSize(width: 0, height: dot.shadowOffsetY)
        // 终点圆点置于当前位置蓝点之下，绕圈起点/终点重合时不遮挡蓝点。
        view.zPriority = .min
        view.isAccessibilityElement = destinationPin == nil
        labelDestination(view)
        return view
    }

    func renderer(for overlay: any MKOverlay) -> MKOverlayRenderer {
        if let border = overlay as? RouteBorderLine {
            let renderer = MKPolylineRenderer(polyline: border)
            // 描边颜色 #349DFE
            renderer.strokeColor = UIColor(red: 0x34 / 255.0, green: 0x9D / 255.0, blue: 0xFE / 255.0, alpha: 1.0)
            // 12pt 主线 + 两侧各 1pt 描边
            renderer.lineWidth = 14
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
        guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.highlighted ? Theme.accent : Theme.alternateRoute.withAlphaComponent(0.85)
        renderer.lineWidth = line.highlighted ? 12 : 5
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }

    private final class RouteLine: MKPolyline {
        var routeID: UUID?
        var highlighted = false
    }

    private final class RouteBorderLine: MKPolyline {}

    private final class Endpoint: MKPointAnnotation {}

    private final class DestinationPin: MKPointAnnotation {}
}
