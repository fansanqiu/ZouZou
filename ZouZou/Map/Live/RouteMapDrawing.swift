import MapKit
import UIKit

/// 导航路线随地图比例尺平滑缩放的宽度计算：导航默认比例尺（140m）为当前宽度 12pt，
/// 随缩小按对数连续收窄，至总览比例尺减 6pt（6pt）；描边单侧固定 2pt（两侧共 +4pt）。
enum NavigationRouteWidth {
    static let navigationFill: CGFloat = 12
    static let overviewFill: CGFloat = 6
    static let borderStrokePerSide: CGFloat = 2
    static let navigationPassed: CGFloat = 10
    static let overviewPassed: CGFloat = 5
    static let fallbackOverviewMeters: Double = 1_500

    struct Metrics: Equatable, Sendable {
        let fill: CGFloat
        let border: CGFloat
        let passed: CGFloat
    }

    static let navigationDefault = Metrics(
        fill: navigationFill,
        border: navigationFill + borderStrokePerSide * 2,
        passed: navigationPassed
    )

    static func metrics(visibleWidthMeters: Double, overviewWidthMeters: Double) -> Metrics {
        let navWidth = NavigationFollowZoom.defaultVisibleWidth
        let maxWidth = max(navWidth * 2.5, overviewWidthMeters)
        let clamped = min(maxWidth, max(navWidth, visibleWidthMeters))
        let t = CGFloat(log(clamped / navWidth) / log(maxWidth / navWidth))
        let fill = navigationFill - (navigationFill - overviewFill) * t
        let passed = navigationPassed - (navigationPassed - overviewPassed) * t
        return Metrics(fill: fill, border: fill + borderStrokePerSide * 2, passed: passed)
    }
}

/// 导航路线深浅双色方案：
/// - 浅色模式：未走主线 #007AFF、深钴蓝描边 #0055C4、已走灰蓝 #94A3B3 (78%)
/// - 深色模式：未走主线 #0A84FF、亮天蓝描边 #349DFE、已走灰蓝 #6E7C8A (72%)
private enum NavigationRouteColors {
    static func remainingFill(for traits: UITraitCollection) -> UIColor {
        Theme.accent.resolvedColor(with: traits)
    }

    static func remainingBorder(for traits: UITraitCollection) -> UIColor {
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x34 / 255.0, green: 0x9D / 255.0, blue: 0xFE / 255.0, alpha: 1.0)
            : UIColor(red: 0x00 / 255.0, green: 0x55 / 255.0, blue: 0xC4 / 255.0, alpha: 1.0)
    }

    static func passedFill(for traits: UITraitCollection) -> UIColor {
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x6E / 255.0, green: 0x7C / 255.0, blue: 0x8A / 255.0, alpha: 0.72)
            : UIColor(red: 0x94 / 255.0, green: 0xA3 / 255.0, blue: 0xB3 / 255.0, alpha: 0.78)
    }

    static func alternateFill(for traits: UITraitCollection) -> UIColor {
        Theme.alternateRoute.resolvedColor(with: traits).withAlphaComponent(0.85)
    }
}

/// 导航路线的预计算投影数据：支持在 1 Hz 蓝点更新时低开销求投影并换算为 `MKPolylineRenderer.strokeStart`。
private struct RouteProjectionData {
    let coordinates: [Coordinate]
    let cumulativeMeters: [Double]
    let cumulativeMapPoints: [Double]
    let totalMapPoints: Double

    init?(coordinates: [Coordinate]) {
        guard coordinates.count >= 2 else { return nil }
        let mapPoints = coordinates.map { MKMapPoint(MapKitCoordinates.toMap($0)) }
        var meters = Array(repeating: 0.0, count: coordinates.count)
        var points = Array(repeating: 0.0, count: coordinates.count)
        for index in 1..<coordinates.count {
            meters[index] = meters[index - 1] + coordinates[index - 1].distance(to: coordinates[index])
            points[index] = points[index - 1] + mapPoints[index - 1].distance(to: mapPoints[index])
        }
        guard let total = points.last, total > 0 else { return nil }
        self.coordinates = coordinates
        self.cumulativeMeters = meters
        self.cumulativeMapPoints = points
        self.totalMapPoints = total
    }

    func strokeStart(segmentIndex: Int, segmentFraction: Double) -> CGFloat {
        let segment = min(max(0, segmentIndex), coordinates.count - 2)
        let fraction = min(1, max(0, segmentFraction))
        let start = cumulativeMapPoints[segment]
        let end = cumulativeMapPoints[segment + 1]
        let distance = start + (end - start) * fraction
        return CGFloat(min(1, max(0, distance / totalMapPoints)))
    }

    func project(_ location: Coordinate, after minimumSegmentIndex: Int) -> (segmentIndex: Int, strokeStart: CGFloat, distanceMeters: Double)? {
        let start = min(max(0, minimumSegmentIndex), coordinates.count - 2)
        var bestScore = Double.greatestFiniteMagnitude
        var bestDistance = Double.greatestFiniteMagnitude
        var bestSegment = start
        var bestFraction = 0.0

        let latitudeScale = 111_320.0
        let longitudeScale = latitudeScale * cos(location.latitude * .pi / 180)
        for index in start..<(coordinates.count - 1) {
            let a = coordinates[index]
            let b = coordinates[index + 1]
            let ax = (a.longitude - location.longitude) * longitudeScale
            let ay = (a.latitude - location.latitude) * latitudeScale
            let bx = (b.longitude - location.longitude) * longitudeScale
            let by = (b.latitude - location.latitude) * latitudeScale
            let dx = bx - ax
            let dy = by - ay
            let lengthSquared = dx * dx + dy * dy
            let fraction = lengthSquared == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / lengthSquared))
            let distance = hypot(ax + fraction * dx, ay + fraction * dy)
            let progress = cumulativeMeters[index] + fraction * (cumulativeMeters[index + 1] - cumulativeMeters[index])
            let ahead = max(0, progress - cumulativeMeters[start] - NavigationGeometry.lookAheadFreeMeters)
            let score = distance + ahead * NavigationGeometry.lookAheadPenaltyPerMeter
            if score < bestScore {
                bestScore = score
                bestDistance = distance
                bestSegment = index
                bestFraction = fraction
            }
        }
        guard bestDistance.isFinite else { return nil }
        return (bestSegment, strokeStart(segmentIndex: bestSegment, segmentFraction: bestFraction), bestDistance)
    }
}

@MainActor
final class RouteMapDrawing: NSObject {
    private var passedLines: [PassedRouteLine] = []
    private var lines: [RouteLine] = []
    private var borderLines: [RouteBorderLine] = []
    private var endpoints: [Endpoint] = []
    private var destinationPin: DestinationPin?
    private var lastSelection: UUID?
    private var isNavigating = false
    private var routeProjection: RouteProjectionData?
    private var lastMatchedSegmentIndex = 0
    private var displayedStrokeStart: CGFloat = 0
    private var targetStrokeStart: CGFloat = 0
    private weak var animatedMap: MKMapView?
    private var progressLink: CADisplayLink?
    private var lastLinkTimestamp: CFTimeInterval = 0
    private var currentMetrics = NavigationRouteWidth.navigationDefault
    private var language: AppLanguage = .simplifiedChinese
    private(set) var geometry: PlannerMapPreviewFitKey.Geometry?
    private(set) var fitPoints: [Coordinate] = []

    func invalidate() {
        stopProgressLink()
        animatedMap = nil
    }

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
                destinationPin: Coordinate?, isNavigating: Bool = false,
                navigationRouteProgress: NavigationRouteProgress? = nil, on map: MKMapView) -> Bool {
        let geometryChanged = updateRoutes(routes, selectedRouteID: selectedRouteID, origin: origin, destination: destination,
                                           isNavigating: isNavigating, navigationRouteProgress: navigationRouteProgress, on: map)
        updateDestinationPin(destinationPin, on: map)
        return geometryChanged
    }

    private func updateRoutes(_ routes: [RouteCandidate], selectedRouteID: UUID?, origin: Coordinate?,
                              destination: Coordinate?, isNavigating: Bool,
                              navigationRouteProgress: NavigationRouteProgress?, on map: MKMapView) -> Bool {
        let geometry = PlannerMapPreviewFitKey.Geometry(routes: routes.map(\.id), origin: origin, destination: destination)
        let changed = geometry != self.geometry
        let modeChanged = self.isNavigating != isNavigating
        let selectionChanged = lastSelection != selectedRouteID

        if changed || modeChanged || selectionChanged {
            self.geometry = geometry
            self.isNavigating = isNavigating
            lastSelection = selectedRouteID
            stopProgressLink()
            lastMatchedSegmentIndex = 0
            displayedStrokeStart = 0
            targetStrokeStart = 0
            routeProjection = nil

            map.removeOverlays(passedLines)
            map.removeOverlays(borderLines)
            map.removeOverlays(lines)
            passedLines = []
            borderLines = []

            var orderedOverlays: [MKOverlay] = []
            lines = (routes.filter { $0.id != selectedRouteID } + routes.filter { $0.id == selectedRouteID }).compactMap { route in
                let highlighted = route.id == selectedRouteID || routes.count == 1
                let points = route.coordinates.map(MapKitCoordinates.toMap)
                guard points.count >= 2 else { return nil }
                if highlighted, isNavigating, routes.count == 1 {
                    // 导航时保留整条路线的三层持久覆盖物，只改 strokeStart，避免拆线重建闪烁。
                    routeProjection = RouteProjectionData(coordinates: route.coordinates)
                    if let progress = navigationRouteProgress, let projection = routeProjection {
                        let initial = projection.strokeStart(
                            segmentIndex: progress.segmentIndex,
                            segmentFraction: progress.segmentFraction
                        )
                        displayedStrokeStart = initial
                        targetStrokeStart = initial
                        lastMatchedSegmentIndex = progress.segmentIndex
                    }
                    let passed = PassedRouteLine(coordinates: points, count: points.count)
                    passedLines.append(passed)
                    orderedOverlays.append(passed)
                }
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

        if isNavigating, let progress = navigationRouteProgress, let projection = routeProjection {
            let nextStart = projection.strokeStart(
                segmentIndex: progress.segmentIndex,
                segmentFraction: progress.segmentFraction
            )
            lastMatchedSegmentIndex = max(lastMatchedSegmentIndex, progress.segmentIndex)
            advanceStrokeStart(to: nextStart, on: map)
        }
        return false
    }

    /// 跟随 MapKit 蓝点 1 Hz 定位实时推进未走路线起点，再由 CADisplayLink 60/120fps 插值平滑收口。
    func updateLiveUserLocation(_ mapCoordinate: CLLocationCoordinate2D, on map: MKMapView) {
        guard isNavigating, let projection = routeProjection else { return }
        guard CLLocationCoordinate2DIsValid(mapCoordinate) else { return }
        let location = MapKitCoordinates.fromMap(mapCoordinate)
        guard let matched = projection.project(location, after: max(0, lastMatchedSegmentIndex - 10)),
              matched.distanceMeters <= NavigationGeometry.offRouteDistance else { return }
        lastMatchedSegmentIndex = max(lastMatchedSegmentIndex, matched.segmentIndex)
        advanceStrokeStart(to: matched.strokeStart, on: map)
    }

    private func advanceStrokeStart(to nextStart: CGFloat, on map: MKMapView) {
        guard nextStart > targetStrokeStart else { return }
        targetStrokeStart = min(1, nextStart)
        animatedMap = map
        startProgressLinkIfNeeded()
    }

    private func startProgressLinkIfNeeded() {
        guard progressLink == nil else { return }
        lastLinkTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(stepProgressLink(_:)))
        link.add(to: .main, forMode: .common)
        progressLink = link
    }

    private func stopProgressLink() {
        progressLink?.invalidate()
        progressLink = nil
        lastLinkTimestamp = 0
    }

    @objc private func stepProgressLink(_ link: CADisplayLink) {
        guard let map = animatedMap, isNavigating else {
            stopProgressLink()
            return
        }
        let dt = lastLinkTimestamp > 0 ? min(0.05, max(0, link.timestamp - lastLinkTimestamp)) : (1.0 / 60.0)
        lastLinkTimestamp = link.timestamp
        let delta = targetStrokeStart - displayedStrokeStart
        if abs(delta) < 0.00005 {
            displayedStrokeStart = targetStrokeStart
            stopProgressLink()
        } else {
            displayedStrokeStart += delta * min(1, CGFloat(dt) * 10)
        }
        applyStrokeStart(on: map)
    }

    private func applyStrokeStart(on map: MKMapView) {
        let borderCap: CGLineCap = displayedStrokeStart > 0 ? .butt : .round
        for border in borderLines {
            if let renderer = map.renderer(for: border) as? MKPolylineRenderer {
                renderer.strokeStart = displayedStrokeStart
                if renderer.lineCap != borderCap { renderer.lineCap = borderCap }
            }
        }
        for line in lines where line.highlighted {
            if let renderer = map.renderer(for: line) as? MKPolylineRenderer {
                renderer.strokeStart = displayedStrokeStart
            }
        }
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

    /// 随地图缩放逐帧平滑更新路线宽度，避免重建 overlay 导致跳变或闪烁。
    func updateScale(on map: MKMapView) {
        guard !lines.isEmpty || !passedLines.isEmpty else { return }
        let rect = map.visibleMapRect
        guard rect.size.width > 0 else { return }
        let metersPerPoint = MKMetersPerMapPointAtLatitude(map.region.center.latitude)
        let visibleMeters = rect.size.width * metersPerPoint
        let next = NavigationRouteWidth.metrics(
            visibleWidthMeters: visibleMeters,
            overviewWidthMeters: overviewWidthMeters(on: map)
        )
        guard abs(next.fill - currentMetrics.fill) > 0.05 else { return }
        currentMetrics = next
        applyLineWidths(on: map)
    }

    /// 深浅色模式切换时刷新现有路线渲染器的颜色。
    func updateAppearance(on map: MKMapView) {
        let traits = map.traitCollection
        for passed in passedLines {
            if let renderer = map.renderer(for: passed) as? MKPolylineRenderer {
                renderer.strokeColor = NavigationRouteColors.passedFill(for: traits)
            }
        }
        for border in borderLines {
            if let renderer = map.renderer(for: border) as? MKPolylineRenderer {
                renderer.strokeColor = NavigationRouteColors.remainingBorder(for: traits)
            }
        }
        for line in lines {
            if let renderer = map.renderer(for: line) as? MKPolylineRenderer {
                renderer.strokeColor = line.highlighted
                    ? NavigationRouteColors.remainingFill(for: traits)
                    : NavigationRouteColors.alternateFill(for: traits)
            }
        }
    }

    private func applyLineWidths(on map: MKMapView) {
        for passed in passedLines {
            if let renderer = map.renderer(for: passed) as? MKPolylineRenderer {
                renderer.lineWidth = currentMetrics.passed
            }
        }
        for border in borderLines {
            if let renderer = map.renderer(for: border) as? MKPolylineRenderer {
                renderer.lineWidth = currentMetrics.border
            }
        }
        for line in lines where line.highlighted {
            if let renderer = map.renderer(for: line) as? MKPolylineRenderer {
                renderer.lineWidth = currentMetrics.fill
            }
        }
    }

    /// 估算当前路线在总览模式下的水平可见宽度（米），让缩放进度在总览态精确落到 6pt。
    private func overviewWidthMeters(on map: MKMapView) -> Double {
        guard let first = fitPoints.first, !map.bounds.isEmpty else {
            return NavigationRouteWidth.fallbackOverviewMeters
        }
        let rect = fitPoints.map { MKMapPoint(MapKitCoordinates.toMap($0)) }.reduce(MKMapRect.null) { result, point in
            result.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        let metersPerPoint = MKMetersPerMapPointAtLatitude(first.latitude)
        let minimumSize = 500 / metersPerPoint
        let bounded = rect.insetBy(dx: min(0, (rect.width - minimumSize) / 2), dy: min(0, (rect.height - minimumSize) / 2))
        let paddedWidth = max(1, Double(map.bounds.width) - 80)
        let paddedHeight = max(1, Double(map.bounds.height) - 260)
        let scale = max(bounded.size.width / paddedWidth, bounded.size.height / paddedHeight)
        return scale * Double(map.bounds.width) * metersPerPoint
    }

    func renderer(for overlay: any MKOverlay, on map: MKMapView) -> MKOverlayRenderer {
        let traits = map.traitCollection
        if let passed = overlay as? PassedRouteLine {
            let renderer = MKPolylineRenderer(polyline: passed)
            renderer.strokeColor = NavigationRouteColors.passedFill(for: traits)
            renderer.lineWidth = currentMetrics.passed
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
        if let border = overlay as? RouteBorderLine {
            let renderer = MKPolylineRenderer(polyline: border)
            renderer.strokeColor = NavigationRouteColors.remainingBorder(for: traits)
            renderer.lineWidth = currentMetrics.border
            renderer.strokeStart = displayedStrokeStart
            renderer.lineCap = displayedStrokeStart > 0 ? .butt : .round
            renderer.lineJoin = .round
            return renderer
        }
        guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.highlighted
            ? NavigationRouteColors.remainingFill(for: traits)
            : NavigationRouteColors.alternateFill(for: traits)
        renderer.lineWidth = line.highlighted ? currentMetrics.fill : 5
        if line.highlighted {
            renderer.strokeStart = displayedStrokeStart
        }
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }

    private final class PassedRouteLine: MKPolyline {}

    private final class RouteLine: MKPolyline {
        var routeID: UUID?
        var highlighted = false
    }

    private final class RouteBorderLine: MKPolyline {}

    private final class Endpoint: MKPointAnnotation {}

    private final class DestinationPin: MKPointAnnotation {}
}
