import Foundation
import Testing
@testable import ZouZou

/// 首启引导的完成标记：只取决于点过第三屏主按钮，通知授权允许、拒绝或弹窗没出现都不影响。
@MainActor
struct OnboardingTests {
    private func isolatedDefaults() -> UserDefaults {
        UserDefaults(suiteName: "OnboardingTests.\(UUID().uuidString)")!
    }

    // MARK: - 完成标记与落盘

    /// 没点过主按钮：根视图显示引导。
    @Test func firstLaunchStartsIncomplete() {
        #expect(!OnboardingState(defaults: isolatedDefaults()).isComplete)
    }

    /// 完成标记落盘，沿用旧键：杀掉进程重开直接进主界面。
    @Test func completionPersistsSoNextLaunchSkipsOnboarding() {
        let defaults = isolatedDefaults()
        OnboardingState(defaults: defaults).complete()

        #expect(defaults.bool(forKey: "walking.hasSeenOnboarding"))
        #expect(OnboardingState(defaults: defaults).isComplete)
    }

    // MARK: - 通知授权的三种结果

    /// 授权允许：点主按钮离开引导。
    @Test func finishesWhenNotificationAuthorizationIsAllowed() async {
        await expectFinishes { true }
    }

    /// 授权被拒：同样离开引导。
    @Test func finishesWhenNotificationAuthorizationIsDenied() async {
        await expectFinishes { false }
    }

    /// 系统弹窗没出现、授权请求一直不返回：标记已落盘，不等待授权结果。
    @Test func finishesWhenNotificationPromptNeverAppears() {
        let defaults = isolatedDefaults()
        let state = OnboardingState(defaults: defaults)

        let request = state.completeAndRequestNotifications {
            // 模拟弹窗被打断：请求挂起，永远等不到结果。
            try? await Task.sleep(for: .seconds(3600))
            return false
        }

        #expect(state.isComplete)
        #expect(OnboardingState(defaults: defaults).isComplete)
        request.cancel()
    }

    private func expectFinishes(
        _ authorization: @escaping @MainActor () async -> Bool
    ) async {
        let defaults = isolatedDefaults()
        let state = OnboardingState(defaults: defaults)

        await state.completeAndRequestNotifications(authorization).value

        #expect(state.isComplete)
        #expect(OnboardingState(defaults: defaults).isComplete)
    }
}
