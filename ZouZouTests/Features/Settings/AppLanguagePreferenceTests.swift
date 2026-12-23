import Foundation
import Testing
@testable import ZouZou

@MainActor
struct AppLanguagePreferenceTests {
    @Test func newAndUpgradedInstallFollowTheFirstSupportedSystemLanguage() throws {
        try withDefaults { defaults in
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["fr-CA", "zh-HK", "en"] })

            #expect(preference.selection == nil)
            #expect(preference.effectiveLanguage == .traditionalChinese)
        }
    }

    @Test(arguments: [
        ("zh-CN", AppLanguage.simplifiedChinese), ("zh-SG", .simplifiedChinese),
        ("zh-TW", .traditionalChinese), ("zh-MO", .traditionalChinese),
        ("zh-Hans-HK", .simplifiedChinese), ("zh-Hant-CN", .traditionalChinese),
        ("en-GB", .english), ("ja-JP", .japanese), ("es-419", .spanish), ("pt-PT", .brazilianPortuguese),
    ])
    func followsRegionalSystemLanguage(_ identifier: String, _ expected: AppLanguage) throws {
        try withDefaults { defaults in
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { [identifier, "fr", "ja"] })

            #expect(preference.effectiveLanguage == expected)
        }
    }

    @Test func fallsBackToEnglishWhenNoSystemLanguageIsSupported() throws {
        try withDefaults { defaults in
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["fr-CA", "de-DE"] })

            #expect(preference.effectiveLanguage == .english)
        }
    }

    @Test func followingSystemKeepsTheRegionAndExplicitChoiceUsesTheLanguageLocale() throws {
        try withDefaults { defaults in
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["fr-CA", "es-MX"] })
            #expect(preference.effectiveLanguage == .spanish)
            #expect(preference.effectiveLocale == Locale(identifier: "es-MX"))
            #expect(NavigationPanelMetrics.kilometersText(meters: 1_500, language: .spanish, locale: preference.effectiveLocale) == "1.5")

            preference.selection = .spanish
            #expect(preference.effectiveLocale == AppLanguage.spanish.locale)
            #expect(NavigationPanelMetrics.kilometersText(meters: 1_500, language: .spanish, locale: preference.effectiveLocale) == "1,5")

            preference.selection = nil
            #expect(preference.effectiveLocale == Locale(identifier: "es-MX"))
        }
    }

    @Test func explicitSelectionAppliesImmediatelyAndSurvivesRelaunch() throws {
        try withDefaults { defaults in
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["en"] })
            preference.selection = .japanese
            #expect(preference.effectiveLanguage == .japanese)

            let relaunched = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["es-MX"] })
            #expect(relaunched.selection == .japanese)
            #expect(relaunched.effectiveLanguage == .japanese)
        }
    }

    @Test func returningToSystemImmediatelyReadsTheCurrentPreferredOrder() throws {
        try withDefaults { defaults in
            var preferredLanguages = ["en"]
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { preferredLanguages })
            preference.selection = .japanese
            preferredLanguages = ["fr", "pt-BR", "en"]
            preference.selection = nil
            #expect(preference.effectiveLanguage == .brazilianPortuguese)

            let relaunched = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["es-MX"] })
            #expect(relaunched.selection == nil)
            #expect(relaunched.effectiveLanguage == .spanish)
        }
    }

    @Test func systemLanguageRefreshKeepsAnExplicitSelection() throws {
        try withDefaults { defaults in
            var preferredLanguages = ["en"]
            let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { preferredLanguages })
            preferredLanguages = ["ja"]
            preference.refreshSystemLanguage()
            #expect(preference.effectiveLanguage == .japanese)

            preference.selection = .spanish
            preferredLanguages = ["zh-TW"]
            preference.refreshSystemLanguage()
            #expect(preference.effectiveLanguage == .spanish)
        }
    }

    private func withDefaults(_ test: (UserDefaults) throws -> Void) throws {
        let suite = "AppLanguagePreferenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try test(defaults)
    }
}
