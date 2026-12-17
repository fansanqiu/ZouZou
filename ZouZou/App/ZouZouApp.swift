import Foundation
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
