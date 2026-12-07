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
        #expect(HiddenMapReminder.bannerBody(durationSeconds: 1_800) == "已走 15 分钟，回到出发点约 15 分钟。")
        #expect(HiddenMapReminder.bannerBody(durationSeconds: 1_200) == "已走 10 分钟，回到出发点约 10 分钟。")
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
    private var pending: [ReminderNotificationContent] = []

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
