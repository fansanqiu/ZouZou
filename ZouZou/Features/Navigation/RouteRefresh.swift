import Foundation

/// 「换一条」的结果。成功：震动 + 语音；失败：震动 + 面板里一行字，从不弹 Alert。
enum RouteRefreshOutcome: Equatable, Sendable {
    /// 换成了另一条路线（剩余目标时长用完时，规划逻辑给的是直达路线）。
    case replaced
    case failed(RouteRefreshFailure)

    var effects: RouteRefreshEffects { effects(in: .simplifiedChinese) }

    func effects(in language: AppLanguage) -> RouteRefreshEffects {
        switch self {
        case .replaced:
            RouteRefreshEffects(haptic: .success, spokenText: language.navigationString("nav.refresh.replaced", "已换一条路线"), panelMessage: nil)
        case .failed(let failure):
            RouteRefreshEffects(haptic: .error, spokenText: nil, panelMessage: failure.message(in: language))
        }
    }
}

enum RouteRefreshFailure: Equatable, Sendable {
    /// 当前不能换路线（没在导航、正在换或已到达）。
    case unavailable
    case locationUnavailable
    /// 5 次都没拿到可用的新路线（重复或起点离当前位置超过 200 米），或 Apple 地图答这里没路。
    case noUsableRoute
    /// 网络或地图服务本身出错。
    case serviceFailed

    var message: String { message(in: .simplifiedChinese) }

    func message(in language: AppLanguage) -> String {
        switch self {
        case .unavailable: language.navigationString("nav.refresh.unavailable", "现在不能换路线")
        case .locationUnavailable: language.navigationString("nav.refresh.locationWaiting", "还没定位到你，稍后再试")
        case .noUsableRoute: language.navigationString("nav.refresh.noAlternative", "没有别的路线了")
        case .serviceFailed: language.navigationString("nav.refresh.serviceFailed", "地图服务没有响应，稍后再试")
        }
    }
}

struct RouteRefreshEffects: Equatable, Sendable {
    enum Haptic: Equatable, Sendable { case success, error }
    let haptic: Haptic
    /// 成功时播报的话；失败不播报。
    let spokenText: String?
    /// 面板里的那一行字：失败的原因；成功为 nil。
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

    /// 当前位置离起点不到 200 米（严格小于）：按第一次规划。正好 200 米算「200 米以上」。
    static func isNearStart(distance: Double) -> Bool {
        distance < nearStartDistance
    }

    enum Plan: Equatable, Sendable {
        /// 不到 200 米：和最初一样的总耗时。
        case firstPlan(target: TimeInterval)
        /// 200 米以上：剩余目标 = 原计划 − 已用时，最少 10 分钟；
        /// 剩余不大于零时为 0，表示规划和重算一样只走直达路线。
        case remaining(target: TimeInterval)
    }

    static func plan(distanceFromStart: Double, elapsed: TimeInterval, originalDuration: TimeInterval) -> Plan {
        guard !isNearStart(distance: distanceFromStart) else { return .firstPlan(target: originalDuration) }
        let remaining = originalDuration - elapsed
        guard remaining > 0 else { return .remaining(target: 0) }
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

/// 「换一条」的状态推进：只在导航中可用，结果只落在面板一行字与震动上。
extension NavigationController {
    func resetRefresh() {
        refreshGeneration += 1
        recentRouteSignatures = []
        isRefreshingRoute = false
        refreshOutcome = nil
    }

    func rememberRoute(_ route: RouteCandidate) {
        RoutePlanner.rememberSignature(
            RoutePlanner.routeSignature(for: route),
            in: &recentRouteSignatures,
            limit: RouteRefresh.candidateMemory
        )
    }

    /// 「换一条」（只在导航面板展开时可用）：
    /// 向路线服务要一条避开当前路线和最近 5 条旧路线的新路线，最多试 5 次，起点必须在当前位置 200 米内。
    /// 离起点（直线）不到 200 米按第一次规划，总耗时与最初相同；
    /// 200 米以上只规划「原计划 − 已用时」，剩余不足 10 分钟取 10 分钟；
    /// 剩余目标时长不大于零时传 0，由规划逻辑直接给直达路线，不改成起点。
    /// 成功：震动 + 语音；失败：震动 + 面板一行字，路线不变。已用时与已走距离都不动。
    @discardableResult
    func refreshRoute(now: Date = .now) async -> RouteRefreshOutcome {
        guard state == .navigating || state == .guidingBack, !isRefreshingRoute,
              let route, let destination, let activity, let pace, let tripStart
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
        switch plan {
        case .firstPlan(let target), .remaining(let target):
            requestTarget = target
        }
        let forcesPointToPoint = loopDistance == nil
        let requestDestination: Coordinate = forcesPointToPoint
            ? (route.coordinates.last ?? destination.coordinate)
            : destination.coordinate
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
                return finishRefresh(.failed(RoutePlanner.isServiceFailure(error) ? .serviceFailed : .noUsableRoute))
            }
            guard refreshIsCurrent(generation) else { return abandonRefresh(generation) }

            let current = lastLocation ?? location
            switch RouteRefresh.evaluate(candidate, from: current, excluding: excluded) {
            case .usable:
                applyRefreshed(candidate, at: current, activity: activity, now: now)
                return finishRefresh(.replaced)
            case .repeated, .startTooFar:
                excluded.insert(RoutePlanner.routeSignature(for: candidate))
            }
        }
        return finishRefresh(.failed(.noUsableRoute))
    }

    /// 等路线服务时导航已结束、已到达或重新开始：结果作废，不震动、不播报，也不留下「正在换」的状态。
    func abandonRefresh(_ generation: Int) -> RouteRefreshOutcome {
        if refreshGeneration == generation { isRefreshingRoute = false }
        return .failed(.unavailable)
    }

    func refreshIsCurrent(_ generation: Int) -> Bool {
        refreshGeneration == generation && (state == .navigating || state == .guidingBack)
    }

    func applyRefreshed(
        _ newRoute: RouteCandidate, at location: Coordinate, activity: Activity, now: Date
    ) {
        applyRerouted(newRoute, origin: location, activity: activity)
        lastRerouteAt = now
    }

    /// 记录结果、递增反馈编号；成功时播报。
    func finishRefresh(_ outcome: RouteRefreshOutcome) -> RouteRefreshOutcome {
        isRefreshingRoute = false
        refreshOutcome = outcome
        refreshFeedbackID += 1
        if let text = outcome.effects(in: language).spokenText { speak(text) }
        return outcome
    }
}
