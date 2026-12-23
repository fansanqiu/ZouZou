import Foundation

/// 本机通知的授权状态。
enum ReminderAuthorization: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
}

/// 到点提醒的通知内容。正文不写位置。
struct ReminderNotificationContent: Equatable, Sendable {
    let title: String
    let body: String
}

/// 到点提醒的调度接口：排定、取消、查询已排定、请求权限。
/// 生产用 `UserNotificationScheduler`；测试注入假实现，只断言外部行为。
protocol ReminderScheduling: AnyObject, Sendable {
    func authorizationStatus() async -> ReminderAuthorization
    func requestAuthorization() async -> Bool
    func schedule(_ content: ReminderNotificationContent, after seconds: TimeInterval) async
    func cancel() async
    /// 当前已排定的通知条数（查询用）。
    func pendingCount() async -> Int
}

/// 进入隐藏地图时的授权 / 排定结果。
enum HiddenMapEnterOutcome: Equatable, Sendable {
    case scheduled
    case alreadyScheduled
    /// 还没问过权限：界面先给说明卡，点「开始」再请求。
    case needsExplanation
    case denied
}

/// 「到点提醒」排定时要用的两个数：延后多少秒、通知写什么。
/// 舞台和权限弹窗都要用同一份推导——弹窗改了位置之后，两边算的数字必须一样。
enum HiddenMapReminderPlan {
    static func delaySeconds(durationSeconds: TimeInterval, elapsed: TimeInterval) -> TimeInterval {
        max(0, HiddenMapReminder.deadlineSeconds(durationSeconds: durationSeconds) - elapsed)
    }

    static func content(durationSeconds: TimeInterval, language: AppLanguage) -> ReminderNotificationContent {
        ReminderNotificationContent(
            title: language.string("hiddenMap.reminder.title", defaultValue: "该往回走了", table: "HiddenMap"),
            body: HiddenMapReminder.bannerBody(durationSeconds: durationSeconds, language: language)
        )
    }
}

/// 隐藏地图到点提醒的调度协调器：进入排定一次、离开取消、被拒不再请求。
@MainActor
final class HiddenMapReminderCoordinator {
    private let scheduler: ReminderScheduling
    private(set) var authorization: ReminderAuthorization
    /// 是否已经问过权限（点过「开始」或「先不用」）。
    private(set) var hasAsked = false
    private(set) var isScheduled = false

    init(scheduler: ReminderScheduling, authorization: ReminderAuthorization = .notDetermined) {
        self.scheduler = scheduler
        self.authorization = authorization
    }

    /// 进入隐藏地图：已授权就排定一次；未决定且没问过就提示界面先给说明卡；被拒不再重试。
    func enter(delaySeconds: TimeInterval, content: ReminderNotificationContent) async -> HiddenMapEnterOutcome {
        if isScheduled { return .alreadyScheduled }
        // 用户可能在系统设置里改过权限：进隐藏地图时对一次状态。
        if authorization == .notDetermined {
            authorization = await scheduler.authorizationStatus()
        }
        switch authorization {
        case .authorized:
            await scheduleOnce(delaySeconds: delaySeconds, content: content)
            return .scheduled
        case .denied:
            return .denied
        case .notDetermined:
            return hasAsked ? .denied : .needsExplanation
        }
    }

    /// 说明卡点「开始」：只请求一次权限；同意就排定。返回是否排定。
    @discardableResult
    func startAfterExplaining(delaySeconds: TimeInterval, content: ReminderNotificationContent) async -> Bool {
        if authorization == .authorized {
            await scheduleOnce(delaySeconds: delaySeconds, content: content)
            return true
        }
        guard authorization == .notDetermined, !hasAsked else { return false }
        hasAsked = true
        authorization = await scheduler.requestAuthorization() ? .authorized : .denied
        guard authorization == .authorized else { return false }
        await scheduleOnce(delaySeconds: delaySeconds, content: content)
        return true
    }

    /// 说明卡点「先不用」：不请求、不排定；本次会话不再自动询问。
    func skipExplaining() {
        hasAsked = true
    }

    /// 离开隐藏地图或结束导航：取消已排定的通知。
    func leave() async {
        guard isScheduled else { return }
        isScheduled = false
        await scheduler.cancel()
    }

    private func scheduleOnce(delaySeconds: TimeInterval, content: ReminderNotificationContent) async {
        isScheduled = true
        await scheduler.schedule(content, after: max(0, delaySeconds))
    }
}
