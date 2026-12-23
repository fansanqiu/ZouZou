import Foundation
import MapKit
import UIKit

/// 导航跟随默认视角的比例尺参数：
/// 沿用实测换算（相机距离 ≈ 可见宽度 × 4.25），默认比例尺 140 对应约 595m 相机距离；
/// 仅在锁定跟随默认视角时用窄区间稳住 MapKit `.follow` 防止其自行拉远，
/// 一旦用户开始移动、旋转或缩放立刻解除 `cameraZoomRange`，保证完全自由交互。
enum NavigationFollowZoom {
    /// 默认比例尺（可见宽度约 140 米）。
    static let defaultVisibleWidth: Double = 140
    /// 实测换算：相机距离 ≈ 可见宽度 × 4.25。
    static let distancePerVisibleMeter: Double = 4.25
    /// 跟随默认视角的相机距离（米）。
    static var defaultDistance: Double { defaultVisibleWidth * distancePerVisibleMeter }
    /// 锁定默认跟随时给 MapKit `.follow` 的窄缩放区间，防止系统切到 `.follow` 后自动拉远到 1700m+。
    static var lockedMinDistance: Double { max(100, defaultDistance - 15) }
    static var lockedMaxDistance: Double { defaultDistance + 15 }
}

/// 导航地图镜头：
/// - 跟随默认视角（`location.north.line.fill`）
/// - 总览默认视角（`point.topleft.down.to.point.bottomright.filled.curvepath`）
/// - 偏离默认视角（`location.fill`）：任一视角下移动、旋转或缩放后进入，9 秒无操作或点击按钮回到原视角的默认视角。
struct NavigationCameraMachine: Equatable, Sendable {
    enum Perspective: Equatable, Sendable {
        case following
        case overview
    }

    enum Mode: Equatable, Sendable {
        case following
        case overview
        case manual(returningTo: Perspective)

        /// 右下角定位按钮图标（表示「点击后会进入的状态」）：
        /// - 跟随默认视角 → 点了进总览：`point.topleft.down.to.point.bottomright.filled.curvepath`
        /// - 总览默认视角 → 点了进跟随：`location.north.line.fill`
        /// - 移动/旋转/缩放偏离默认视角 → 点了回默认视角：`location.fill`
        var locateSymbol: String {
            switch self {
            case .following: "point.topleft.down.to.point.bottomright.filled.curvepath"
            case .overview: "location.north.line.fill"
            case .manual: "location.fill"
            }
        }

        /// 旁白读按钮要做的事。
        var locateLabel: String {
            switch self {
            case .following: "切换至全路段总览"
            case .overview: "切换至导航跟随"
            case .manual(.following): "回到跟随默认视角"
            case .manual(.overview): "回到总览默认视角"
            }
        }

        /// 旁白读当前状态（按钮名固定是「回到当前位置」，状态放 value）。
        func locateValue(in language: AppLanguage) -> String {
            switch self {
            case .following: language.navigationString("nav.camera.following", "跟随中")
            case .overview: language.navigationString("nav.camera.overview", "总览中")
            case .manual: language.navigationString("nav.camera.manual", "已调整视角")
            }
        }

        var isManual: Bool {
            if case .manual = self { return true }
            return false
        }
    }

    /// 偏离默认视角后，停手 9 秒自动回到原视角的默认视角。
    static let idleSeconds: TimeInterval = 9

    private(set) var mode: Mode = .following
    /// 手动偏离后最后一次松手的时刻；手指还在地图上时为 nil。
    private var lastGestureEnd: Date?

    /// 跟随默认 ↔ 总览默认；偏离默认视角时点击，回到当前视角的默认视角。
    mutating func tapLocate() {
        switch mode {
        case .following:
            mode = .overview
        case .overview:
            mode = .following
        case .manual(let perspective):
            mode = perspective == .following ? .following : .overview
        }
        lastGestureEnd = nil
    }

    /// 用户开始移动、旋转或缩放地图：记住当前所属视角并进入偏离状态，暂停 9 秒计时。
    mutating func beginGesture() {
        switch mode {
        case .following:
            mode = .manual(returningTo: .following)
        case .overview:
            mode = .manual(returningTo: .overview)
        case .manual:
            break
        }
        lastGestureEnd = nil
    }

    /// 手势全部结束：从松手这一刻起重新倒数 9 秒。
    mutating func endGesture(at date: Date) {
        guard mode.isManual else { return }
        lastGestureEnd = date
    }

    /// 偏离默认视角且停手满 9 秒时，自动回到原视角的默认视角；返回是否触发了切换。
    @discardableResult
    mutating func returnToDefaultIfIdle(at date: Date) -> Bool {
        guard case .manual(let perspective) = mode,
              let lastGestureEnd,
              date.timeIntervalSince(lastGestureEnd) >= Self.idleSeconds else { return false }
        mode = perspective == .following ? .following : .overview
        self.lastGestureEnd = nil
        return true
    }
}

/// 导航视角切换的自定义缓动曲线与 120Hz 镜头插值器：
/// - 统一使用 `cubic-bezier(0.42, 0.0, 0.20, 1.0)`（单调递增、无过冲的缓入缓出），替代 MapKit 默认的飞跃/线性切换。
/// - 缩放距离按对数插值、中心点按透视比例联动，保证跟随 ↔ 总览双向都平滑连贯。
enum NavigationCameraCurve {
    static let duration: CFTimeInterval = 0.48

    /// 三次贝塞尔缓入缓出 `cubic-bezier(0.42, 0.0, 0.20, 1.0)`，严格单调无过冲。
    static func easeInOut(_ progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        let x1 = 0.42
        let x2 = 0.20
        var s = t
        for _ in 0..<6 {
            let oneMinus = 1 - s
            let x = 3 * oneMinus * oneMinus * s * x1 + 3 * oneMinus * s * s * x2 + s * s * s
            let dx = 3 * oneMinus * oneMinus * x1 + 6 * oneMinus * s * (x2 - x1) + 3 * s * s * (1 - x2)
            guard abs(dx) > 1e-6 else { break }
            s = min(max(s - (x - t) / dx, 0), 1)
        }
        // y1 = 0, y2 = 1 → B_y(s) = 3(1-s)s² + s³ = s²(3 - 2s)
        return s * s * (3 - 2 * s)
    }

    static func interpolatedDistance(from start: Double, to end: Double, eased u: Double) -> Double {
        guard start > 0, end > 0 else { return end }
        return start * pow(end / start, u)
    }

    static func panProgress(from startDistance: Double, to endDistance: Double, currentDistance: Double, eased u: Double) -> Double {
        let delta = endDistance - startDistance
        guard abs(delta) > 1 else { return u }
        return min(max((currentDistance - startDistance) / delta, 0), 1)
    }

    static func shortestHeading(from start: Double, to end: Double, eased u: Double) -> CLLocationDirection {
        var delta = (end - start).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        else if delta < -180 { delta += 360 }
        var value = (start + delta * u).truncatingRemainder(dividingBy: 360)
        if value < 0 { value += 360 }
        return value
    }
}

/// 跟随时使用 MapKit 原生 `.follow`（正北不随手机旋转）。
/// 跟随 ↔ 总览及偏离后回正全部由 `CADisplayLink` 按 `NavigationCameraCurve` 逐帧插值，
/// 彻底消除总览切换缺少缓入缓出与切回跟随时的过冲；用户一旦触碰地图立刻取消动画并释放缩放限制。
@MainActor
final class NavigationMapTracking {
    private(set) var isFollowing = false
    private(set) var isAnimatingTransition = false
    private var transitioningTrackingMode = false
    private var displayLink: CADisplayLink?
    private var transition: CameraTransition?

    private struct CameraTransition {
        weak var map: MKMapView?
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
        let startPoint: MKMapPoint
        let endPoint: MKMapPoint
        let startDistance: Double
        let endDistance: Double
        let startHeading: Double
        let endHeading: Double
        let onComplete: @MainActor (MKMapView) -> Void
    }

    private final class DisplayLinkProxy: NSObject {
        weak var owner: NavigationMapTracking?
        init(owner: NavigationMapTracking) { self.owner = owner }
        @MainActor @objc func tick(_ link: CADisplayLink) { owner?.stepTransition(link) }
    }

    func setFollowing(_ enabled: Bool, animated: Bool, fallbackCoordinate: Coordinate? = nil, on map: MKMapView) {
        cancelTransition()
        isFollowing = enabled
        if enabled {
            let canAnimate = animated && UIView.areAnimationsEnabled
            if let target = followTargetCoordinate(on: map, fallback: fallbackCoordinate) {
                let targetCamera = MKMapCamera(
                    lookingAtCenter: target,
                    fromDistance: NavigationFollowZoom.defaultDistance,
                    pitch: 0,
                    heading: 0
                )
                if !isAlreadyAtFollowCamera(target: target, on: map) {
                    if canAnimate {
                        map.cameraZoomRange = nil
                        setTracking(.none, animated: false, on: map)
                        startTransition(to: targetCamera, on: map) { [weak self] map in
                            guard let self, self.isFollowing else { return }
                            self.applyLockedFollowZoomRange(on: map)
                            self.setTracking(.follow, animated: false, on: map)
                        }
                    } else {
                        map.cameraZoomRange = nil
                        map.setCamera(targetCamera, animated: false)
                        applyLockedFollowZoomRange(on: map)
                        setTracking(.follow, animated: false, on: map)
                    }
                } else {
                    applyLockedFollowZoomRange(on: map)
                    setTracking(.follow, animated: false, on: map)
                }
            } else {
                applyLockedFollowZoomRange(on: map)
                setTracking(.follow, animated: canAnimate, on: map)
            }
        } else {
            map.cameraZoomRange = nil
            setTracking(.none, animated: false, on: map)
        }
    }

    /// 切到总览默认视角：直接按 `map.bounds` 与 `edgePadding` 精确计算目标 `MKMapCamera`，
    /// 避免 `setVisibleMapRect` 叠加 `map.layoutMargins` 造成双倍留白把路线缩得过小，
    /// 再用 120Hz 缓入缓出曲线从当前镜头平滑过渡。
    func animateToOverview(bounds: MKMapRect, edgePadding: UIEdgeInsets, animated: Bool, on map: MKMapView) {
        cancelTransition()
        isFollowing = false
        let startCamera = (map.camera.copy() as? MKMapCamera) ?? map.camera
        map.cameraZoomRange = nil
        setTracking(.none, animated: false, on: map)
        guard let targetCamera = overviewCamera(for: bounds, edgePadding: edgePadding, on: map) else { return }
        guard animated, UIView.areAnimationsEnabled,
              CLLocationCoordinate2DIsValid(startCamera.centerCoordinate),
              CLLocationCoordinate2DIsValid(targetCamera.centerCoordinate),
              targetCamera.centerCoordinateDistance.isFinite,
              targetCamera.centerCoordinateDistance > 0 else {
            map.setCamera(targetCamera, animated: false)
            return
        }
        startTransition(from: startCamera, to: targetCamera, on: map, onComplete: { _ in })
    }

    private func overviewCamera(for bounds: MKMapRect, edgePadding: UIEdgeInsets, on map: MKMapView) -> MKMapCamera? {
        let viewW = Double(map.bounds.width)
        let viewH = Double(map.bounds.height)
        guard viewW > 0, viewH > 0, !bounds.isNull, !bounds.isEmpty else { return nil }
        let visW = max(1, viewW - Double(edgePadding.left + edgePadding.right))
        let visH = max(1, viewH - Double(edgePadding.top + edgePadding.bottom))
        let mapPointsPerPt = max(bounds.size.width / visW, bounds.size.height / visH)
        guard mapPointsPerPt.isFinite, mapPointsPerPt > 0 else { return nil }

        // 让路线包围盒的中心正好落在「扣除上下左右留白后的可视区域中心」。
        let offsetXPt = Double(edgePadding.left - edgePadding.right) / 2
        let offsetYPt = Double(edgePadding.top - edgePadding.bottom) / 2
        let world = MKMapRect.world
        let centerX = min(max(bounds.midX - offsetXPt * mapPointsPerPt, world.minX), world.maxX)
        let centerY = min(max(bounds.midY - offsetYPt * mapPointsPerPt, world.minY), world.maxY)
        let centerCoord = MKMapPoint(x: centerX, y: centerY).coordinate
        guard CLLocationCoordinate2DIsValid(centerCoord) else { return nil }

        let fullHeightMeters = viewH * mapPointsPerPt * MKMetersPerMapPointAtLatitude(centerCoord.latitude)
        let distance = max(250, fullHeightMeters / (2 * tan(.pi / 12))) // MapKit 垂直视角 30°
        guard distance.isFinite else { return nil }
        return MKMapCamera(lookingAtCenter: centerCoord, fromDistance: distance, pitch: 0, heading: 0)
    }

    /// 用户手势开始时立刻取消过渡动画并释放跟随与缩放区间，保证移动、旋转、缩放从第一帧起不受任何限制。
    func releaseForUserGesture(on map: MKMapView) {
        cancelTransition()
        map.cameraZoomRange = nil
        if isFollowing {
            isFollowing = false
            setTracking(.none, animated: false, on: map)
        }
    }

    func stop() {
        cancelTransition()
        isFollowing = false
    }

    func didChangeMode(to mode: MKUserTrackingMode) -> Bool {
        guard !transitioningTrackingMode, isFollowing, !isAnimatingTransition, mode == .none else { return false }
        isFollowing = false
        return true
    }

    private func startTransition(
        from startCamera: MKMapCamera? = nil,
        to endCamera: MKMapCamera,
        on map: MKMapView,
        onComplete: @escaping @MainActor (MKMapView) -> Void
    ) {
        let start = startCamera ?? map.camera
        let startDistance = start.centerCoordinateDistance > 0 ? start.centerCoordinateDistance : endCamera.centerCoordinateDistance
        transition = CameraTransition(
            map: map,
            startTime: CACurrentMediaTime(),
            duration: NavigationCameraCurve.duration,
            startPoint: MKMapPoint(start.centerCoordinate),
            endPoint: MKMapPoint(endCamera.centerCoordinate),
            startDistance: startDistance,
            endDistance: endCamera.centerCoordinateDistance,
            startHeading: start.heading,
            endHeading: endCamera.heading,
            onComplete: onComplete
        )
        isAnimatingTransition = true
        let link = CADisplayLink(target: DisplayLinkProxy(owner: self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stepTransition(_ link: CADisplayLink) {
        guard let current = transition, let map = current.map else {
            cancelTransition()
            return
        }
        let elapsed = CACurrentMediaTime() - current.startTime
        let rawProgress = current.duration > 0 ? min(max(elapsed / current.duration, 0), 1) : 1
        let eased = NavigationCameraCurve.easeInOut(rawProgress)
        let distance = NavigationCameraCurve.interpolatedDistance(
            from: current.startDistance,
            to: current.endDistance,
            eased: eased
        )
        let panU = NavigationCameraCurve.panProgress(
            from: current.startDistance,
            to: current.endDistance,
            currentDistance: distance,
            eased: eased
        )
        let point = MKMapPoint(
            x: current.startPoint.x + (current.endPoint.x - current.startPoint.x) * panU,
            y: current.startPoint.y + (current.endPoint.y - current.startPoint.y) * panU
        )
        let heading = NavigationCameraCurve.shortestHeading(
            from: current.startHeading,
            to: current.endHeading,
            eased: eased
        )
        let camera = MKMapCamera(
            lookingAtCenter: point.coordinate,
            fromDistance: distance,
            pitch: 0,
            heading: heading
        )
        map.setCamera(camera, animated: false)
        if rawProgress >= 1 {
            let complete = current.onComplete
            cancelTransition()
            complete(map)
        }
    }

    private func cancelTransition() {
        displayLink?.invalidate()
        displayLink = nil
        transition = nil
        isAnimatingTransition = false
    }

    private func applyLockedFollowZoomRange(on map: MKMapView) {
        map.cameraZoomRange = MKMapView.CameraZoomRange(
            minCenterCoordinateDistance: NavigationFollowZoom.lockedMinDistance,
            maxCenterCoordinateDistance: NavigationFollowZoom.lockedMaxDistance
        )
    }

    private func setTracking(_ mode: MKUserTrackingMode, animated: Bool, on map: MKMapView) {
        transitioningTrackingMode = true
        map.setUserTrackingMode(mode, animated: animated)
        transitioningTrackingMode = false
    }

    private func followTargetCoordinate(on map: MKMapView, fallback: Coordinate?) -> CLLocationCoordinate2D? {
        if let coord = map.userLocation.location?.coordinate, CLLocationCoordinate2DIsValid(coord) {
            return coord
        }
        if let fallback {
            let coord = MapKitCoordinates.toMap(fallback)
            if CLLocationCoordinate2DIsValid(coord) { return coord }
        }
        return nil
    }

    private func isAlreadyAtFollowCamera(target: CLLocationCoordinate2D, on map: MKMapView) -> Bool {
        let current = map.camera
        let currentLocation = CLLocation(latitude: current.centerCoordinate.latitude, longitude: current.centerCoordinate.longitude)
        let targetLocation = CLLocation(latitude: target.latitude, longitude: target.longitude)
        let headingDelta = min(abs(current.heading), abs(current.heading - 360))
        return currentLocation.distance(from: targetLocation) < 2
            && abs(current.centerCoordinateDistance - NavigationFollowZoom.defaultDistance) < 1
            && headingDelta < 0.5
    }
}

/// 导航期间（使用 `.follow` 不旋转地图时）的蓝点朝向扇形光束：
/// MapKit 在非 `.followWithHeading` 模式下不会绘制自带朝向光束，
/// 这里通过 `CLLocationManager` 订阅手机罗盘朝向，把半透明蓝色扇形叠在原生蓝点下方实时旋转。
@MainActor
final class NavigationHeadingConeController: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var isActive = false
    private var latestHeadingDegrees: Double?
    private weak var map: MKMapView?
    private weak var userLocationView: MKAnnotationView?
    private weak var coneView: HeadingConeView?

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 2
    }

    func setActive(_ active: Bool, on map: MKMapView) {
        self.map = map
        guard isActive != active else {
            if active { attachIfNeeded(on: map); updateRotation(on: map) }
            return
        }
        isActive = active
        if active {
            if CLLocationManager.headingAvailable() {
                manager.startUpdatingHeading()
            }
            attachIfNeeded(on: map)
            updateRotation(on: map)
        } else {
            manager.stopUpdatingHeading()
            latestHeadingDegrees = nil
            coneView?.isHidden = true
        }
    }

    func stop() {
        isActive = false
        manager.stopUpdatingHeading()
        latestHeadingDegrees = nil
        coneView?.removeFromSuperview()
        coneView = nil
        userLocationView = nil
        map = nil
    }

    func didAddAnnotationViews(_ views: [MKAnnotationView], on map: MKMapView) {
        self.map = map
        guard let userView = views.first(where: { $0.annotation is MKUserLocation }) else { return }
        attach(to: userView, on: map)
    }

    func updateRotation(on map: MKMapView) {
        self.map = map
        guard isActive else {
            coneView?.isHidden = true
            return
        }
        attachIfNeeded(on: map)
        guard let coneView, let heading = latestHeadingDegrees else {
            self.coneView?.isHidden = true
            return
        }
        coneView.isHidden = false
        let relativeDegrees = heading - map.camera.heading
        let radians = CGFloat(relativeDegrees * .pi / 180)
        coneView.transform = CGAffineTransform(rotationAngle: radians)
    }

    private func attachIfNeeded(on map: MKMapView) {
        guard let userView = map.view(for: map.userLocation) else { return }
        attach(to: userView, on: map)
    }

    private func attach(to userView: MKAnnotationView, on map: MKMapView) {
        if userLocationView === userView, let existing = coneView, existing.superview === userView {
            existing.center = CGPoint(x: userView.bounds.midX, y: userView.bounds.midY)
            return
        }
        coneView?.removeFromSuperview()
        userLocationView = userView
        userView.clipsToBounds = false
        // 当前位置蓝点保持最高层级，确保盖在终点圆点之上。
        userView.zPriority = .max
        let cone = HeadingConeView()
        cone.center = CGPoint(x: userView.bounds.midX, y: userView.bounds.midY)
        cone.isHidden = !isActive || latestHeadingDegrees == nil
        userView.insertSubview(cone, at: 0)
        coneView = cone
        updateRotation(on: map)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        let degrees = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard degrees.isFinite else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isActive else { return }
            self.latestHeadingDegrees = degrees
            if let map = self.map {
                self.updateRotation(on: map)
            }
        }
    }

    private final class HeadingConeView: UIView {
        private static let size: CGFloat = 88

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))
            backgroundColor = .clear
            isOpaque = false
            isUserInteractionEnabled = false
            autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
            layer.zPosition = -1
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func draw(_ rect: CGRect) {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius = min(rect.width, rect.height) / 2
            // 朝上（正北）的 64° 扇形光束，向外径向渐隐。
            let halfAngle: CGFloat = 32 * .pi / 180
            let startAngle = -CGFloat.pi / 2 - halfAngle
            let endAngle = -CGFloat.pi / 2 + halfAngle

            context.saveGState()
            let path = CGMutablePath()
            path.move(to: center)
            path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
            path.closeSubpath()
            context.addPath(path)
            context.clip()

            let colors = [
                UIColor.systemBlue.withAlphaComponent(0.45).cgColor,
                UIColor.systemBlue.withAlphaComponent(0.18).cgColor,
                UIColor.systemBlue.withAlphaComponent(0.0).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.55, 1.0]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
                context.drawRadialGradient(
                    gradient,
                    startCenter: center, startRadius: 4,
                    endCenter: center, endRadius: radius,
                    options: []
                )
            }
            context.restoreGState()
        }
    }
}

/// 总览取景：剩余路线（当前位置 + 还没走过的路线点）的包围盒，四周让出转向卡与底部面板。
enum NavigationOverview {
    // 1.3 评审遗留：一个矩形用四个 Double 表达，与 Coordinate 重复，待收成一个共用类型。
    struct Box: Equatable, Sendable {
        let minLatitude: Double
        let maxLatitude: Double
        let minLongitude: Double
        let maxLongitude: Double
    }

    struct Padding: Equatable, Sendable {
        let top: Double
        let leading: Double
        let bottom: Double
        let trailing: Double
    }

    /// 四周统一留白 40pt。
    static let margin: Double = 40
    static let sideMargin: Double = 40

    /// `passedShapeIndex` 是已走到的路线点下标；越界时按最后一点算。
    static func remainingBox(route: [Coordinate], passedShapeIndex: Int, current: Coordinate?) -> Box? {
        guard !route.isEmpty else { return nil }
        let start = min(max(0, passedShapeIndex), route.count - 1)
        let points = Array(route[start...]) + [current].compactMap { $0 }
        return Box(
            minLatitude: points.map(\.latitude).min()!,
            maxLatitude: points.map(\.latitude).max()!,
            minLongitude: points.map(\.longitude).min()!,
            maxLongitude: points.map(\.longitude).max()!
        )
    }

    static func padding(obscuredTop: Double, obscuredBottom: Double) -> Padding {
        Padding(top: obscuredTop + margin, leading: sideMargin,
                bottom: obscuredBottom + margin, trailing: sideMargin)
    }
}

/// 地图上的终点圆点。外径固定 6，白描边算在外径里，加描边点不会变大。
enum EndpointDotStyle {
    static let diameter: Double = 6
    /// 终点是导航里的目的地，白边细一点，6pt 的点才留得住实心。
    static let destinationBorder: Double = 1
    /// 白描边压在白色路面上对比只有 1.34:1，等于看不见（12-09 Colo 实测），
    /// 这件事交给阴影：半径跟着点缩到 1.5、黑 12%，否则 6pt 的点会被自己的光晕糊掉。
    static let shadowRadius: Double = 1.5
    static let shadowOpacity: Double = 0.12
    static let shadowOffsetY: Double = 1
    static let destinationHasShadow = true

    static func cornerRadius(for diameter: Double) -> Double { diameter / 2 }
}
