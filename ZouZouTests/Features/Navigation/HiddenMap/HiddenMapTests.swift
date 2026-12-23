import Foundation
import Testing
@testable import ZouZou

/// #57 隐藏地图：到点提醒时刻、粒子降级、通知调度。
struct HiddenMapTests {
    // MARK: - 提醒时刻

    @Test func deadlineIsHalfOfTheDuration() {
        // 30 分钟 → 15 分钟；60 分钟 → 30 分钟；240 分钟 → 120 分钟。
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 1_800) == 900)
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 3_600) == 1_800)
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 14_400) == 7_200)
    }

    @Test func deadlineNeverBeforeTenMinutes() {
        // 20 分钟的一半正好 10 分钟；15 分钟的一半 7.5 分钟被抬到 10 分钟（上界 12 分钟仍容得下）。
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 1_200) == 600)
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 900) == 600)
    }

    @Test func deadlineNeverAfterThreeMinutesBeforeTheEnd() {
        // 12 分钟：10 分钟下限晚于结束前 3 分钟（9 分钟），取上界 9 分钟。
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 720) == 540)
        // 10 分钟 → 结束前 3 分钟 = 7 分钟。
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 600) == 420)
    }

    @Test func deadlineHandlesNonPositiveDurations() {
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: 0) == 0)
        #expect(HiddenMapReminder.deadlineSeconds(durationSeconds: -600) == 0)
    }

    @Test func bannerBodyCountsMinutesOnBothSides() {
        #expect(HiddenMapReminder.bannerBody(durationSeconds: 1_800, language: .simplifiedChinese)
            == "已走 15分钟，回到出发点约 15分钟。")
        #expect(HiddenMapReminder.bannerBody(durationSeconds: 900, language: .simplifiedChinese)
            == "已走 10分钟，回到出发点约 5分钟。")
    }

    // MARK: - 粒子降级

    @Test func particlesDisappearUnderReduceMotionOrLowPower() {
        var generator = SystemRandomNumberGenerator()
        #expect(HiddenMapScene.particles(reduceMotion: true, lowPower: false, using: &generator).isEmpty)
        #expect(HiddenMapScene.particles(reduceMotion: false, lowPower: true, using: &generator).isEmpty)
        #expect(HiddenMapScene.particles(reduceMotion: true, lowPower: true, using: &generator).isEmpty)
    }

    @Test func normalModeProducesFortyParticles() {
        var generator = SystemRandomNumberGenerator()
        let particles = HiddenMapScene.particles(reduceMotion: false, lowPower: false, using: &generator)
        #expect(particles.count == HiddenMapScene.pointCount)
        #expect(particles.count == 40)
        #expect(particles.allSatisfy { (0.7...1.3).contains($0.speedFactor) })
    }

    // MARK: - 到点聚拢成箭头

    /// 40 个点沿一条尖朝上的箭头轮廓均分：首点是箭尖，每点落在轮廓上，沿轮廓的间距相等。
    @Test func dueTargetsSpreadEvenlyAlongAnUpwardArrow() {
        let outline = HiddenMapConvergence.outline
        let targets = HiddenMapConvergence.targets
        #expect(targets.count == 40)
        #expect(targets.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        #expect(targets.first == HiddenMapConvergence.Point(x: 0.5, y: HiddenMapConvergence.tipY))
        // 尖朝上：箭尖是全组最高的点。
        #expect(targets.allSatisfy { $0.y >= HiddenMapConvergence.tipY })

        // 把每个点投影回轮廓，取它沿轮廓走过的长度。
        func arcLength(of point: HiddenMapConvergence.Point) -> (distance: Double, arc: Double) {
            var best = (distance: Double.infinity, arc: Double.nan)
            var walked = 0.0
            for index in outline.indices {
                let a = outline[index]
                let b = outline[(index + 1) % outline.count]
                let dx = b.x - a.x
                let dy = b.y - a.y
                let length = hypot(dx, dy)
                let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (length * length)))
                let projected = HiddenMapConvergence.Point(x: a.x + dx * t, y: a.y + dy * t)
                let distance = hypot(point.x - projected.x, point.y - projected.y)
                if distance < best.distance { best = (distance, walked + length * t) }
                walked += length
            }
            return best
        }
        let mapped = targets.map(arcLength(of:))
        // 每个点就在轮廓上。
        #expect(mapped.allSatisfy { $0.distance < 1e-9 })
        // 沿轮廓均分：相邻两点的弧长差都等于周长 / 40。
        let total = (0..<outline.count).reduce(0.0) { sum, index in
            let a = outline[index]
            let b = outline[(index + 1) % outline.count]
            return sum + hypot(b.x - a.x, b.y - a.y)
        }
        let step = total / Double(targets.count)
        let arcs = mapped.map(\.arc).sorted()
        let gaps = arcs.indices.map { index in
            let next = index + 1 < arcs.count ? arcs[index + 1] : arcs[0] + total
            return next - arcs[index]
        }
        #expect(gaps.allSatisfy { abs($0 - step) < 1e-9 })
    }

    /// 0.6 秒 easeOut：起点走四分之一时已走完大半路程；两端各回到端点。
    @Test func convergenceEasesFromTheDriftPositionToTheArrow() {
        let start = HiddenMapConvergence.Point(x: 0.1, y: 0.2)
        let end = HiddenMapConvergence.Point(x: 0.9, y: 0.8)
        #expect(HiddenMapConvergence.duration == 0.6)
        #expect(HiddenMapConvergence.point(from: start, to: end, at: 0) == start)
        #expect(HiddenMapConvergence.point(from: start, to: end, at: 1) == end)
        let half = HiddenMapConvergence.point(from: start, to: end, at: 0.5)
        #expect(abs(half.x - (0.1 + 0.8 * 0.875)) < 1e-12)
        #expect(abs(half.y - (0.2 + 0.6 * 0.875)) < 1e-12)
    }

    /// 透明度 0.5 → 0.9，半径 2 → 3。
    @Test func convergenceGrowsAndBrightens() {
        #expect(HiddenMapConvergence.opacity(at: 0) == 0.5)
        #expect(HiddenMapConvergence.opacity(at: 1) == 0.9)
        #expect(HiddenMapConvergence.radius(at: 0) == 2)
        #expect(HiddenMapConvergence.radius(at: 1) == 3)
        #expect(HiddenMapConvergence.opacity(at: 0.5) > 0.5)
        #expect(HiddenMapConvergence.opacity(at: 0.5) < 0.9)
    }

    /// 聚拢从每个点当前的飘移位置起步：用手算过的一个粒子核对，交接时不跳。
    @Test func convergenceStartsWhereTheParticlesAreRightNow() {
        // x = 0.5、起点在底部、速度 1、相位 0；1.5 秒正好走过一轮的四分之一。
        let particle = HiddenMapParticle(index: 0, x: 0.5, y: 0, speedFactor: 1, phase: 0)
        let starts = HiddenMapConvergence.starts(for: [particle], at: 1.5)
        #expect(starts.count == 1)
        // 纵向 1 − 0.25 = 0.75；横摆 sin(π/2) × 8 pt，在 320 宽的画布上占 0.025。
        #expect(abs(starts[0].x - 0.525) < 1e-12)
        #expect(abs(starts[0].y - 0.75) < 1e-12)
    }

    // MARK: - 越靠近越明确（#68）

    /// 到点后按离出发点的直线距离分四档；没有定位时按最远一档，不假装知道。
    @Test func proximityStageFollowsDistanceToTheOrigin() {
        #expect(HiddenMapProximity.stage(distanceMeters: nil) == .far)
        #expect(HiddenMapProximity.stage(distanceMeters: 3_000) == .far)
        #expect(HiddenMapProximity.stage(distanceMeters: 1_000) == .far)
        #expect(HiddenMapProximity.stage(distanceMeters: 999) == .approaching)
        #expect(HiddenMapProximity.stage(distanceMeters: 400) == .approaching)
        #expect(HiddenMapProximity.stage(distanceMeters: 399) == .near)
        #expect(HiddenMapProximity.stage(distanceMeters: 150) == .near)
        #expect(HiddenMapProximity.stage(distanceMeters: 149) == .close)
        #expect(HiddenMapProximity.stage(distanceMeters: 0) == .close)
    }

    /// 刻度环逐档变密：12 → 24 → 36 → 72 格。
    @Test func tickRingGetsDenserAsYouGetCloser() {
        #expect(HiddenMapProximity.tickCount(for: .far) == 12)
        #expect(HiddenMapProximity.tickCount(for: .approaching) == 24)
        #expect(HiddenMapProximity.tickCount(for: .near) == 36)
        #expect(HiddenMapProximity.tickCount(for: .close) == 72)
    }

    /// 最远一档就是 1.2 的箭头，原样不动；之后箭尖夹角逐档变小（更锐）。
    @Test func arrowSharpensStageByStage() {
        #expect(HiddenMapProximity.outline(for: .far) == HiddenMapConvergence.outline)

        /// 箭尖到左右两翼的夹角（度），按轮廓几何直接算。
        func tipAngle(_ outline: [HiddenMapConvergence.Point]) -> Double {
            let tip = outline[0], left = outline[1], right = outline[6]
            let a = atan2(left.x - tip.x, left.y - tip.y)
            let b = atan2(right.x - tip.x, right.y - tip.y)
            return abs(a - b) * 180 / .pi
        }
        // 1.2 的箭头：半宽 0.34、高 0.32，夹角约 93.5°。
        #expect(abs(tipAngle(HiddenMapProximity.outline(for: .far)) - 93.5) < 0.1)
        let angles = HiddenMapProximity.Stage.allCases.map { tipAngle(HiddenMapProximity.outline(for: $0)) }
        #expect(zip(angles, angles.dropFirst()).allSatisfy { $0 > $1 })
        // 最近一档仍比箭杆宽，箭头不会退化成一根杆。
        let closest = HiddenMapProximity.outline(for: .close)
        #expect(closest[1].x < closest[2].x)
        #expect(closest[6].x > closest[5].x)
    }

    /// 每一档仍是 40 个点、点 0 在箭尖、全部落在画布内，聚拢动画照旧可用。
    @Test func everyStageStillConvergesFortyPointsFromTheTip() {
        for stage in HiddenMapProximity.Stage.allCases {
            let targets = HiddenMapConvergence.targets(for: stage)
            #expect(targets.count == 40)
            #expect(targets.first == HiddenMapConvergence.Point(x: 0.5, y: HiddenMapConvergence.tipY))
            #expect(targets.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        }
        #expect(HiddenMapConvergence.targets(for: .far) == HiddenMapConvergence.targets)
    }

    // MARK: - 通知调度

    @Test @MainActor func enteringSchedulesOnceWhenAuthorized() async {
        let scheduler = FakeReminderScheduler(authorization: .authorized)
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let content = ReminderNotificationContent(title: "该往回走了", body: "body")

        let first = await coordinator.enter(delaySeconds: 60, content: content)
        let second = await coordinator.enter(delaySeconds: 60, content: content)
        #expect(first == .scheduled)
        #expect(second == .alreadyScheduled)
        #expect(scheduler.scheduleCount == 1)
    }

    @Test @MainActor func newNotificationUsesTheSelectedLanguageAtTheExistingDeadline() async {
        let scheduler = FakeReminderScheduler(authorization: .authorized)
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let delay = HiddenMapReminderPlan.delaySeconds(durationSeconds: 240, elapsed: 12)
        let content = HiddenMapReminderPlan.content(durationSeconds: 240, language: .english)

        _ = await coordinator.enter(delaySeconds: delay, content: content)

        #expect(scheduler.lastDelay == 48)
        #expect(scheduler.pending == [ReminderNotificationContent(
            title: "Time to head back",
            body: "You've been out for 1 minute. Allow about 3 minutes to return to the starting point."
        )])
    }

    @Test @MainActor func leavingCancelsThePendingNotification() async {
        let scheduler = FakeReminderScheduler(authorization: .authorized)
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let content = ReminderNotificationContent(title: "该往回走了", body: "body")

        _ = await coordinator.enter(delaySeconds: 60, content: content)
        await coordinator.leave()

        #expect(scheduler.cancelCount == 1)
        #expect(await scheduler.pendingCount() == 0)
    }

    @Test @MainActor func deniedPermissionNeverSchedulesOrRetries() async {
        let scheduler = FakeReminderScheduler(authorization: .denied)
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let content = ReminderNotificationContent(title: "该往回走了", body: "body")

        let first = await coordinator.enter(delaySeconds: 60, content: content)
        let second = await coordinator.enter(delaySeconds: 60, content: content)
        #expect(first == .denied)
        #expect(second == .denied)
        #expect(scheduler.scheduleCount == 0)
        #expect(scheduler.requestCount == 0)
    }

    @Test @MainActor func explanationStartRequestsAndSchedules() async {
        let scheduler = FakeReminderScheduler(authorization: .notDetermined)
        scheduler.grantsOnRequest = true
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let content = ReminderNotificationContent(title: "该往回走了", body: "body")

        let outcome = await coordinator.enter(delaySeconds: 60, content: content)
        #expect(outcome == .needsExplanation)
        #expect(await coordinator.startAfterExplaining(delaySeconds: 60, content: content))
        #expect(scheduler.requestCount == 1)
        #expect(scheduler.scheduleCount == 1)
    }

    @Test @MainActor func explanationDeniedNeverRetriesTheRequest() async {
        let scheduler = FakeReminderScheduler(authorization: .notDetermined)
        scheduler.grantsOnRequest = false
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let content = ReminderNotificationContent(title: "该往回走了", body: "body")

        #expect(await coordinator.startAfterExplaining(delaySeconds: 60, content: content) == false)
        #expect(await coordinator.startAfterExplaining(delaySeconds: 60, content: content) == false)
        #expect(scheduler.requestCount == 1)
        #expect(scheduler.scheduleCount == 0)
        #expect(await coordinator.enter(delaySeconds: 60, content: content) == .denied)
    }

    @Test @MainActor func skippingExplanationDoesNotRequestPermission() async {
        let scheduler = FakeReminderScheduler(authorization: .notDetermined)
        let coordinator = HiddenMapReminderCoordinator(scheduler: scheduler)
        let content = ReminderNotificationContent(title: "该往回走了", body: "body")

        coordinator.skipExplaining()
        #expect(await coordinator.enter(delaySeconds: 60, content: content) == .denied)
        #expect(scheduler.requestCount == 0)
    }
}

/// 假调度器：记录排定、取消、查询与权限请求，供测试断言。
@MainActor
final class FakeReminderScheduler: ReminderScheduling {
    var authorization: ReminderAuthorization
    var grantsOnRequest = true
    private(set) var requestCount = 0
    private(set) var scheduleCount = 0
    private(set) var cancelCount = 0
    private(set) var lastDelay: TimeInterval?
    private(set) var pending: [ReminderNotificationContent] = []

    init(authorization: ReminderAuthorization) {
        self.authorization = authorization
    }

    func authorizationStatus() async -> ReminderAuthorization { authorization }

    func requestAuthorization() async -> Bool {
        requestCount += 1
        if grantsOnRequest { authorization = .authorized }
        return grantsOnRequest
    }

    func schedule(_ content: ReminderNotificationContent, after seconds: TimeInterval) async {
        scheduleCount += 1
        lastDelay = seconds
        pending.append(content)
    }

    func cancel() async {
        cancelCount += 1
        pending.removeAll()
    }

    func pendingCount() async -> Int { pending.count }
}

@MainActor
@Suite("到点提醒的延后与文案")
struct HiddenMapReminderPlanTests {
    /// 弹窗挪到面板那一层之后，「开始」用的是同一份推导：延后仍是提醒时刻减已走时间。
    @Test func delayCountsFromTheDeadline() {
        #expect(HiddenMapReminderPlan.delaySeconds(durationSeconds: 1800, elapsed: 0)
                == HiddenMapReminder.deadlineSeconds(durationSeconds: 1800))
        #expect(HiddenMapReminderPlan.delaySeconds(durationSeconds: 1800, elapsed: 300)
                == HiddenMapReminder.deadlineSeconds(durationSeconds: 1800) - 300)
    }

    /// 过了提醒时刻才点「开始」：延后是 0，不是负数（负数排定会被系统拒掉）。
    @Test func delayNeverGoesNegative() {
        #expect(HiddenMapReminderPlan.delaySeconds(durationSeconds: 1200, elapsed: 5000) == 0)
    }

    /// 弹窗里那句话和到点那条通知同一份：标题用「该往回走了」，正文是来回分钟数。
    @Test func contentMatchesTheBanner() {
        for duration: TimeInterval in [900, 1800, 3600] {
            let content = HiddenMapReminderPlan.content(durationSeconds: duration, language: .simplifiedChinese)
            #expect(content.title == "该往回走了")
            #expect(content.body == HiddenMapReminder.bannerBody(durationSeconds: duration, language: .simplifiedChinese))
        }
    }
}
