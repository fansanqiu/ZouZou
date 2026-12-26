@preconcurrency import CoreLocation
import Foundation
import Observation
import os

/// 导航调试日志，供模拟器回放路线（`xcrun simctl location … start`）。
/// runbuild 的归档是 Release 配置，所以不用 #if DEBUG，而是默认关闭、用环境变量或启动参数 `ZZ_NAV_LOG=1` 打开。
enum NavigationLog {
    static let isEnabled: Bool = {
        let info = ProcessInfo.processInfo
        return info.environment["ZZ_NAV_LOG"] == "1" || info.arguments.contains("ZZ_NAV_LOG=1")
    }()
    private static let logger = Logger(subsystem: "com.sanqiu.routeplanner", category: "nav")

    /// 统一日志单条约 1 KB 就会截断：每行最多 25 个点（25 × 22 字节 ≈ 550 字节）。
    static let pointsPerLine = 25

    /// 分段：`ZZROUTE <i>/<n> <lat>,<lon> <lat>,<lon> ...`，i 从 1 起，6 位小数。
    static func routeLines(_ coordinates: [Coordinate]) -> [String] {
        let count = max(1, (coordinates.count + pointsPerLine - 1) / pointsPerLine)
        return (0..<count).map { chunk in
            let points = coordinates.dropFirst(chunk * pointsPerLine).prefix(pointsPerLine)
                .map { String(format: "%.6f,%.6f", $0.latitude, $0.longitude) }
            return (["ZZROUTE \(chunk + 1)/\(count)"] + points).joined(separator: " ")
        }
    }

    static func updateLine(travelled: Double, remaining: Double, far: Bool, state: NavigationState) -> String {
        String(format: "ZZNAV travelled=%.0f remaining=%.0f far=%@ state=%@",
               travelled, remaining, far ? "true" : "false", "\(state)")
    }

    static func route(_ coordinates: [Coordinate]) {
        guard isEnabled else { return }
        // 同一条路线的各段连续写出。
        for line in routeLines(coordinates) {
            logger.notice("\(line, privacy: .public)")
        }
    }

    static func update(travelled: Double, remaining: Double, far: Bool, state: NavigationState) {
        guard isEnabled else { return }
        let line = updateLine(travelled: travelled, remaining: remaining, far: far, state: state)
        logger.notice("\(line, privacy: .public)")
    }
}

enum NavigationState: Equatable, Sendable {
    case idle
    case navigating
    /// 引导返回：小偏航时提示返回原路线，暂停转向播报，不重算。
    case guidingBack
    case rerouting
    case arrived
}

/// 导航中沿当前路线前进到的精确投影点，用于把路线拆分为「已走过」和「未走过」两段。
struct NavigationRouteProgress: Equatable, Sendable {
    let segmentIndex: Int
    let segmentFraction: Double
    let splitCoordinate: Coordinate

    func isAheadOf(_ other: NavigationRouteProgress) -> Bool {
        segmentIndex > other.segmentIndex
            || (segmentIndex == other.segmentIndex && segmentFraction > other.segmentFraction)
    }
}

struct RouteSplit: Equatable, Sendable {
    let passed: [Coordinate]
    let remaining: [Coordinate]
}

struct NavigationPosition: Equatable, Sendable {
    let shapeIndex: Int
    let routeProgress: NavigationRouteProgress
    let distanceFromRouteMeters: Double
    let distanceRemainingMeters: Double
    let distanceToNextStepMeters: Double?
}

enum NavigationGeometry {
    /// 开始半径（米）：当前位置离路线起点不超过它才能开始导航。
    static let maximumStartDistance: Double = 200
    static let offRouteDistance: Double = 60
    /// 大偏航半径（米）：偏出去这么多就不只是提示返回，而是重算路线。
    static let majorDeviationDistance: Double = 200
    /// 到达半径：离终点（绕圈即起点）不超过 30 米。
    static let arrivalRadius: Double = 30
    /// 绕圈到达：实际走过的距离至少是路线的 80%。
    static let loopArrivalShare: Double = 0.8
    /// 绕圈到达：途中至少离开过起点这么远。
    static let loopLeaveDistance: Double = 100
    /// 开始导航后这么久之内不判到达。
    static let minimumArrivalSeconds: TimeInterval = 10
    /// 匹配路线位置时，超前于当前进度这么多米之后的路段要加罚，免得绕圈起点被认成终点。
    static let lookAheadFreeMeters: Double = 100
    static let lookAheadPenaltyPerMeter: Double = 0.1

    static func canStart(at location: Coordinate, routeOrigin: Coordinate) -> Bool {
        location.distance(to: routeOrigin) <= maximumStartDistance
    }

    static func position(
        of location: Coordinate,
        on route: RouteCandidate,
        after minimumShapeIndex: Int = 0,
        nextStepIndex: Int? = nil
    ) -> NavigationPosition? {
        guard route.coordinates.count > 1 else { return nil }
        let coordinates = route.coordinates
        let cumulative = cumulativeDistances(coordinates)
        let start = min(max(0, minimumShapeIndex), coordinates.count - 2)
        var bestIndex = start
        var bestSegmentIndex = start
        var bestSegmentFraction = 0.0
        var bestProgress = cumulative[start]
        var bestDistance = Double.greatestFiniteMagnitude

        // ponytail: a linear scan is sufficient for personal routes; use a spatial index if measured route sizes make this slow.
        var bestScore = Double.greatestFiniteMagnitude
        // 进度单调：只从上次匹配点（回退 10 个点的窗口）往后找；超前太多的路段加罚
        // （斜率 0.1 < 1，真正走到那里时距离差总能盖过罚分），绕圈的起点不会被认成终点。
        for index in start..<(coordinates.count - 1) {
            let projection = project(location, onto: coordinates[index], and: coordinates[index + 1])
            let progress = cumulative[index] + projection.fraction * (cumulative[index + 1] - cumulative[index])
            let ahead = max(0, progress - cumulative[start] - lookAheadFreeMeters)
            let score = projection.distance + ahead * lookAheadPenaltyPerMeter
            if score < bestScore {
                bestScore = score
                bestDistance = projection.distance
                bestIndex = projection.fraction < 0.5 ? index : index + 1
                bestSegmentIndex = index
                bestSegmentFraction = projection.fraction
                bestProgress = progress
            }
        }

        let a = coordinates[bestSegmentIndex]
        let b = coordinates[bestSegmentIndex + 1]
        let splitCoordinate = Coordinate(
            latitude: a.latitude + (b.latitude - a.latitude) * bestSegmentFraction,
            longitude: a.longitude + (b.longitude - a.longitude) * bestSegmentFraction
        )
        let routeProgress = NavigationRouteProgress(
            segmentIndex: bestSegmentIndex,
            segmentFraction: bestSegmentFraction,
            splitCoordinate: splitCoordinate
        )

        let stepDistance = nextStepIndex.map {
            max(0, cumulative[min(max(0, $0), coordinates.count - 1)] - bestProgress)
        }
        return NavigationPosition(
            shapeIndex: bestIndex,
            routeProgress: routeProgress,
            distanceFromRouteMeters: bestDistance,
            distanceRemainingMeters: max(0, cumulative.last! - bestProgress),
            distanceToNextStepMeters: stepDistance
        )
    }

    /// 每一步导航步骤的距离（米），与 `navigationSteps` 一一对应：
    /// 从本步在几何上的位置沿路线走到下一步的位置；最后一步走到路线终点。
    static func stepDistances(on route: RouteCandidate) -> [Double] {
        guard let steps = route.navigationSteps, !steps.isEmpty, route.coordinates.count > 1 else { return [] }
        let cumulative = cumulativeDistances(route.coordinates)
        let progress = { (index: Int) in cumulative[min(max(0, index), cumulative.count - 1)] }
        return steps.indices.map { index in
            let end = index + 1 < steps.count ? progress(steps[index + 1].shapeIndex) : cumulative.last!
            return max(0, end - progress(steps[index].shapeIndex))
        }
    }

    /// 按当前投影进度把路线折线拆分为「已走过」与「未走过」两段，在投影点无缝衔接。
    static func split(coordinates: [Coordinate], at progress: NavigationRouteProgress?) -> RouteSplit {
        guard coordinates.count >= 2, let progress else {
            return RouteSplit(passed: [], remaining: coordinates)
        }
        let segment = min(max(0, progress.segmentIndex), coordinates.count - 2)
        let fraction = min(1, max(0, progress.segmentFraction))
        let splitPoint = progress.splitCoordinate

        var passed = Array(coordinates[0...segment])
        if fraction > 0, passed.last != splitPoint {
            passed.append(splitPoint)
        }
        if passed.count < 2 {
            passed = []
        }

        var remaining: [Coordinate] = []
        if fraction < 1 {
            remaining.append(splitPoint)
        }
        let tailStart = segment + 1
        if tailStart < coordinates.count {
            if remaining.last == coordinates[tailStart] {
                remaining.append(contentsOf: coordinates[(tailStart + 1)...])
            } else {
                remaining.append(contentsOf: coordinates[tailStart...])
            }
        }
        if remaining.count < 2 {
            remaining = []
        }
        return RouteSplit(passed: passed, remaining: remaining)
    }

    private static func cumulativeDistances(_ coordinates: [Coordinate]) -> [Double] {
        var result = Array(repeating: 0.0, count: coordinates.count)
        for index in 1..<coordinates.count {
            result[index] = result[index - 1] + coordinates[index - 1].distance(to: coordinates[index])
        }
        return result
    }

    private static func project(_ point: Coordinate, onto start: Coordinate, and end: Coordinate) -> (distance: Double, fraction: Double) {
        let latitudeScale = 111_320.0
        let longitudeScale = latitudeScale * cos(point.latitude * .pi / 180)
        let ax = (start.longitude - point.longitude) * longitudeScale
        let ay = (start.latitude - point.latitude) * latitudeScale
        let bx = (end.longitude - point.longitude) * longitudeScale
        let by = (end.latitude - point.latitude) * latitudeScale
        let dx = bx - ax
        let dy = by - ay
        let lengthSquared = dx * dx + dy * dy
        let fraction = lengthSquared == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / lengthSquared))
        return (hypot(ax + fraction * dx, ay + fraction * dy), fraction)
    }
}

/// 导航面板：「换一条」只在展开的面板里出现。
enum NavigationPanelPolicy {
    static func showsRefresh(isExpanded: Bool, state: NavigationState) -> Bool {
        guard isExpanded else { return false }
        return state == .navigating || state == .guidingBack
    }
}

/// 重算器：按规划请求返回一条路线。期望总耗时为 0 表示剩余目标时长已用完，只要直达路线。
typealias NavigationRerouter = @Sendable (RoutePlanRequest) async throws -> RouteCandidate

@MainActor
@Observable
final class NavigationController: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var state: NavigationState = .idle
    private(set) var route: RouteCandidate?
    private(set) var origin: Coordinate?
    private(set) var destination: Place?
    var language: AppLanguage = .simplifiedChinese
    private var currentManeuver: String?
    var currentInstruction: String {
        switch state {
        case .idle: ""
        case .arrived: arrivalInstruction
        default: currentManeuver ?? language.navigationString("nav.continue", "沿路线继续")
        }
    }

    var hasCurrentManeuver: Bool { currentManeuver != nil && state == .navigating }

    private var arrivalInstruction: String {
        language.navigationString("nav.arrived", "已到达目的地")
    }
    private(set) var distanceToNextStep: Double?
    private(set) var distanceRemaining: Double = 0
    /// 当前沿路线已走到的精确投影位置；地图用它把路线分为已走过和未走过两段。
    private(set) var routeProgress: NavigationRouteProgress?
    /// 实际走过的距离（定位累加），小结用它。
    var travelledDistance: Double { travelledDistanceMeters }
    /// 当前定位离路线的距离；只在引导返回时用于界面展示。
    private(set) var distanceFromRoute: Double?
    /// 隐藏地图：不画路线、不播转向，只继续计时与定位。
    var isMapHidden = false
    var lastSpokenText = ""
    /// 到达次数：同一次导航只会是 0 或 1，结束卡只出现一次。
    private(set) var arrivalCount = 0
    /// 「换一条」正在请求路线。
    var isRefreshingRoute = false
    /// 最近一次「换一条」的结果；失败时面板里显示它的那一行字。
    var refreshOutcome: RouteRefreshOutcome?
    /// 记住的候选路线条数（含当前路线）；导航开始、结束或到达后为 0。
    var recentRouteCount: Int { recentRouteSignatures.count }
    /// 每次「换一条」出结果递增，界面用它触发震动。
    var refreshFeedbackID = 0
    /// 面板里「换一条」失败的那一行字；成功、重新换或结束后为 nil。
    var refreshMessage: String? { refreshOutcome?.effects(in: language).panelMessage }
    private var failure: Failure?

    private enum Failure {
        case locationUnavailable, startTooFar, noRoute, audioInitialization, reroute, locationUpdateFailed
    }

    var errorMessage: String? {
        switch failure {
        case .none: nil
        case .locationUnavailable: language.navigationString("nav.error.locationWaiting", "正在等待当前位置。")
        case .startTooFar:
            language.navigationString("nav.error.startDistance", "请先到达路线起点 \(Int(NavigationGeometry.maximumStartDistance)) 米范围内。")
        case .noRoute: language.navigationString("nav.error.noRoute", "当前条件下没有可用路线。")
        case .audioInitialization: language.navigationString("nav.error.audio", "语音播放初始化失败。")
        case .reroute: language.navigationString("nav.error.reroute", "路线重算失败。")
        case .locationUpdateFailed: AppError.locationUpdateFailed.description(language: language)
        }
    }

    @ObservationIgnored private let locationManager = CLLocationManager()
    /// 播报：音量档位、音频会话、打断恢复都在它里面；界面上的音量按钮直接用它。
    @ObservationIgnored let announcer: VoiceAnnouncer
    @ObservationIgnored let rerouter: NavigationRerouter
    @ObservationIgnored private let usesSystemServices: Bool
    @ObservationIgnored private var steps: [NavigationStep] = []
    @ObservationIgnored private var routeSpeechLanguage: String?
    @ObservationIgnored var activity: Activity?
    @ObservationIgnored var pace: Pace?
    @ObservationIgnored var targetDuration: TimeInterval = 0
    private(set) var startedAt: Date?
    @ObservationIgnored private var progressShapeIndex = 0
    @ObservationIgnored private var nextStepIndex = 0
    @ObservationIgnored private var promptLevel = 0
    @ObservationIgnored var lastLocation: Coordinate?
    @ObservationIgnored private var travelledDistanceMeters: Double = 0
    /// 实际走过的轨迹点（定位原样收，写历史前再按间距抽样）；隐藏地图期间也继续收。
    @ObservationIgnored private(set) var travelledCoordinates: [Coordinate] = []
    @ObservationIgnored private var hasBeenFarFromStart = false
    /// 出发点与是否绕圈：重算会换掉 origin/route，绕圈规则仍按最初的起点和整圈长度算。
    @ObservationIgnored var tripStart: Coordinate?
    @ObservationIgnored var loopDistance: Double?
    @ObservationIgnored private var offRouteUpdates = 0
    @ObservationIgnored private var majorDeviationUpdates = 0
    @ObservationIgnored private var onRouteUpdates = 0
    @ObservationIgnored private var lastGuidanceAt: Date?
    @ObservationIgnored private var guidingBackSince: Date?
    @ObservationIgnored var lastRerouteAt: Date?
    @ObservationIgnored private var rerouteTask: Task<Void, Never>?
    /// 最近的候选路线签名（含当前路线），最多 5 条；「换一条」要避开它们。
    @ObservationIgnored var recentRouteSignatures: [String] = []
    /// 每次「换一条」开始、导航开始或结束时递增；过期的结果不再写入状态。
    @ObservationIgnored var refreshGeneration = 0
    /// 每次取消或发起重算递增；旧任务结束时只在代数一致时才清理引用、写入状态。
    @ObservationIgnored private var rerouteGeneration = 0
    /// 过场挂载导航时延后到起波后执行的开场语音与音频会话激活，避免切换瞬间阻塞主线程。
    @ObservationIgnored private var pendingInitialAnnouncement: (() -> Void)?
    @ObservationIgnored private var deferredAnnouncementTask: Task<Void, Never>?

    init(
        usesSystemServices: Bool = true,
        announcer: VoiceAnnouncer? = nil,
        rerouter: @escaping NavigationRerouter = { request in
            try await RoutePlanner().plan(request).recommended
        }
    ) {
        self.usesSystemServices = usesSystemServices
        self.rerouter = rerouter
        self.announcer = announcer ?? (usesSystemServices ? .system() : .silent())
        super.init()
        if usesSystemServices { self.announcer.observeInterruptions() }
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 5
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    var isActive: Bool { state != .idle }
    var isMoving: Bool { state == .navigating || state == .guidingBack || state == .rerouting }
    /// 当前定位（最近一次有效定位）；隐藏地图的指针用它算方位。
    var currentLocation: Coordinate? { lastLocation }
    /// 已走到的路线点下标；总览只框还没走过的那一段。
    var passedShapeIndex: Int { progressShapeIndex }

    func start(
        context: NavigationContext,
        currentLocation: Coordinate?,
        now: Date = .now,
        defersInitialAnnouncement: Bool = false
    ) {
        guard let currentLocation else {
            failure = .locationUnavailable
            return
        }
        guard NavigationGeometry.canStart(at: currentLocation, routeOrigin: context.origin) else {
            failure = .startTooFar
            return
        }
        guard context.route.coordinates.count > 1 else {
            failure = .noRoute
            return
        }

        cancelReroute()
        resetRefresh()
        deferredAnnouncementTask?.cancel()
        deferredAnnouncementTask = nil
        pendingInitialAnnouncement = nil
        arrivalCount = 0
        route = context.route
        origin = context.origin
        destination = context.destination
        activity = context.activity
        pace = context.pace
        targetDuration = context.targetDurationSeconds
        isMapHidden = false
        loadSteps(from: context.route)
        startedAt = now
        progressShapeIndex = 0
        routeProgress = nil
        nextStepIndex = min(1, max(0, steps.count - 1))
        promptLevel = 0
        lastLocation = currentLocation
        travelledDistanceMeters = 0
        travelledCoordinates = []
        hasBeenFarFromStart = false
        tripStart = context.origin
        loopDistance = context.isLoop ? context.route.distanceMeters : nil
        resetDeviation()
        distanceRemaining = context.route.distanceMeters
        currentManeuver = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].maneuverInstruction : nil
        // 出发时就按当前位置算好下一步距离：导航挂载后的第一帧转向卡就带距离行，
        // 不必等第一次定位回调再补，避免卡片高度和下方指南针跳一下。
        let nextShapeIndex = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].shapeIndex : nil
        distanceToNextStep = NavigationGeometry.position(
            of: currentLocation,
            on: context.route,
            nextStepIndex: nextShapeIndex
        )?.distanceToNextStepMeters
        state = .navigating
        if usesSystemServices {
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.showsBackgroundLocationIndicator = true
            locationManager.startUpdatingLocation()
        }
        let firstStep = steps.first
        let activityForSpeech = context.activity
        let triggerInitialAnnouncement: @MainActor () -> Void = { [weak self] in
            guard let self, self.isActive else { return }
            do {
                try self.announcer.prepareForAnnouncements()
            } catch {
                self.failure = .audioInitialization
            }
            if firstStep?.kind == .syntheticStart {
                self.speak(self.language.navigationStart(for: activityForSpeech))
            } else if let instruction = firstStep?.maneuverInstruction {
                self.speakManeuver(instruction)
            } else {
                self.speak(self.language.navigationString("nav.start", "开始导航"))
            }
        }
        if defersInitialAnnouncement {
            pendingInitialAnnouncement = triggerInitialAnnouncement
        } else {
            triggerInitialAnnouncement()
        }
        NavigationLog.route(context.route.coordinates)
        rememberRoute(context.route)
    }

    /// 过场起波后再触发音频会话激活与开场语音，避开遮罩切页阶段的主线程阻塞。
    func beginDeferredInitialAnnouncement() {
        guard let action = pendingInitialAnnouncement else { return }
        pendingInitialAnnouncement = nil
        deferredAnnouncementTask?.cancel()
        deferredAnnouncementTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled, self?.isActive == true else { return }
            action()
        }
    }

    func stop(preservingArrivalAnnouncement: Bool = false) {
        deferredAnnouncementTask?.cancel()
        deferredAnnouncementTask = nil
        pendingInitialAnnouncement = nil
        cancelReroute()
        resetRefresh()
        arrivalCount = 0
        if usesSystemServices {
            locationManager.stopUpdatingLocation()
        }
        if !preservingArrivalAnnouncement || state != .arrived { announcer.finish() }
        state = .idle
        startedAt = nil
        route = nil
        origin = nil
        destination = nil
        isMapHidden = false
        lastLocation = nil
        travelledDistanceMeters = 0
        travelledCoordinates = []
        hasBeenFarFromStart = false
        tripStart = nil
        loopDistance = nil
        currentManeuver = nil
        routeSpeechLanguage = nil
        distanceToNextStep = nil
        distanceRemaining = 0
        progressShapeIndex = 0
        routeProgress = nil
        resetDeviation()
    }

    private func cancelReroute() {
        rerouteTask?.cancel()
        rerouteTask = nil
        rerouteGeneration += 1
    }

    private func resetDeviation() {
        offRouteUpdates = 0
        majorDeviationUpdates = 0
        onRouteUpdates = 0
        lastGuidanceAt = nil
        guidingBackSince = nil
        distanceFromRoute = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 else { return }
        update(
            location: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            now: location.timestamp
        )
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        failure = .locationUpdateFailed
    }

    func update(location: Coordinate, now: Date = .now) {
        guard state == .navigating || state == .guidingBack, let route, let tripStart else { return }
        defer {
            NavigationLog.update(
                travelled: travelledDistanceMeters, remaining: distanceRemaining,
                far: hasBeenFarFromStart, state: state
            )
        }

        // 实际走过的距离与轨迹：逐次定位累加（定位已按精度 ≤50 米、5 米间隔过滤）。
        if let lastLocation { travelledDistanceMeters += location.distance(to: lastLocation) }
        travelledCoordinates.append(location)
        lastLocation = location

        // 隐藏地图：只继续计时与定位，不做路线匹配、不播转向、不判到达。
        if isMapHidden { return }

        // 绕圈：是否离开过起点 100 米以上。
        if location.distance(to: tripStart) > NavigationGeometry.loopLeaveDistance { hasBeenFarFromStart = true }

        let nextShapeIndex = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].shapeIndex : nil
        guard let position = NavigationGeometry.position(
            of: location,
            on: route,
            after: max(0, progressShapeIndex - 10),
            nextStepIndex: nextShapeIndex
        ) else { return }

        let offset = position.distanceFromRouteMeters
        distanceFromRoute = offset
        if offset <= NavigationGeometry.offRouteDistance {
            progressShapeIndex = max(progressShapeIndex, position.shapeIndex)
            if let current = routeProgress {
                if position.routeProgress.isAheadOf(current) {
                    routeProgress = position.routeProgress
                }
            } else {
                routeProgress = position.routeProgress
            }
        }
        distanceRemaining = position.distanceRemainingMeters
        distanceToNextStep = position.distanceToNextStepMeters

        if let reachableEnd = route.coordinates.last, shouldArrive(at: location, destination: reachableEnd,
                                         route: route, remaining: position.distanceRemainingMeters, now: now) {
            arrive()
            return
        }
        checkDeviation(offset: offset, location: location, now: now)
    }
    
    /// 到达判断。开始后 10 秒内、没动过时都不算到达。
    /// 绕圈（设计 §7）：回到起点 30 米内，且实际走过 ≥ 路线 80%，且曾离开起点 100 米以上。
    /// 点到点：终点 30 米内，且沿路线的进度过半。
    private func shouldArrive(
        at location: Coordinate, destination: Coordinate,
        route: RouteCandidate, remaining: Double, now: Date
    ) -> Bool {
        guard elapsedTime(at: now) >= NavigationGeometry.minimumArrivalSeconds,
              travelledDistanceMeters > 0,
              location.distance(to: destination) <= NavigationGeometry.arrivalRadius else { return false }
        if let loopDistance {
            return hasBeenFarFromStart
                && travelledDistanceMeters >= loopDistance * NavigationGeometry.loopArrivalShare
        }
        return remaining < route.distanceMeters / 2
    }

    /// 偏航判断与转向播报（到达判断之后）。
    private func checkDeviation(offset: Double, location: Coordinate, now: Date) {
        if offset > NavigationGeometry.offRouteDistance {
            offRouteUpdates += 1
            onRouteUpdates = 0
            majorDeviationUpdates = offset > NavigationGeometry.majorDeviationDistance ? majorDeviationUpdates + 1 : 0
            let guidedTooLong = guidingBackSince.map { now.timeIntervalSince($0) >= 120 } ?? false
            if majorDeviationUpdates >= 2 || guidedTooLong,
               lastRerouteAt.map({ now.timeIntervalSince($0) >= 30 }) ?? true {
                reroute(from: location, now: now)
            } else if offRouteUpdates >= 2 {
                guideBack(distance: offset, now: now)
            }
            return
        }
        offRouteUpdates = 0
        majorDeviationUpdates = 0
        if state == .guidingBack {
            onRouteUpdates += 1
            guard onRouteUpdates >= 2 else { return }
            state = .navigating
            onRouteUpdates = 0
            lastGuidanceAt = nil
            guidingBackSince = nil
            speak(language.navigationString("nav.backOnRoute", "已回到路线"))
            return
        }
        updatePrompt(distance: distanceToNextStep)
    }

    private func guideBack(distance: Double, now: Date) {
        if state != .guidingBack { guidingBackSince = now }
        state = .guidingBack
        if let lastGuidanceAt, now.timeIntervalSince(lastGuidanceAt) < 30 { return }
        lastGuidanceAt = now
        let meters = Int((distance / 10).rounded()) * 10
        speak(language.navigationString("nav.offRoute", "已偏离路线，请返回，约 \(meters) 米"))
    }

    private func updatePrompt(distance: Double?) {
        guard !isMapHidden else { return }
        guard let distance, steps.indices.contains(nextStepIndex) else { return }
        guard let instruction = steps[nextStepIndex].maneuverInstruction else {
            nextStepIndex += 1
            distanceToNextStep = nil
            return
        }
        currentManeuver = instruction
        if distance <= 15 {
            speakManeuver(instruction)
            nextStepIndex += 1
            promptLevel = 0
            distanceToNextStep = nil
        } else if distance <= 50, promptLevel < 2 {
            speakDistance(50, instruction: instruction)
            promptLevel = 2
        } else if distance <= 200, promptLevel < 1 {
            speakDistance(200, instruction: instruction)
            promptLevel = 1
        }
    }

    private func reroute(from location: Coordinate, now: Date) {
        guard !isRefreshingRoute else { return }
        guard rerouteTask == nil, let destination, let activity, let pace, startedAt != nil else { return }
        state = .rerouting
        lastRerouteAt = now
        speak(language.navigationString("nav.speech.rerouting", "已偏离路线，正在重算路线"))
        // 剩余目标时长不大于零时传 0：重算器只请求直达路线（期望总耗时不超过直达耗时时不生成中间点）。
        let remainingTarget = max(0, targetDuration - elapsedTime(at: now))
        let forcesPointToPoint = loopDistance == nil
        // A point-to-point session reroutes to the reachable end of its current path, not an off-road POI.
        let rerouteDestination = forcesPointToPoint ? (route?.coordinates.last ?? destination.coordinate) : destination.coordinate
        rerouteGeneration += 1
        let generation = rerouteGeneration
        rerouteTask = Task { [weak self] in
            guard let self else { return }
            defer { if rerouteGeneration == generation { rerouteTask = nil } }
            do {
                let newRoute = try await rerouter(RoutePlanRequest(
                    origin: location,
                    destination: rerouteDestination,
                    activity: activity,
                    pace: pace,
                    targetDuration: remainingTarget,
                    forcesPointToPoint: forcesPointToPoint
                ))
                guard rerouteGeneration == generation, state == .rerouting else { return }
                applyRerouted(newRoute, origin: location, activity: activity)
                if remainingTarget == 0 {
                    speak(language.navigationString("nav.reroute.fastest", "已超出计划时长，改为最快路线"))
                } else {
                    if let instruction = steps.first?.maneuverInstruction {
                        speakManeuver(instruction, prefix: language.navigationString("nav.reroute.updated", "路线已更新。"))
                    } else {
                        speak(language.navigationString("nav.reroute.continue", "路线已更新。继续沿路线前进"))
                    }
                }
            } catch is CancellationError {
            } catch {
                guard rerouteGeneration == generation, state == .rerouting else { return }
                state = .guidingBack
                if guidingBackSince == nil { guidingBackSince = now }
                failure = .reroute
                speak(language.navigationString("nav.reroute.failed", "路线重算失败，请返回原路线"))
            }
        }
    }

    func applyRerouted(_ newRoute: RouteCandidate, origin: Coordinate, activity: Activity) {
        route = newRoute
        rememberRoute(newRoute)
        self.origin = origin
        loadSteps(from: newRoute)
        progressShapeIndex = 0
        routeProgress = nil
        nextStepIndex = min(1, max(0, steps.count - 1))
        promptLevel = 0
        resetDeviation()
        distanceRemaining = newRoute.distanceMeters
        NavigationLog.route(newRoute.coordinates)
        distanceToNextStep = nil
        currentManeuver = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].maneuverInstruction : nil
        state = .navigating
    }

    private func arrive() {
        state = .arrived
        arrivalCount += 1
        // 到达后候选记录清空（下一次导航重新开始计数）。
        recentRouteSignatures = []
        distanceRemaining = 0
        distanceToNextStep = nil
        if usesSystemServices { locationManager.stopUpdatingLocation() }
        lastSpokenText = arrivalInstruction
        announcer.announceArrival(lastSpokenText, language: language.rawValue)
    }

    /// 已运动时长：开始导航至今的实际时间，未开始时为 0。
    func elapsedTime(at now: Date = .now) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, now.timeIntervalSince(startedAt))
    }

    func speak(_ text: String) {
        lastSpokenText = text
        announcer.announce(text, language: language.rawValue)
    }

    private func loadSteps(from route: RouteCandidate) {
        steps = route.navigationSteps ?? []
        routeSpeechLanguage = steps.lazy.compactMap { $0.maneuverInstruction.flatMap(SystemSpeechVoice.language) }.first
    }

    private func speakDistance(_ meters: Int, instruction: String) {
        let prefix = language.navigationString("nav.distance.ahead", "前方 \(meters) 米")
        let fullText = language.navigationString("nav.distance.instruction", "前方 \(meters) 米，\(instruction)")
        speakManeuver(instruction, prefix: prefix, combined: fullText)
    }

    private func speakManeuver(_ instruction: String, prefix: String? = nil, combined: String? = nil) {
        let appleLanguage = SystemSpeechVoice.language(of: instruction) ?? routeSpeechLanguage ?? language.rawValue
        guard let prefix else {
            lastSpokenText = instruction
            announcer.announce(instruction, language: appleLanguage)
            return
        }
        let text = combined ?? language.navigationString("nav.speech.followInstruction", "\(prefix)\(instruction)")
        lastSpokenText = text
        if SystemSpeechVoice.locale(for: appleLanguage) == SystemSpeechVoice.locale(for: language.rawValue) {
            announcer.announce(text, language: appleLanguage)
        } else {
            announcer.announce([(prefix, language.rawValue), (instruction, appleLanguage)])
        }
    }

    func clearError() {
        failure = nil
    }

    func waitForReroute() async {
        await rerouteTask?.value
    }
}
