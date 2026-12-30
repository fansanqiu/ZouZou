import Foundation
import Testing
@testable import ZouZou

/// 首启引导的完成标记：只取决于点过第三屏主按钮，通知授权允许、拒绝或弹窗没出现都不影响。
@MainActor
struct OnboardingTests {
    @Test(arguments: [
        (AppLanguage.simplifiedChinese, "出发，不用等有空"),
        (.traditionalChinese, "出發，不用等有空"),
        (.english, "Just head out, no need to wait"),
        (.japanese, "思いついたら、すぐ出発"),
        (.spanish, "Sal sin esperar a tener tiempo"),
        (.brazilianPortuguese, "Saia sem esperar sobrar tempo"),
    ])
    func firstScreenOffersAnInvitationInTheAppLanguage(_ language: AppLanguage, _ title: String) {
        #expect(language.string("onboarding.intro.title", defaultValue: "", table: "Onboarding") == title)
    }

    @Test func deniedLocationOffersSettingsInTheAppLanguage() {
        let action = AppLanguage.japanese.string("onboarding.location.settings", defaultValue: "", table: "Onboarding")
        #expect(action == "設定を開く")
    }

    /// 方案 B 的标题高亮词必须出现在标题里，否则圈注落空。
    @Test(arguments: AppLanguage.allCases)
    func titleAccentAppearsInTitle(_ language: AppLanguage) {
        let pairs: [(String, String)] = [
            (
                language.string("onboarding.intro.title", defaultValue: "", table: "Onboarding"),
                language.string("onboarding.intro.title.accent", defaultValue: "", table: "Onboarding")
            ),
            (
                language.string("onboarding.plan.title", defaultValue: "", table: "Onboarding"),
                language.string("onboarding.plan.title.accent", defaultValue: "", table: "Onboarding")
            ),
            (
                language.string("onboarding.free.title", defaultValue: "", table: "Onboarding"),
                language.string("onboarding.free.title.accent", defaultValue: "", table: "Onboarding")
            ),
        ]
        for (title, accent) in pairs {
            #expect(!accent.isEmpty)
            #expect(title.contains(accent))
            #expect(!title.hasSuffix(".") && !title.hasSuffix("。") && !title.hasSuffix("．"))
        }
    }

    /// 默认展示方案 B，启动参数可切回方案 A。
    @Test func onboardingVariantDefaultsToGlassAndCanSwitchToClassic() {
        #expect(OnboardingVariant.resolve(nil) == .glass)
        #expect(OnboardingVariant.resolve("") == .glass)
        #expect(OnboardingVariant.resolve("b") == .glass)
        #expect(OnboardingVariant.resolve("A") == .classic)
        #expect(OnboardingVariant.resolve(" classic ") == .classic)
        #expect(OnboardingVariant.resolve("unknown") == .glass)
    }

    /// 标题 token 保留原文，高亮词合并成单个不可拆分 token。
    @Test func titleTokensKeepTextAndMergeHighlight() {
        let tokens = OnboardingTitleLayout.tokens(title: "想走就走，路线帮你算好", highlight: "算好")
        #expect(tokens.map(\.text).joined() == "想走就走，路线帮你算好")
        #expect(tokens.filter(\.isHighlight).map(\.text) == ["算好"])

        let english = OnboardingTitleLayout.tokens(title: "Say when, we’ll plan the route", highlight: "plan the route")
        #expect(english.map(\.text).joined() == "Say when, we’ll plan the route")
        #expect(english.filter(\.isHighlight).map(\.text) == ["plan the route"])
    }

    /// 含逗号的标题优先在逗号后断成两行。
    @Test func titleLayoutBreaksAfterComma() {
        let layout = OnboardingTitleLayout.layout(
            title: "放心走，到点喊你回家",
            highlight: "回家",
            maxWidth: 338,
            baseFontSize: 46
        )
        #expect(layout.lines.count == 2)
        #expect(layout.lines[0].map(\.text).joined() == "放心走，")
        #expect(layout.lines[1].map(\.text).joined() == "到点喊你回家")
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
