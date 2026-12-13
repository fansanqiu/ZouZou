import Foundation
import Observation
import SwiftUI

@main
struct ZouZouApp: App {
    init() { LegacyFavorites.remove() }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}

/// 根视图：持有引导完成标记，决定进引导还是主界面。
private struct RootView: View {
    @State private var onboarding = OnboardingState()

    var body: some View {
        if onboarding.isComplete {
            ContentView()
        } else {
            OnboardingView(onboarding: onboarding)
        }
    }
}

/// 引导完成标记：可观察、落盘，只用于下次启动跳过引导。
@MainActor
@Observable
final class OnboardingState {
    /// 沿用旧键，已看过引导的用户不重看。
    static let storageKey = "walking.hasSeenOnboarding"

    private(set) var isComplete: Bool
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isComplete = defaults.bool(forKey: Self.storageKey)
    }

    /// 点第三屏主按钮即完成；通知、定位等权限结果都不参与。
    func complete() {
        isComplete = true
        defaults.set(true, forKey: Self.storageKey)
    }

    /// 第三屏主按钮：先完成引导，再请求通知授权。
    /// 授权允许、拒绝或系统弹窗没出现，完成标记都已落盘。
    @discardableResult
    func completeAndRequestNotifications(
        _ requestAuthorization: @escaping @MainActor () async -> Bool
    ) -> Task<Void, Never> {
        complete()
        return Task { _ = await requestAuthorization() }
    }
}