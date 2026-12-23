import Foundation
import Testing
@testable import ZouZou

/// 设置页：入口顺序和显示文案、条款与隐私网址的唯一来源、版本文案、网页加载状态。
@MainActor
struct UserCenterTests {
    // MARK: - 行

    @Test func rowsAreHistoryTermsPrivacyLanguageAboutInOrder() {
        #expect(UserCenterRow.allCases.map { $0.title(in: .simplifiedChinese) } == ["历史", "用户条款", "隐私政策", "语言", "关于"])
    }

    @Test func languageRowShowsSystemChoiceOrExplicitLanguageName() {
        let about = AppAbout(infoDictionary: nil)
        let row = UserCenterRow.language
        #expect(row.title(in: .japanese) == "言語")
        #expect(row.value(about: about, selection: nil, in: .japanese) == "システム設定に従う")
        #expect(row.value(about: about, selection: .brazilianPortuguese, in: .japanese) == "Português (Brasil)")
    }

    @Test func languagePickerStartsWithSystemChoiceThenUsesEachLanguageOwnName() {
        let titles = LanguageSettings.options.map { LanguageSettings.title(for: $0, in: .english) }
        #expect(titles == ["Follow System", "简体中文", "繁體中文", "English", "日本語", "Español", "Português (Brasil)"])
    }

    // MARK: - 行内图标与值（v2 §2.3）

    @Test func rowSymbolsMatchTheSpec() {
        #expect(UserCenterRow.allCases.map(\.symbol) == ["clock.arrow.circlepath", "doc.text", "hand.raised", "globe", "info.circle"])
    }

    @Test func historyAndLegalRowsHaveNoValueAndAboutShowsTheVersion() {
        let about = AppAbout(infoDictionary: ["CFBundleShortVersionString": "1.1", "CFBundleVersion": "2"])
        #expect(UserCenterRow.history.value(about: about, selection: nil, in: .simplifiedChinese) == nil)
        #expect(UserCenterRow.terms.value(about: about, selection: nil, in: .simplifiedChinese) == nil)
        #expect(UserCenterRow.privacy.value(about: about, selection: nil, in: .simplifiedChinese) == nil)
        #expect(UserCenterRow.about.value(about: about, selection: nil, in: .simplifiedChinese) == "1.1（2）")
    }

    @Test func versionValueFallsBackToPlaceholders() {
        #expect(AppAbout(infoDictionary: nil).versionValue(in: .simplifiedChinese) == "—（—）")
    }

    // MARK: - 关闭

    /// 每行都以 sheet 打开各自的页面；关于不再 push。
    @Test func everyRowOpensItsOwnSheetPage() {
        #expect(UserCenterRow.allCases.map(\.page) == [.history, .terms, .privacy, .language, .about])
        #expect(SecondaryPage(LegalPage.terms) == .terms)
        #expect(SecondaryPage(LegalPage.privacy) == .privacy)
    }

    /// 右上角唯一的关闭按钮：读屏念「关闭」加页名，不只念「关闭」。
    @Test func closeButtonsHaveReadableLabels() {
        #expect(SecondaryPage.userCenter.closeLabel(in: .simplifiedChinese) == "关闭设置")
        #expect(SecondaryPage.terms.closeLabel(in: .simplifiedChinese) == "关闭用户条款")
        #expect(SecondaryPage.privacy.closeLabel(in: .simplifiedChinese) == "关闭隐私政策")
        #expect(SecondaryPage.language.closeLabel(in: .simplifiedChinese) == "关闭语言设置")
        #expect(SecondaryPage.about.closeLabel(in: .simplifiedChinese) == "关闭关于页")
        #expect(SecondaryPage.search.closeLabel(in: .simplifiedChinese) == "关闭搜索")
        #expect(SecondaryPage.history.closeLabel(in: .simplifiedChinese) == "关闭历史")
        #expect(SecondaryPage.historyDetail.closeLabel(in: .simplifiedChinese) == "关闭历史详情")
    }

    // MARK: - 网址

    @Test func legalPagesUseWebsitePaths() {
        #expect(LegalPage.terms.path == "/terms/")
        #expect(LegalPage.privacy.path == "/privacy/")
        #expect(LegalPage.terms.title(in: .simplifiedChinese) == "用户条款")
        #expect(LegalPage.privacy.title(in: .simplifiedChinese) == "隐私政策")
    }

    @Test func urlIsBuiltFromTheSingleSiteRoot() throws {
        let root = try #require(URL(string: "https://example.test"))
        #expect(LegalPage.terms.url(root: root)?.absoluteString == "https://example.test/terms/")
        #expect(LegalPage.privacy.url(root: root)?.absoluteString == "https://example.test/privacy/")
    }

    @Test func rootWithTrailingSlashDoesNotDoubleSlash() throws {
        let root = try #require(URL(string: "https://example.test/"))
        #expect(LegalPage.privacy.url(root: root)?.absoluteString == "https://example.test/privacy/")
    }

    @Test func configuredSiteRootGivesTheFullTermsAndPrivacyURLs() {
        #expect(LegalLinks.siteRoot?.absoluteString == "https://zouzou.airhost.site")
        #expect(LegalPage.terms.url()?.absoluteString == "https://zouzou.airhost.site/terms/")
        #expect(LegalPage.privacy.url()?.absoluteString == "https://zouzou.airhost.site/privacy/")
    }

    @Test func failureTextShowsTheFullURLNotJustThePath() {
        #expect(LegalPage.terms.addressText() == "https://zouzou.airhost.site/terms/")
        #expect(LegalPage.privacy.addressText() == "https://zouzou.airhost.site/privacy/")
        #expect(LegalPage.privacy.addressText().hasPrefix("https://"))
    }

    @Test func legalPagesShowLoadingFailureAndRetryInTheCurrentLanguage() {
        #expect(LegalLinks.loadingTitle(in: .english) == "Opening…")
        #expect(LegalLinks.failureTitle(in: .english) == "Couldn’t open the page")
        #expect(LegalLinks.retryTitle(in: .english) == "Try Again")
        #expect(LegalPage.privacy.failureLabel(in: .english) == "Couldn’t open Privacy Policy")
        #expect(LegalLinks.failureTitle(in: .simplifiedChinese) == "页面打不开")
        #expect(LegalLinks.retryTitle(in: .simplifiedChinese) == "再试一次")
    }

    @Test func spinnerAppearsOnlyAfterTheHalfSecondDelay() {
        let clock = ManualScheduler()
        let slow = WebPageModel(hasURL: true, spinnerDelay: 0.5, scheduler: clock)
        #expect(slow.showsSpinner == false)
        clock.advance(by: 0.4)
        #expect(slow.showsSpinner == false)
        clock.advance(by: 0.1)
        #expect(slow.showsSpinner == true)
    }

    @Test func fastLoadNeverShowsTheSpinner() {
        let clock = ManualScheduler()
        let model = WebPageModel(hasURL: true, spinnerDelay: 0.5, scheduler: clock)
        model.didFinish()
        clock.advance(by: LegalLinks.loadTimeout)
        #expect(model.showsSpinner == false)
        #expect(model.state == .loaded)
    }

    // MARK: - App 图标

    @Test func iconNameIsTheLastPrimaryIconFile() {
        let info: [String: Any] = [
            "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon60x60", "AppIcon76x76"]]],
        ]
        #expect(AppAbout.iconName(infoDictionary: info) == "AppIcon76x76")
    }

    @Test func iconNameIsNilWhenInfoHasNoIcons() {
        #expect(AppAbout.iconName(infoDictionary: [:]) == nil)
        #expect(AppAbout.iconName(infoDictionary: nil) == nil)
        #expect(AppAbout.iconName(infoDictionary: ["CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": []]]]) == nil)
    }

    @Test func loadTimeoutIsFifteenSecondsAndUsedByTheRequest() {
        #expect(LegalLinks.loadTimeout == 15)
        #expect(LegalPage.terms.request()?.timeoutInterval == 15)
        #expect(LegalPage.privacy.request()?.timeoutInterval == 15)
    }

    @Test func withoutSiteRootThereIsNoURLAndAddressFallsBackToPath() {
        #expect(LegalPage.terms.request(root: nil) == nil)
        #expect(LegalPage.terms.url(root: nil) == nil)
        #expect(LegalPage.terms.addressText(root: nil) == "/terms/")
    }

    @Test func addressTextShowsFullURLWhenRootIsSet() throws {
        let root = try #require(URL(string: "https://example.test"))
        #expect(LegalPage.privacy.addressText(root: root) == "https://example.test/privacy/")
    }

    // MARK: - 版本

    @Test func versionLineReadsNameVersionAndBuildFromInfoDictionary() {
        let info: [String: Any] = [
            "CFBundleDisplayName": "走走",
            "CFBundleShortVersionString": "1.1",
            "CFBundleVersion": "2",
        ]
        let about = AppAbout(infoDictionary: info)
        #expect(about.name == "走走")
        #expect(about.version == "1.1")
        #expect(about.build == "2")
        #expect(about.versionLine(in: .simplifiedChinese) == "版本 1.1（2）")
        #expect(about.versionLine(in: .english) == "Version 1.1 (2)")
    }

    @Test func nameFallsBackToBundleNameThenDefault() {
        #expect(AppAbout(infoDictionary: ["CFBundleName": "走走"]).name == "走走")
        #expect(AppAbout(infoDictionary: [:]).name == "走走")
    }

    @Test func missingVersionKeysShowPlaceholderInsteadOfCrashing() {
        #expect(AppAbout(infoDictionary: [:]).versionLine(in: .simplifiedChinese) == "版本 —（—）")
        #expect(AppAbout(infoDictionary: nil).versionLine(in: .simplifiedChinese) == "版本 —（—）")
        #expect(AppAbout(infoDictionary: [:]).version == "—")
        #expect(AppAbout(infoDictionary: [:]).build == "—")
    }

    @Test func emptyValuesCountAsMissing() {
        let about = AppAbout(infoDictionary: ["CFBundleShortVersionString": "", "CFBundleVersion": "7"])
        #expect(about.versionLine(in: .simplifiedChinese) == "版本 —（7）")
    }

    // MARK: - 网页加载状态

    @Test func newModelStartsLoadingWhenThereIsAnAddress() {
        let model = WebPageModel(hasURL: true)
        #expect(model.state == .loading)
    }

    @Test func missingURLFailsImmediatelyInsteadOfShowingBlank() {
        let model = WebPageModel(hasURL: false)
        #expect(model.state == .failed)
    }

    @Test func loadSuccessMovesToLoaded() {
        let model = WebPageModel(hasURL: true)
        model.didFinish()
        #expect(model.state == .loaded)
    }

    @Test func loadErrorMovesToFailed() {
        let model = WebPageModel(hasURL: true)
        model.didFail(URLError(.notConnectedToInternet))
        #expect(model.state == .failed)
    }

    @Test func cancelledNavigationIsNotAFailure() {
        let model = WebPageModel(hasURL: true)
        model.didFail(URLError(.cancelled))
        #expect(model.state == .loading)
    }

    @Test func lateErrorAfterLoadedDoesNotReplaceThePage() {
        let model = WebPageModel(hasURL: true)
        model.didFinish()
        model.didFail(URLError(.timedOut))
        #expect(model.state == .loaded)
    }

    @Test func retryGoesBackToLoadingAndAsksForAReload() {
        let model = WebPageModel(hasURL: true)
        model.didFail(URLError(.timedOut))
        let before = model.reloadToken
        model.retry()
        #expect(model.state == .loading)
        #expect(model.reloadToken == before + 1)
    }

    @Test func slowLoadFailsWhenTheTimeLimitPasses() {
        let clock = ManualScheduler()
        let model = WebPageModel(hasURL: true, scheduler: clock)
        #expect(model.state == .loading)
        clock.advance(by: LegalLinks.loadTimeout)
        #expect(model.state == .failed)
    }

    @Test func finishedLoadIsNotTurnedIntoAFailureByTheTimer() {
        let clock = ManualScheduler()
        let model = WebPageModel(hasURL: true, scheduler: clock)
        model.didFinish()
        clock.advance(by: LegalLinks.loadTimeout)
        #expect(model.state == .loaded)
    }

    @Test func retryRestartsTheTimer() {
        let clock = ManualScheduler()
        let model = WebPageModel(hasURL: true, scheduler: clock)
        clock.advance(by: LegalLinks.loadTimeout)
        #expect(model.state == .failed)
        model.retry()
        #expect(model.state == .loading)
        clock.advance(by: LegalLinks.loadTimeout)
        #expect(model.state == .failed)
    }

    @Test func retryWithoutURLStaysFailed() {
        let model = WebPageModel(hasURL: false)
        let before = model.reloadToken
        model.retry()
        #expect(model.state == .failed)
        #expect(model.reloadToken == before)
    }
}

/// 手动时钟：计时只在测试调用 `advance(by:)` 时推进，不再依赖真实等待。
@MainActor
private final class ManualScheduler: DelayScheduler {
    private final class Token: DelayToken {
        let due: TimeInterval
        let action: @MainActor () -> Void
        var isCancelled = false

        init(due: TimeInterval, action: @escaping @MainActor () -> Void) {
            self.due = due
            self.action = action
        }

        func cancel() { isCancelled = true }
    }

    private var now: TimeInterval = 0
    private var tokens: [Token] = []

    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any DelayToken {
        let token = Token(due: now + seconds, action: action)
        tokens.append(token)
        return token
    }

    /// 推进时钟，按到期先后执行到点的动作；已取消的只丢弃、不执行。
    func advance(by seconds: TimeInterval) {
        now += seconds
        while let next = tokens.filter({ $0.due <= now }).min(by: { $0.due < $1.due }) {
            tokens.removeAll { $0 === next }
            if !next.isCancelled { next.action() }
        }
    }
}
