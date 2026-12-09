import Foundation

/// 导航底部面板的纯逻辑：三列读数、收起/展开、长按结束。
/// 不依赖 SwiftUI，命令行工具链下也能直接跑测试。
enum NavigationPanelMetrics {
    /// 剩余分钟：四舍五入到整分钟，最少 0。
    static func remainingMinutes(seconds: TimeInterval) -> Int {
        max(0, Int((seconds / 60).rounded()))
    }

    /// 到达时刻 = 现在 + 取整后的剩余分钟，保证中间一列与到达时刻一致。
    static func arrivalDate(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> Date {
        calendar.date(byAdding: .minute, value: remainingMinutes(seconds: remainingSeconds), to: now) ?? now
    }

    /// 24 小时制「17:14」。
    static func arrivalText(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> String {
        let date = arrivalDate(now: now, remainingSeconds: remainingSeconds, calendar: calendar)
        return String(format: "%02d:%02d",
                      calendar.component(.hour, from: date),
                      calendar.component(.minute, from: date))
    }

    /// 一位小数的公里数，如「3.7」。
    static func kilometersText(meters: Double) -> String {
        String(format: "%.1f", max(0, meters) / 1_000)
    }

    static func arrivalLabel(
        now: Date,
        remainingSeconds: TimeInterval,
        calendar: Calendar = .current
    ) -> String {
        "预计 \(arrivalText(now: now, remainingSeconds: remainingSeconds, calendar: calendar)) 到达"
    }

    static func minutesLabel(seconds: TimeInterval) -> String {
        "\(remainingMinutes(seconds: seconds)) 分钟"
    }

    static func kilometersLabel(meters: Double) -> String {
        "\(kilometersText(meters: meters)) 公里"
    }

    /// 读数里的剩余距离只算路线内那一段：
    /// 偏航后人离路线越来越远，`distanceRemaining` 会涨过全程，
    /// 公里继续涨、分钟却封在全程时长，读数就成了「32 分钟走 12.9 公里」。
    /// 离线多出来的那段交给「请返回原路线」那张卡说，不进读数。
    /// 没有路线时按实际剩余报，不凭空归零。
    static func remainingDistance(routeDistance: Double, distanceRemaining: Double) -> Double {
        let remaining = max(0, distanceRemaining)
        guard routeDistance > 0 else { return remaining }
        return min(routeDistance, remaining)
    }

    /// 剩余时长：按路线内的剩余距离占全程的比例换算；数据缺失时为 0。
    static func remainingSeconds(
        routeDuration: TimeInterval,
        distanceRemaining: Double,
        routeDistance: Double
    ) -> TimeInterval {
        guard routeDuration > 0, routeDistance > 0 else { return 0 }
        let share = remainingDistance(routeDistance: routeDistance, distanceRemaining: distanceRemaining)
            / routeDistance
        return routeDuration * min(1, share)
    }
}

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

/// 导航面板的收起 / 展开：点抓手切换，拖动够远或甩得够快才切换。
enum NavigationPanelState: Equatable, Sendable {
    case collapsed
    case expanded

    /// 拖过 40pt 才算方向明确；更短的拖动按原状态。
    static let dragThreshold: Double = 40

    var isExpanded: Bool { self == .expanded }

    mutating func toggle() {
        self = isExpanded ? .collapsed : .expanded
    }

    /// 松手时的目标状态。有预测终点时以它为准（覆盖快速轻拂）。
    static func afterDrag(
        from state: NavigationPanelState,
        translation: Double,
        predictedEnd: Double? = nil
    ) -> NavigationPanelState {
        let distance = predictedEnd ?? translation
        if distance <= -dragThreshold { return .expanded }
        if distance >= dragThreshold { return .collapsed }
        return state
    }
}

/// 长按结束的状态机：按下 → 1 秒完成；不到 0.3 秒松手算单击。
struct HoldToEndMachine: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case pressing(startedAt: Date)
        case completed
    }

    enum Event: Equatable, Sendable {
        case began
        /// 按满 1 秒：给一次成功触感并结束。
        case completed
        /// 松手但没到 1 秒：填充回退，不结束。
        case cancelled
        /// 单击（不到 0.3 秒）：浮提示，不结束、不触感。
        case tap
        case ignored
    }

    static let holdSeconds: TimeInterval = 1
    static let tapSeconds: TimeInterval = 0.3
    static let releaseSeconds: TimeInterval = 0.15

    private(set) var phase: Phase = .idle

    var isPressing: Bool {
        if case .pressing = phase { return true }
        return false
    }

    var isCompleted: Bool { phase == .completed }

    mutating func press(at date: Date) -> Event {
        guard phase == .idle else { return .ignored }
        phase = .pressing(startedAt: date)
        return .began
    }

    mutating func update(at date: Date) -> Event {
        guard case let .pressing(startedAt) = phase else { return .ignored }
        guard date.timeIntervalSince(startedAt) >= Self.holdSeconds else { return .ignored }
        phase = .completed
        return .completed
    }

    mutating func release(at date: Date) -> Event {
        guard case let .pressing(startedAt) = phase else { return .ignored }
        guard date.timeIntervalSince(startedAt) < Self.holdSeconds else {
            phase = .completed
            return .completed
        }
        phase = .idle
        return date.timeIntervalSince(startedAt) < Self.tapSeconds ? .tap : .cancelled
    }

    mutating func reset() {
        phase = .idle
    }
}

/// 导航地图镜头：跟随（大比例尺跟着人走）、总览（剩余路线全段）、手动（用户拖过或缩放过）。
/// 定位按钮在跟随与总览之间切换；手动后停手 8 秒自动回到跟随。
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

// 1.3 评审遗留：本文件同时放着镜头状态机、总览取景与转向文案三件事，职责过多，待拆成三个文件。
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
    /// 终点圆点的半径（外径 18）。底边距要多留这一截，否则南北向长路线按高凑满时，
    /// 圆点的下半 9 点会压进面板里——只剩 21 点可见，设计下限是 30。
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

/// 转向卡的两段文字：上段是转向动作，下段是路名。都从既有导航步骤的中文指令里取。
struct NavigationTurnText: Equatable, Sendable {
    let action: String
    let road: String?

    init(action: String, road: String?) {
        self.action = action
        self.road = road
    }

    /// 「右转进入福州路」→ 右转 / 福州路；取最后一个「进入」或「转入」。拆不出路名时整句留在上段。
    init(instruction: String) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let marks = ["进入", "转入"].compactMap { text.range(of: $0, options: .backwards) }
        guard let mark = marks.max(by: { $0.lowerBound < $1.lowerBound }) else {
            self.init(action: text, road: nil)
            return
        }
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let action = text[..<mark.lowerBound].trimmingCharacters(in: trim)
        let road = text[mark.upperBound...].trimmingCharacters(in: trim)
        guard !action.isEmpty, !road.isEmpty else {
            self.init(action: text, road: nil)
            return
        }
        self.init(action: action, road: road)
    }

    /// 左右转用 arrow.turn.up.right / left，其余直行 arrow.up。
    /// 系统给的指令语言跟着设备走，中英文都要认；`arrow.turn.up` 不是 SF Symbol，画不出来。
    static func symbol(for instruction: String) -> String {
        if instruction.contains("右") || instruction.localizedCaseInsensitiveContains("right") {
            return "arrow.turn.up.right"
        }
        if instruction.contains("左") || instruction.localizedCaseInsensitiveContains("left") {
            return "arrow.turn.up.left"
        }
        return "arrow.up"
    }
}

/// 地图上的起点和终点圆点。外径固定 18，白描边算在外径里，加描边点不会变大。
enum EndpointDotStyle {
    static let diameter: Double = 18
    /// 起点在规划页当中心图钉的落点用，描边粗一点才压得住。
    static let originBorder: Double = 3
    /// 终点是导航里的目的地，描边细一点，跟位置点的蓝点同一档。
    static let destinationBorder: Double = 1.5
    /// 白描边压在白色路面上对比只有 1.34:1，等于看不见（12-09 Colo 实测），
    /// 这件事交给阴影：半径 0.5 在图上量不出来，改 2.5、黑 12%。
    static let shadowRadius: Double = 2.5
    static let shadowOpacity: Double = 0.12
    static let shadowOffsetY: Double = 1
    static let destinationHasShadow = true
    static let originHasShadow = false

    static func cornerRadius(for diameter: Double) -> Double { diameter / 2 }
}
