import SwiftUI

@main
struct ZouZouApp: App {
    /// 是否已看过首次启动引导。非首启直接主界面。
    @AppStorage("walking.hasSeenOnboarding") private var hasSeenOnboarding = false

    init() { LegacyFavorites.remove() }

    var body: some Scene {
        WindowGroup {
            Group {
                if hasSeenOnboarding {
                    ContentView()
                } else {
                    OnboardingView(onFinish: { hasSeenOnboarding = true })
                }
            }
        }
    }
}