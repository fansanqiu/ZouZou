import MapKit
import Testing
@testable import ZouZou

@MainActor
struct RouteMapDrawingTests {
    @Test func tappingAnAlternateRouteReturnsItsID() {
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let drawing = RouteMapDrawing()
        let origin = Coordinate(latitude: 31.232, longitude: 121.471)
        let destination = Coordinate(latitude: 31.237, longitude: 121.478)
        let bend = Coordinate(latitude: 31.232, longitude: 121.478)
        let first = RouteCandidate(distanceMeters: 850, durationSeconds: 600, coordinates: [origin, destination])
        let second = RouteCandidate(distanceMeters: 1_200, durationSeconds: 900, coordinates: [origin, bend, destination])
        map.setRegion(MKCoordinateRegion(center: MapKitCoordinates.toMap(bend),
                                         span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)),
                      animated: false)
        _ = drawing.update(routes: [first, second], selectedRouteID: first.id, origin: origin,
                           destination: destination, destinationPin: nil, on: map)

        let a = map.convert(MapKitCoordinates.toMap(origin), toPointTo: map)
        let b = map.convert(MapKitCoordinates.toMap(bend), toPointTo: map)
        let alternateTap = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        #expect(drawing.routeID(at: alternateTap, on: map) == second.id)
    }

    @Test func routeAndDestinationDrawingFollowMapMode() throws {
        let map = RouteMapView.LayoutMap(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = RouteMapView.Coordinator()
        coordinator.install(on: map)
        map.delegate = coordinator
        defer { RouteMapView.dismantleUIView(map, coordinator: coordinator) }

        let origin = Coordinate(latitude: 31.232, longitude: 121.471)
        let destination = Coordinate(latitude: 31.237, longitude: 121.478)
        let bend = Coordinate(latitude: 31.232, longitude: 121.478)
        let first = RouteCandidate(distanceMeters: 850, durationSeconds: 600, coordinates: [origin, destination])
        let second = RouteCandidate(distanceMeters: 1_200, durationSeconds: 900, coordinates: [origin, bend, destination])

        func update(picking: Bool = false, pin: Bool = false, routes: [RouteCandidate] = [],
                    selected: UUID? = nil, navigating: Bool = false, language: AppLanguage = .simplifiedChinese) {
            coordinator.update(RouteMapView(
                routes: routes, selectedRouteID: selected,
                origin: picking ? nil : origin, destination: picking ? nil : destination,
                destinationPin: pin ? destination : nil, showsUserLocation: false,
                showsCenterPin: picking, centerPinAccessibilityName: picking ? "人民广场" : nil,
                centerTarget: picking ? PickerCameraTarget(coordinate: destination) : nil, language: language, followsUser: navigating,
                navigationCamera: .overview, navigationOverviewBox: nil,
                plannerPage: pin ? .settings : .home, isWideLayout: false,
                plannerSheetHeight: 0, plannerMapInteractive: !navigating,
                navigationObscuredTop: 0, navigationObscuredBottom: 0, reduceMotion: true,
                onUserCameraGesture: {}, onCameraMove: {}, onCameraIdle: { _ in },
                onSelectRoute: { _ in }, onNavigationGesture: { _ in }
            ), on: map)
        }

        func destinationViews() throws -> [MKAnnotationView] {
            try map.annotations.filter { !($0 is MKUserLocation) }.map { annotation in
                try #require(coordinator.mapView(map, viewFor: annotation))
            }
        }

        func routeStrokes() throws -> [MKPolylineRenderer] {
            try map.overlays(in: .aboveRoads).map { overlay in
                try #require(coordinator.mapView(map, rendererFor: overlay) as? MKPolylineRenderer)
            }
        }

        update(picking: true)
        #expect(map.subviews.contains { !$0.isHidden && $0.accessibilityLabel == "地图，针在人民广场" })
        #expect(try destinationViews().isEmpty)
        #expect(map.overlays.isEmpty)

        update(picking: true, language: .english)
        #expect(map.subviews.contains { !$0.isHidden && $0.accessibilityLabel == "Map, pin at 人民广场" })

        update(pin: true)
        let markers = try destinationViews()
        let pin = try #require(markers.first { $0.image != nil })
        let dot = try #require(markers.first { $0.image == nil })
        let pinPoint = try #require(pin.annotation).coordinate
        let dotPoint = try #require(dot.annotation).coordinate
        #expect(pinPoint.latitude == dotPoint.latitude && pinPoint.longitude == dotPoint.longitude)
        #expect(pin.isAccessibilityElement && pin.accessibilityLabel == "终点")
        #expect(dot.bounds.width == 6 && !dot.isAccessibilityElement)

        update(pin: true, language: .english)
        let localizedPin = try #require(try destinationViews().first { $0.image != nil })
        #expect(localizedPin.annotation === pin.annotation)
        #expect(localizedPin.accessibilityLabel == "Destination")

        let borderDelta = NavigationRouteWidth.borderStrokePerSide * 2

        update(routes: [first, second], selected: first.id)
        let preview = try routeStrokes()
        // 未选中路线 5pt；选中路线由描边和主线两层组成，宽度随地图比例尺在导航/总览区间内缩放。
        #expect(preview.count == 3)
        #expect(preview[0].lineWidth == 5)
        #expect(abs(preview[1].lineWidth - preview[2].lineWidth - borderDelta) < 0.001)
        #expect(preview[2].lineWidth >= NavigationRouteWidth.overviewFill)
        #expect(preview[2].lineWidth <= NavigationRouteWidth.navigationFill)
        #expect(preview.map(\.polyline.pointCount) == [3, 2, 2])
        let previewMarkers = try destinationViews()
        #expect(previewMarkers.count == 1)
        #expect(previewMarkers.first?.isAccessibilityElement == true)

        update(routes: [first, second], selected: second.id)
        let reselected = try routeStrokes()
        #expect(reselected.count == 3)
        #expect(reselected[0].lineWidth == 5)
        #expect(abs(reselected[1].lineWidth - reselected[2].lineWidth - borderDelta) < 0.001)
        #expect(reselected[2].lineWidth >= NavigationRouteWidth.overviewFill)
        #expect(reselected[2].lineWidth <= NavigationRouteWidth.navigationFill)
        #expect(reselected.map(\.polyline.pointCount) == [2, 3, 3])

        update(routes: [second], selected: second.id, navigating: true)
        let navigation = try routeStrokes()
        // 导航时保留已走、描边、主线三层：已走最细，描边比主线每侧宽 2pt。
        #expect(navigation.count == 3)
        #expect(navigation[0].lineWidth >= NavigationRouteWidth.overviewPassed)
        #expect(navigation[0].lineWidth <= NavigationRouteWidth.navigationPassed)
        #expect(navigation[2].lineWidth >= NavigationRouteWidth.overviewFill)
        #expect(navigation[2].lineWidth <= NavigationRouteWidth.navigationFill)
        #expect(navigation[0].lineWidth < navigation[2].lineWidth)
        #expect(abs(navigation[1].lineWidth - navigation[2].lineWidth - borderDelta) < 0.001)
        let navigationMarkers = try destinationViews()
        #expect(navigationMarkers.count == 1)
        let destinationDot = try #require(navigationMarkers.first)
        #expect(destinationDot.image == nil && destinationDot.isAccessibilityElement && destinationDot.accessibilityLabel == "终点")
        let route = try #require(navigation.first?.polyline)
        let destinationPoint = MKMapPoint(try #require(destinationDot.annotation).coordinate)
        #expect(route.points()[route.pointCount - 1].distance(to: destinationPoint) < 0.01)

        update(picking: true)
        #expect(map.overlays.isEmpty)
        #expect(try destinationViews().isEmpty)
        #expect(map.subviews.contains { !$0.isHidden && $0.accessibilityLabel == "地图，针在人民广场" })
    }
}
