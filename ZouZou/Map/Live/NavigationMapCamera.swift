import Foundation
import MapKit

/// 跟随镜头的缩放区间。
///
/// 以前每次定位回调用 `setCamera` 把相机距离写成「眼前约 400 米」，
/// 苹果的跟随镜头随即动画回它自己的距离（实测 1690 ↔ 6635 米一秒来回一次），
/// 人站着不动屏幕也一秒缩一下。现在改成给跟随一个区间，由 MapKit 自己在里面调。
enum NavigationFollowZoom {
    /// 相机到地面的距离（米）。可见宽度约 285–475 米，中段就是原来想要的 400 米。
    static let minDistance: Double = 1200
    static let maxDistance: Double = 2000

    /// 实测换算：相机距离 ≈ 可见宽度 × 4.25（1690 米 ↔ 400 米宽）。
    static let distancePerVisibleMeter: Double = 4.25

    /// 原来那个「眼前约 400 米」的意图，换算成相机距离。
    static let targetVisibleWidth: Double = 400
    static var targetDistance: Double { targetVisibleWidth * distancePerVisibleMeter }

    static func visibleWidth(forDistance distance: Double) -> Double {
        distance / distancePerVisibleMeter
    }

    /// 区间夹出来的可见宽度范围。
    static var visibleWidthRange: ClosedRange<Double> {
        visibleWidth(forDistance: minDistance)...visibleWidth(forDistance: maxDistance)
    }

    static func contains(distance: Double) -> Bool {
        distance >= minDistance && distance <= maxDistance
    }
}

/// 导航地图镜头：跟随（大比例尺跟着人走）、总览（剩余路线全段）、手动（用户拖过或缩放过）。
/// 定位按钮在跟随与总览之间切换，手动模式在停手后自动回到跟随。
struct NavigationCameraMachine: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case following
        case overview
        case manual

        /// 按钮图标显示「点了会去哪」：跟随时是路线总览，其余时候是定位箭头。
        var locateSymbol: String {
            self == .following ? "point.topleft.down.to.point.bottomright.curvepath" : "location.north.fill"
        }

        /// 旁白读按钮要做的事。
        var locateLabel: String {
            self == .following ? "全路段总览" : "回到跟随"
        }

        /// 旁白读当前状态（设计 v4：按钮名固定是「回到当前位置」，状态放 value）。
        var locateValue: String {
            switch self {
            case .following: "跟随中"
            case .overview: "总览中"
            case .manual: "已拖开地图"
            }
        }
    }

    /// 停手多久回到跟随。
    static let idleSeconds: TimeInterval = 5

    private(set) var mode: Mode = .following
    /// 手动模式下最后一次松手的时刻；手指还在地图上时为 nil。
    private var lastGestureEnd: Date?

    /// 跟随 → 总览；总览或手动 → 跟随。
    mutating func tapLocate() {
        mode = mode == .following ? .overview : .following
        lastGestureEnd = nil
    }

    /// 手指落在地图上拖动或缩放：离开跟随 / 总览，暂停计时。
    mutating func beginGesture() {
        mode = .manual
        lastGestureEnd = nil
    }

    /// 松手：从这一刻起重新数 5 秒。
    mutating func endGesture(at date: Date) {
        guard mode == .manual else { return }
        lastGestureEnd = date
    }

    /// 手动且停手满 5 秒时回到跟随，返回是否切换了。
    @discardableResult
    mutating func returnToFollowIfIdle(at date: Date) -> Bool {
        guard mode == .manual, let lastGestureEnd,
              date.timeIntervalSince(lastGestureEnd) >= Self.idleSeconds else { return false }
        mode = .following
        self.lastGestureEnd = nil
        return true
    }
}

/// 跟随时由 MapKit 写镜头。这里管理跟随模式及缩放区间。
@MainActor
final class NavigationMapTracking {
    private(set) var isFollowing = false
    private var transitioningTrackingMode = false
    /// 地图重建或换实例时要重设区间。
    private weak var zoomRangeMap: MKMapView?

    func setFollowing(_ enabled: Bool, animated: Bool, on map: MKMapView) {
        isFollowing = enabled
        if enabled {
            setTracking(.followWithHeading, animated: animated, on: map)
            applyZoomRange(on: map)
        } else {
            clearZoomRange(on: map)
            setTracking(.none, animated: false, on: map)
        }
    }

    func didChangeMode(to mode: MKUserTrackingMode) -> Bool {
        guard !transitioningTrackingMode, isFollowing, mode == .none else { return false }
        isFollowing = false
        return true
    }

    private func setTracking(_ mode: MKUserTrackingMode, animated: Bool, on map: MKMapView) {
        transitioningTrackingMode = true
        map.setUserTrackingMode(mode, animated: animated)
        transitioningTrackingMode = false
    }

    /// 跟随时的缩放区间交给 MapKit 自己夹紧：可见宽度约 285–475 米（相机距离 1200–2000 米），
    /// 中间那档就是原来想要的「眼前约 400 米」。只设一次，之后不再碰镜头。
    func applyZoomRange(on map: MKMapView) {
        guard zoomRangeMap !== map else { return }
        map.cameraZoomRange = MKMapView.CameraZoomRange(
            minCenterCoordinateDistance: NavigationFollowZoom.minDistance,
            maxCenterCoordinateDistance: NavigationFollowZoom.maxDistance)
        zoomRangeMap = map
    }

    /// 离开跟随（总览、手动、结束导航）时放开区间，否则总览拉不远。
    private func clearZoomRange(on map: MKMapView) {
        guard zoomRangeMap === map else { zoomRangeMap = nil; return }
        map.cameraZoomRange = nil
        zoomRangeMap = nil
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

    /// 被遮住区域之外再留的边距。
    static let margin: Double = 30
    /// 终点圆点的预留半径（9）。故意不随实际绘制的外径（6pt）变：底边距要多留这一截，
    /// 否则南北向长路线按高凑满时，终点会贴进面板里——设计下限是留 30 点可见。
    static let endDotRadius: Double = 9
    static let sideMargin: Double = 32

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

    /// 终点圆点底到面板顶的净空。总览拟合把终点贴到内边距下沿，圆点半径再占 9，
    /// 剩下的就是这个数——纯排版，跟瓦片加不加载无关。
    static func destinationGap(obscuredBottom: Double) -> Double {
        padding(obscuredTop: 0, obscuredBottom: obscuredBottom).bottom - obscuredBottom - endDotRadius
    }

    static func padding(obscuredTop: Double, obscuredBottom: Double) -> Padding {
        Padding(top: obscuredTop + margin, leading: sideMargin,
                bottom: obscuredBottom + margin + endDotRadius, trailing: sideMargin)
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
