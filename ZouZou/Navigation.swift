@preconcurrency import AVFoundation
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

struct NavigationPosition: Equatable, Sendable {
    let shapeIndex: Int
    let distanceFromRouteMeters: Double
    let distanceRemainingMeters: Double
    let distanceToNextStepMeters: Double?
}

enum NavigationGeometry {
    /// 开始半径（米）：当前位置离路线起点不超过它才能开始导航。
    static let maximumStartDistance: Double = 200
    static let offRouteDistance: Double = 60
    static let majorDeviationDistance: Double = 200
    /// 到达半径：离终点（绕圈即起点）不超过 30 米。
    static let arrivalRadius: Double = 30
    /// 绕圈到达：实际走过的距离至少是路线的 80%。
    static let loopArrivalShare: Double = 0.8
    /// 绕圈到达：途中至少离开过起点这么远。
    static let loopLeaveDistance: Double = 100
    /// 开始导航后这么久之内不判到达。
    static let minimumArrivalSeconds: TimeInterval = 10
    /// 定时往返回家半径：距起点 50 米内判按时到家（v25 §6）。
    static let timedTripHomeRadius: Double = 50
    /// 匹配路线位置时，超前于当前进度这么多米之后的路段要加罚，免得绕圈起点被认成终点。
    static let lookAheadFreeMeters: Double = 100
    static let lookAheadPenaltyPerMeter: Double = 0.1

    static func canStart(at location: Coordinate, routeOrigin: Coordinate) -> Bool {
        distance(from: location, to: routeOrigin) <= maximumStartDistance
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
                bestProgress = progress
            }
        }

        let stepDistance = nextStepIndex.map {
            max(0, cumulative[min(max(0, $0), coordinates.count - 1)] - bestProgress)
        }
        return NavigationPosition(
            shapeIndex: bestIndex,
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

    private static func cumulativeDistances(_ coordinates: [Coordinate]) -> [Double] {
        var result = Array(repeating: 0.0, count: coordinates.count)
        for index in 1..<coordinates.count {
            result[index] = result[index - 1] + distance(from: coordinates[index - 1], to: coordinates[index])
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

    private static func distance(from start: Coordinate, to end: Coordinate) -> Double {
        start.distance(to: end)
    }
}

/// 「换一条」的结果。成功：震动 + 语音；失败：震动 + 面板里一行字，从不弹 Alert。
enum RouteRefreshOutcome: Equatable, Sendable {
    /// 换成了另一条路线。
    case replaced
    /// 允许的时间已用完：目的地改为起点，回到起点即结束。
    case returningToStart
    case failed(RouteRefreshFailure)

    var effects: RouteRefreshEffects {
        switch self {
        case .replaced:
            RouteRefreshEffects(haptic: .success, spokenText: "已换一条路线", panelMessage: nil)
        case .returningToStart:
            RouteRefreshEffects(haptic: .success, spokenText: "时间到了，带你回起点", panelMessage: RouteRefresh.overtimeHint)
        case .failed(let failure):
            RouteRefreshEffects(haptic: .error, spokenText: nil, panelMessage: failure.message)
        }
    }
}

enum RouteRefreshFailure: Equatable, Sendable {
    /// 当前不能换路线（没在导航、定时往返、正在换或已到达）。
    case unavailable
    case locationUnavailable
    /// 5 次都没拿到可用的新路线（重复或起点离当前位置超过 200 米）。
    case noUsableRoute
    /// 路线服务本身出错。
    case serviceFailed

    var message: String {
        switch self {
        case .unavailable: "现在不能换路线"
        case .locationUnavailable: "还没定位到你，稍后再试"
        case .noUsableRoute: "附近暂时没有合适的新路线"
        case .serviceFailed: "换路线失败，请稍后再试"
        }
    }
}

struct RouteRefreshEffects: Equatable, Sendable {
    enum Haptic: Equatable, Sendable { case success, error }
    let haptic: Haptic
    /// 成功时播报的话；失败不播报。
    let spokenText: String?
    /// 面板里的那一行字：失败的原因，或回起点时的超时提示；普通成功为 nil。
    let panelMessage: String?
}

enum RouteRefresh {
    /// 每次「换一条」最多向路线服务要这么多次。
    static let maximumAttempts = 5
    /// 要避开的路线：当前路线 + 之前用过的最近 5 条，所以记住这么多条（含当前路线）。
    static let candidateMemory = 6
    /// 离起点（直线）不到这么多米，按第一次规划：总耗时与最初相同。
    static let nearStartDistance: Double = 200
    /// 剩余目标时长的下限（秒）：10 分钟。
    static let minimumRemainingSeconds: TimeInterval = 600
    /// 允许的时间用完后回起点时的提示。
    static let overtimeHint = "已超出计划时间，给你一条回起点的最近路线"
    /// 回到起点时的到达文案（不是「已到达目的地」）。
    static let returnedToStartText = "回到起点了"

    /// 当前位置离起点不到 200 米（严格小于）：按第一次规划。正好 200 米算「200 米以上」。
    static func isNearStart(distance: Double) -> Bool {
        distance < nearStartDistance
    }

    enum Plan: Equatable, Sendable {
        /// 不到 200 米：和最初一样的总耗时。
        case firstPlan(target: TimeInterval)
        /// 200 米以上：剩余目标 = 原计划 − 已用时，最少 10 分钟。
        case remaining(target: TimeInterval)
        /// 200 米以上且已用时不少于原计划：终点改为起点，目标 10 分钟。
        case returnToStart(target: TimeInterval)
    }

    static func plan(distanceFromStart: Double, elapsed: TimeInterval, originalDuration: TimeInterval) -> Plan {
        guard !isNearStart(distance: distanceFromStart) else { return .firstPlan(target: originalDuration) }
        let remaining = originalDuration - elapsed
        if remaining <= 0 { return .returnToStart(target: minimumRemainingSeconds) }
        return .remaining(target: max(remaining, minimumRemainingSeconds))
    }

    /// 新路线的起点离当前位置不超过 200 米（含 200 米）才可用。
    static func isStartUsable(distance: Double) -> Bool {
        distance <= NavigationGeometry.maximumStartDistance
    }

    enum Verdict: Equatable, Sendable {
        case usable
        /// 与最近的候选路线重复。
        case repeated
        /// 起点离当前位置超过 200 米（或路线没有几何）。
        case startTooFar
    }

    /// 判断一条候选路线能不能用：先看是否重复，再看起点离当前位置是否在 200 米内。
    static func evaluate(_ candidate: RouteCandidate, from location: Coordinate, excluding signatures: Set<String>) -> Verdict {
        guard candidate.coordinates.count > 1, let start = candidate.coordinates.first else { return .startTooFar }
        if signatures.contains(RoutePlanner.routeSignature(for: candidate)) { return .repeated }
        return isStartUsable(distance: location.distance(to: start)) ? .usable : .startTooFar
    }
}

/// 导航面板：「换一条」只在展开的面板里出现；定时往返没有路线，也没有它；已在回起点时不再换。
enum NavigationPanelPolicy {
    static func showsRefresh(isExpanded: Bool, isTimedTrip: Bool, isReturningToStart: Bool, state: NavigationState) -> Bool {
        guard isExpanded, !isTimedTrip, !isReturningToStart else { return false }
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
    private(set) var currentInstruction = ""
    private(set) var distanceToNextStep: Double?
    private(set) var distanceRemaining: Double = 0
    /// 实际走过的距离（定位累加），小结用它。
    var travelledDistance: Double { travelledDistanceMeters }
    /// 当前定位离路线的距离；只在引导返回时用于界面展示。
    private(set) var distanceFromRoute: Double?
    /// 定时往返（v25 §6）：导航中为 true；计时卡、往回走提醒、回家判定都用它。
    private(set) var isTimedTrip = false
    /// 定时往返：已提醒「该往回走了」。只提醒一次。
    private(set) var hasRemindedReturn = false
    /// 定时往返提醒时刻已过、还没回家：计时卡文案换成「该往回走了」。
    var isReminderActive: Bool { isTimedTrip && hasRemindedReturn && isActive }
    var lastSpokenText = ""
    /// 到达次数：同一次导航只会是 0 或 1，结束卡只出现一次。
    private(set) var arrivalCount = 0
    /// 允许的时间用完后「换一条」把终点改成了起点：到起点就结束，文案是「回到起点了」。
    private(set) var isReturningToStart = false
    /// 「换一条」正在请求路线。
    private(set) var isRefreshingRoute = false
    /// 最近一次「换一条」的结果；失败时面板里显示它的那一行字。
    private(set) var refreshOutcome: RouteRefreshOutcome?
    /// 记住的候选路线条数（含当前路线）；导航开始、结束或到达后为 0。
    var recentRouteCount: Int { recentRouteSignatures.count }
    /// 每次「换一条」出结果递增，界面用它触发震动。
    private(set) var refreshFeedbackID = 0
    /// 面板里「换一条」失败的那一行字；成功、重新换或结束后为 nil。
    var refreshMessage: String? { refreshOutcome?.effects.panelMessage }
    var errorMessage: String?

    @ObservationIgnored private let locationManager = CLLocationManager()
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private let rerouter: NavigationRerouter
    @ObservationIgnored private let usesSystemServices: Bool
    @ObservationIgnored private var steps: [NavigationStep] = []
    @ObservationIgnored private var activity: Activity?
    @ObservationIgnored private var pace: Pace?
    @ObservationIgnored private var targetDuration: TimeInterval = 0
    private(set) var startedAt: Date?
    @ObservationIgnored private var progressShapeIndex = 0
    @ObservationIgnored private var nextStepIndex = 0
    @ObservationIgnored private var promptLevel = 0
    @ObservationIgnored private var lastLocation: Coordinate?
    @ObservationIgnored private var travelledDistanceMeters: Double = 0
    @ObservationIgnored private var hasBeenFarFromStart = false
    /// 出发点与是否绕圈：重算会换掉 origin/route，绕圈规则仍按最初的起点和整圈长度算。
    @ObservationIgnored private var tripStart: Coordinate?
    @ObservationIgnored private var loopDistance: Double?
    @ObservationIgnored private var offRouteUpdates = 0
    @ObservationIgnored private var majorDeviationUpdates = 0
    @ObservationIgnored private var onRouteUpdates = 0
    @ObservationIgnored private var lastGuidanceAt: Date?
    @ObservationIgnored private var guidingBackSince: Date?
    @ObservationIgnored private var lastRerouteAt: Date?
    @ObservationIgnored private var rerouteTask: Task<Void, Never>?
    /// 最近的候选路线签名（含当前路线），最多 5 条；「换一条」要避开它们。
    @ObservationIgnored private var recentRouteSignatures: [String] = []
    /// 每次「换一条」开始、导航开始或结束时递增；过期的结果不再写入状态。
    @ObservationIgnored private var refreshGeneration = 0
    /// 每次取消或发起重算递增；旧任务结束时只在代数一致时才清理引用、写入状态。
    @ObservationIgnored private var rerouteGeneration = 0

    init(
        usesSystemServices: Bool = true,
        rerouter: @escaping NavigationRerouter = { request in
            try await RoutePlanner().plan(request).recommended
        }
    ) {
        self.usesSystemServices = usesSystemServices
        self.rerouter = rerouter
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = 5
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    var isActive: Bool { state != .idle }
    var isMoving: Bool { state == .navigating || state == .guidingBack || state == .rerouting }

    func start(context: NavigationContext, currentLocation: Coordinate?, now: Date = .now) {
        guard let currentLocation else {
            errorMessage = AppError.locationUnavailable.localizedDescription
            return
        }
        guard NavigationGeometry.canStart(at: currentLocation, routeOrigin: context.origin) else {
            errorMessage = "请先到达路线起点 \(Int(NavigationGeometry.maximumStartDistance)) 米范围内。"
            return
        }
        guard context.route.coordinates.count > 1 else {
            errorMessage = AppError.noRoute.localizedDescription
            return
        }

        cancelReroute()
        resetRefresh()
        arrivalCount = 0
        route = context.route
        origin = context.origin
        destination = context.destination
        activity = context.activity
        pace = context.pace
        targetDuration = context.targetDurationSeconds
        isTimedTrip = context.isTimedTrip
        hasRemindedReturn = false
        steps = context.isTimedTrip ? [] : (context.route.navigationSteps ?? [])
        startedAt = now
        progressShapeIndex = 0
        nextStepIndex = min(1, max(0, steps.count - 1))
        promptLevel = 0
        lastLocation = currentLocation
        travelledDistanceMeters = 0
        hasBeenFarFromStart = false
        tripStart = context.origin
        loopDistance = context.isLoop && !context.isTimedTrip ? context.route.distanceMeters : nil
        resetDeviation()
        distanceRemaining = context.route.distanceMeters
        currentInstruction = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].instruction : "沿路线继续"
        state = .navigating
        if usesSystemServices {
            configureAudio()
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.showsBackgroundLocationIndicator = true
            locationManager.startUpdatingLocation()
        }
        if isTimedTrip {
            speak("开始定时往返，到时间会提醒你往回走")
        } else {
            speak(steps.first?.instruction ?? "开始导航")
        }
        NavigationLog.route(context.route.coordinates)
        rememberRoute(context.route)
    }

    func stop() {
        cancelReroute()
        resetRefresh()
        arrivalCount = 0
        if usesSystemServices {
            locationManager.stopUpdatingLocation()
            speaker.stopSpeaking(at: .immediate)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        state = .idle
        startedAt = nil
        route = nil
        origin = nil
        destination = nil
        isTimedTrip = false
        hasRemindedReturn = false
        lastLocation = nil
        travelledDistanceMeters = 0
        hasBeenFarFromStart = false
        tripStart = nil
        loopDistance = nil
        currentInstruction = ""
        distanceToNextStep = nil
        distanceRemaining = 0
        resetDeviation()
    }

    private func resetRefresh() {
        refreshGeneration += 1
        recentRouteSignatures = []
        isReturningToStart = false
        isRefreshingRoute = false
        refreshOutcome = nil
    }

    private func rememberRoute(_ route: RouteCandidate) {
        let signature = RoutePlanner.routeSignature(for: route)
        recentRouteSignatures.removeAll { $0 == signature }
        recentRouteSignatures.append(signature)
        if recentRouteSignatures.count > RouteRefresh.candidateMemory {
            recentRouteSignatures.removeFirst(recentRouteSignatures.count - RouteRefresh.candidateMemory)
        }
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
        errorMessage = error.localizedDescription
    }

    func update(location: Coordinate, now: Date = .now) {
        guard state == .navigating || state == .guidingBack, let route, let tripStart else { return }
        defer {
            NavigationLog.update(
                travelled: travelledDistanceMeters, remaining: distanceRemaining,
                far: hasBeenFarFromStart, state: state
            )
        }

        // 实际走过的距离：逐次定位累加（定位已按精度 ≤50 米、5 米间隔过滤）。
        if let lastLocation { travelledDistanceMeters += location.distance(to: lastLocation) }
        lastLocation = location

        // 定时往返（v25 §6）：无路线无转向；到一半提醒一次，距起点 50 米判回家。
        if isTimedTrip {
            let elapsed = elapsedTime(at: now)
            if !hasRemindedReturn, elapsed >= targetDuration / 2 {
                hasRemindedReturn = true
                speak("该往回走了")
            }
            // 到家判定：得先真的出门（走过 100 米以上），否则刚站上起点就判「到家了」。
            let wentOut = travelledDistanceMeters >= NavigationGeometry.loopLeaveDistance
            if wentOut, elapsed >= NavigationGeometry.minimumArrivalSeconds,
               location.distance(to: tripStart) <= NavigationGeometry.timedTripHomeRadius {
                arrive()
            }
            return
        }

        // 回起点（「换一条」在时间用完后改的终点）：到起点 30 米内就结束，不看路线进度。
        if isReturningToStart {
            if elapsedTime(at: now) >= NavigationGeometry.minimumArrivalSeconds,
               travelledDistanceMeters > 0,
               location.distance(to: tripStart) <= NavigationGeometry.arrivalRadius {
                arrive()
                return
            }
        }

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
            speak("已回到路线")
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
        speak("已偏离路线，请返回，约 \(meters) 米")
    }

    private func updatePrompt(distance: Double?) {
        guard !isTimedTrip else { return }
        guard let distance, steps.indices.contains(nextStepIndex) else { return }
        let instruction = steps[nextStepIndex].instruction
        currentInstruction = instruction
        if distance <= 15 {
            speak(instruction)
            nextStepIndex += 1
            promptLevel = 0
            distanceToNextStep = nil
        } else if distance <= 50, promptLevel < 2 {
            speak("前方 50 米，\(instruction)")
            promptLevel = 2
        } else if distance <= 200, promptLevel < 1 {
            speak("前方 200 米，\(instruction)")
            promptLevel = 1
        }
    }

    private func reroute(from location: Coordinate, now: Date) {
        guard !isTimedTrip, !isRefreshingRoute else { return }
        guard rerouteTask == nil, let destination, let activity, let pace, startedAt != nil else { return }
        state = .rerouting
        lastRerouteAt = now
        speak("已偏离路线，正在重算路线")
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
                    speak("已超出计划时长，改为最快路线")
                } else {
                    speak("路线已更新。\(steps.first?.instruction ?? "继续沿路线前进")")
                }
            } catch is CancellationError {
            } catch {
                guard rerouteGeneration == generation, state == .rerouting else { return }
                state = .guidingBack
                if guidingBackSince == nil { guidingBackSince = now }
                errorMessage = "路线重算失败：\(error.localizedDescription)"
                speak("路线重算失败，请返回原路线")
            }
        }
    }

    private func applyRerouted(_ newRoute: RouteCandidate, origin: Coordinate, activity: Activity) {
        route = newRoute
        rememberRoute(newRoute)
        self.origin = origin
        steps = newRoute.navigationSteps ?? []
        progressShapeIndex = 0
        nextStepIndex = min(1, max(0, steps.count - 1))
        promptLevel = 0
        resetDeviation()
        distanceRemaining = newRoute.distanceMeters
        NavigationLog.route(newRoute.coordinates)
        distanceToNextStep = nil
        currentInstruction = steps.indices.contains(nextStepIndex) ? steps[nextStepIndex].instruction : "沿路线继续"
        state = .navigating
    }

    private func arrive() {
        state = .arrived
        arrivalCount += 1
        // 到达后候选记录清空（下一次导航重新开始计数）。
        recentRouteSignatures = []
        distanceRemaining = 0
        distanceToNextStep = nil
        if isReturningToStart {
            currentInstruction = RouteRefresh.returnedToStartText
        } else {
            currentInstruction = isTimedTrip ? "到家了" : "已到达目的地"
        }
        if usesSystemServices { locationManager.stopUpdatingLocation() }
        speak(currentInstruction)
    }

    /// 已运动时长：开始导航至今的实际时间，未开始时为 0。
    func elapsedTime(at now: Date = .now) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, now.timeIntervalSince(startedAt))
    }

    private func configureAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try session.setActive(true)
        } catch {
            errorMessage = "语音播放初始化失败：\(error.localizedDescription)"
        }
    }

    private func speak(_ text: String) {
        lastSpokenText = text
        guard usesSystemServices else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.48
        speaker.speak(utterance)
    }

    func clearError() {
        errorMessage = nil
    }

    /// 「换一条」（只在导航面板展开时可用）：
    /// 向路线服务要一条避开当前路线和最近 5 条旧路线的新路线，最多试 5 次，起点必须在当前位置 200 米内。
    /// 离起点（直线）不到 200 米按第一次规划，总耗时与最初相同；
    /// 200 米以上只规划「原计划 − 已用时」，剩余不足 10 分钟取 10 分钟；
    /// 允许的时间用完则回起点：终点变成起点，目标 10 分钟。
    /// 成功：震动 + 语音；失败：震动 + 面板一行字，路线不变。已用时与已走距离都不动。
    @discardableResult
    func refreshRoute(now: Date = .now) async -> RouteRefreshOutcome {
        guard state == .navigating || state == .guidingBack, !isTimedTrip, !isRefreshingRoute,
              !isReturningToStart, let route, let destination, let activity, let pace, let tripStart
        else { return .failed(.unavailable) }
        guard let location = lastLocation else { return finishRefresh(.failed(.locationUnavailable)) }

        refreshGeneration += 1
        let generation = refreshGeneration
        isRefreshingRoute = true
        refreshOutcome = nil

        let plan = RouteRefresh.plan(
            distanceFromStart: location.distance(to: tripStart),
            elapsed: elapsedTime(at: now),
            originalDuration: targetDuration
        )
        let requestTarget: TimeInterval
        let returnsToStart: Bool
        switch plan {
        case .firstPlan(let target), .remaining(let target):
            requestTarget = target
            returnsToStart = false
        case .returnToStart(let target):
            requestTarget = target
            returnsToStart = true
        }
        let forcesPointToPoint = returnsToStart || loopDistance == nil
        let requestDestination: Coordinate
        if returnsToStart {
            requestDestination = tripStart
        } else if forcesPointToPoint {
            requestDestination = route.coordinates.last ?? destination.coordinate
        } else {
            requestDestination = destination.coordinate
        }
        // 避开当前路线和之前用过的最近 5 条；本次已被拒绝的候选也算「重复」，不再接受。
        var excluded = Set(recentRouteSignatures)

        for _ in 0..<RouteRefresh.maximumAttempts {
            let candidate: RouteCandidate
            do {
                candidate = try await rerouter(RoutePlanRequest(
                    origin: location,
                    destination: requestDestination,
                    activity: activity,
                    pace: pace,
                    targetDuration: requestTarget,
                    excludingSignatures: excluded,
                    forcesPointToPoint: forcesPointToPoint
                ))
            } catch {
                guard refreshIsCurrent(generation) else { return abandonRefresh(generation) }
                return finishRefresh(.failed(.serviceFailed))
            }
            guard refreshIsCurrent(generation) else { return abandonRefresh(generation) }

            let current = lastLocation ?? location
            switch RouteRefresh.evaluate(candidate, from: current, excluding: excluded) {
            case .usable:
                applyRefreshed(candidate, at: current, returnsToStart: returnsToStart, tripStart: tripStart, activity: activity, now: now)
                return finishRefresh(returnsToStart ? .returningToStart : .replaced)
            case .repeated, .startTooFar:
                excluded.insert(RoutePlanner.routeSignature(for: candidate))
            }
        }
        return finishRefresh(.failed(.noUsableRoute))
    }

    /// 等路线服务时导航已结束、已到达或重新开始：结果作废，不震动、不播报，也不留下「正在换」的状态。
    private func abandonRefresh(_ generation: Int) -> RouteRefreshOutcome {
        if refreshGeneration == generation { isRefreshingRoute = false }
        return .failed(.unavailable)
    }

    private func refreshIsCurrent(_ generation: Int) -> Bool {
        refreshGeneration == generation && (state == .navigating || state == .guidingBack)
    }

    private func applyRefreshed(
        _ newRoute: RouteCandidate, at location: Coordinate,
        returnsToStart: Bool, tripStart: Coordinate, activity: Activity, now: Date
    ) {
        applyRerouted(newRoute, origin: location, activity: activity)
        if returnsToStart {
            isReturningToStart = true
            loopDistance = nil
            destination = Place(id: "trip-start", name: "起点", subtitle: "", coordinate: tripStart)
        }
        lastRerouteAt = now
    }

    /// 记录结果、递增反馈编号；成功时播报。回起点时若已经在起点 30 米内，立即结束。
    private func finishRefresh(_ outcome: RouteRefreshOutcome) -> RouteRefreshOutcome {
        isRefreshingRoute = false
        refreshOutcome = outcome
        refreshFeedbackID += 1
        if let text = outcome.effects.spokenText { speak(text) }
        if outcome == .returningToStart, let tripStart, let lastLocation,
           lastLocation.distance(to: tripStart) <= NavigationGeometry.arrivalRadius {
            arrive()
        }
        return outcome
    }

    func waitForReroute() async {
        await rerouteTask?.value
    }
}
