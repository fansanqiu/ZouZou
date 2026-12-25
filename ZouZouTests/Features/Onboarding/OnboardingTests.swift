import Foundation
import Testing
@testable import ZouZou

/// 首启引导为单屏欢迎：点主按钮直接进入主界面，不前置请求定位或通知权限。
@MainActor
struct OnboardingTests {
    @Test(arguments: [
        (AppLanguage.simplifiedChinese, "出去走走吧。"),
        (.traditionalChinese, "出去走走吧。"),
        (.english, "Let’s go outside."),
        (.japanese, "外に出かけよう。"),
        (.spanish, "Salgamos un rato."),
        (.brazilianPortuguese, "Vamos sair um pouco."),
    ])
    func firstScreenOffersAnInvitationInTheAppLanguage(_ language: AppLanguage, _ title: String) {
        #expect(language.string("onboarding.intro.title", defaultValue: "", table: "Onboarding") == title)
    }

    @Test(arguments: [
        (AppLanguage.simplifiedChinese, "打开地图"),
        (.traditionalChinese, "打開地圖"),
        (.english, "Open map"),
        (.japanese, "地図を開く"),
        (.spanish, "Abrir mapa"),
        (.brazilianPortuguese, "Abrir mapa"),
    ])
    func primaryActionOpensMapInTheAppLanguage(_ language: AppLanguage, _ action: String) {
        #expect(language.string("onboarding.intro.action", defaultValue: "", table: "Onboarding") == action)
    }

    @Test(arguments: [
        (AppLanguage.simplifiedChinese, "走走使用当前位置"),
        (.traditionalChinese, "走走使用目前位置"),
        (.english, "Your current location"),
        (.japanese, "現在地を使って"),
        (.spanish, "Usamos tu ubicación actual"),
        (.brazilianPortuguese, "Usamos sua localização atual"),
    ])
    func systemLocationPromptExplainsThePurpose(_ language: AppLanguage, _ prefix: String) throws {
        let url = try #require(Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"))
        let bundle = try #require(Bundle(url: url))
        let purpose = bundle.localizedString(forKey: "NSLocationWhenInUseUsageDescription", value: nil, table: "InfoPlist")

        #expect(purpose.hasPrefix(prefix))
    }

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
}
