import MapLibre
import SwiftUI
import UIKit

struct RouteMapView: UIViewRepresentable {
    let route: RouteCandidate?
    let origin: Coordinate?
    let destination: Coordinate?
    let isSelectingCoordinate: Bool
    let onSelectCoordinate: (Coordinate) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MLNMapView {
        let styleURL = URL(string: "https://tiles.openfreemap.org/styles/liberty")
        let map = MLNMapView(frame: .zero, styleURL: styleURL)
        map.delegate = context.coordinator
        map.showsUserLocation = true
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.didTapMap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.isSelectingCoordinate = isSelectingCoordinate
        context.coordinator.onSelectCoordinate = onSelectCoordinate
        context.coordinator.render(route: route, origin: origin, destination: destination, on: map)
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate, UIGestureRecognizerDelegate {
        private var signature = ""
        var isSelectingCoordinate = false
        var onSelectCoordinate: ((Coordinate) -> Void)?

        @objc func didTapMap(_ recognizer: UITapGestureRecognizer) {
            guard isSelectingCoordinate, recognizer.state == .ended,
                  let map = recognizer.view as? MLNMapView else { return }
            let value = map.convert(recognizer.location(in: map), toCoordinateFrom: map)
            onSelectCoordinate?(Coordinate(latitude: value.latitude, longitude: value.longitude))
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        func render(route: RouteCandidate?, origin: Coordinate?, destination: Coordinate?, on map: MLNMapView) {
            let nextSignature = "\(route?.id.uuidString ?? "none")-\(origin?.latitude ?? 0)-\(origin?.longitude ?? 0)-\(destination?.latitude ?? 0)-\(destination?.longitude ?? 0)"
            guard nextSignature != signature else { return }
            signature = nextSignature
            if let annotations = map.annotations { map.removeAnnotations(annotations) }

            var annotations: [MLNAnnotation] = []
            if let origin {
                let point = MLNPointAnnotation()
                point.coordinate = origin.clLocationCoordinate
                point.title = "起点"
                annotations.append(point)
            }
            if let destination {
                let point = MLNPointAnnotation()
                point.coordinate = destination.clLocationCoordinate
                point.title = "终点"
                annotations.append(point)
            }
            if let route {
                var coordinates = route.coordinates.map(\.clLocationCoordinate)
                annotations.append(MLNPolyline(coordinates: &coordinates, count: UInt(coordinates.count)))
            }
            map.addAnnotations(annotations)

            let visible = route?.coordinates ?? [origin, destination].compactMap { $0 }
            guard visible.count > 1 else {
                if let origin { map.setCenter(origin.clLocationCoordinate, zoomLevel: 14, animated: true) }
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
            map.setVisibleCoordinateBounds(
                bounds,
                edgePadding: UIEdgeInsets(top: 70, left: 40, bottom: 70, right: 40),
                animated: true,
                completionHandler: nil
            )
        }

        func mapView(_ mapView: MLNMapView, strokeColorForShapeAnnotation annotation: MLNShape) -> UIColor {
            UIColor.systemBlue
        }

        func mapView(_ mapView: MLNMapView, lineWidthForPolylineAnnotation annotation: MLNPolyline) -> CGFloat {
            5
        }
    }
}
