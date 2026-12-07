import Foundation
import Testing
@testable import ZouZou

/// 用户中心：三行顺序、条款与隐私网址的唯一来源、版本文案、网页加载状态。
@MainActor
struct UserCenterTests {
    // MARK: - 行

    @Test func rowsAreTermsPrivacyAboutInOrder() {
        #expect(UserCenterRow.allCases.map(\.title) == ["用户条款", "隐私政策", "关于"])
    }

    // MARK: - 网址

    @Test func legalPagesUseWebsitePaths() {
        #expect(LegalPage.terms.path == "/terms/")
        #expect(LegalPage.privacy.path == "/privacy/")
        #expect(LegalPage.terms.title == "用户条款")
        #expect(LegalPage.privacy.title == "隐私政策")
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

    @Test func failureCopyIsThePlaceholderFromTheSpec() {
        #expect(LegalLinks.failureTitle == "页面打不开")
        #expect(LegalLinks.retryTitle == "再试一次")
        #expect(LegalLinks.loadTimeout == 15)
    }

    @Test func spinnerAppearsOnlyAfterTheHalfSecondDelay() async throws {
        let slow = WebPageModel(hasURL: true, spinnerDelay: 0.05)
        #expect(slow.showsSpinner == false)
        try await Task.sleep(for: .seconds(0.2))
        #expect(slow.showsSpinner == true)
    }

    @Test func fastLoadNeverShowsTheSpinner() async throws {
        let model = WebPageModel(hasURL: true, spinnerDelay: 0.05)
        model.didFinish()
        try await Task.sleep(for: .seconds(0.2))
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
        #expect(about.versionLine == "版本 1.1（2）")
    }

    @Test func nameFallsBackToBundleNameThenDefault() {
        #expect(AppAbout(infoDictionary: ["CFBundleName": "走走"]).name == "走走")
        #expect(AppAbout(infoDictionary: [:]).name == "走走")
    }

    @Test func missingVersionKeysShowPlaceholderInsteadOfCrashing() {
        #expect(AppAbout(infoDictionary: [:]).versionLine == "版本 —（—）")
        #expect(AppAbout(infoDictionary: nil).versionLine == "版本 —（—）")
        #expect(AppAbout(infoDictionary: [:]).version == "—")
        #expect(AppAbout(infoDictionary: [:]).build == "—")
    }

    @Test func emptyValuesCountAsMissing() {
        let about = AppAbout(infoDictionary: ["CFBundleShortVersionString": "", "CFBundleVersion": "7"])
        #expect(about.versionLine == "版本 —（7）")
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

    @Test func slowLoadFailsWhenTheTimeLimitPasses() async throws {
        let model = WebPageModel(hasURL: true, timeout: 0.05)
        try await Task.sleep(for: .seconds(0.3))
        #expect(model.state == .failed)
    }

    @Test func finishedLoadIsNotTurnedIntoAFailureByTheTimer() async throws {
        let model = WebPageModel(hasURL: true, timeout: 0.05)
        model.didFinish()
        try await Task.sleep(for: .seconds(0.3))
        #expect(model.state == .loaded)
    }

    @Test func retryRestartsTheTimer() async throws {
        let model = WebPageModel(hasURL: true, timeout: 0.05)
        try await Task.sleep(for: .seconds(0.3))
        model.retry()
        #expect(model.state == .loading)
        try await Task.sleep(for: .seconds(0.3))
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
