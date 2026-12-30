import Foundation
import SwiftUI

@main
struct ZouZouApp: App {
    @State private var languagePreference = AppLanguagePreference()

    init() { LegacyFavorites.remove() }

    var body: some Scene {
        WindowGroup {
            RootView().environment(languagePreference)
        }
    }
}

/// 根视图：持有引导完成标记，决定进引导还是主界面。
private struct RootView: View {
    @State private var onboarding = OnboardingState()
    @Environment(AppLanguagePreference.self) private var languagePreference
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let language = languagePreference.effectiveLanguage
        Group {
            if onboarding.isComplete {
                ContentView()
            } else {
                switch OnboardingVariant.current {
                case .classic:
                    OnboardingView(onboarding: onboarding)
                case .glass:
                    OnboardingGlassView(onboarding: onboarding)
                }
            }
        }
        .environment(\.appLanguage, language)
        .environment(\.locale, languagePreference.effectiveLocale)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { languagePreference.refreshSystemLanguage() }
        }
    }
}

extension EnvironmentValues {
    @Entry var appLanguage: AppLanguage = .system
}
