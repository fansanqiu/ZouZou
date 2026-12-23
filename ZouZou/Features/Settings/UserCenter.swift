import Foundation

/// 设置页各入口的显示顺序。
enum UserCenterRow: CaseIterable, Identifiable {
    case history
    case terms
    case privacy
    case language
    case about

    var id: Self { self }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .history: language.string("settings.history", defaultValue: "历史", table: "Settings")
        case .terms: LegalPage.terms.title(in: language)
        case .privacy: LegalPage.privacy.title(in: language)
        case .language: language.string("settings.language", defaultValue: "语言", table: "Settings")
        case .about: language.string("settings.about", defaultValue: "关于", table: "Settings")
        }
    }

    /// 行内图标圆里的符号（v2 §2.3）。
    var symbol: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .terms: "doc.text"
        case .privacy: "hand.raised"
        case .language: "globe"
        case .about: "info.circle"
        }
    }

    func value(about: AppAbout, selection: AppLanguage?, in language: AppLanguage) -> String? {
        switch self {
        case .language: LanguageSettings.title(for: selection, in: language)
        case .about: about.versionValue(in: language)
        default: nil
        }
    }

    /// 点这一行以 sheet 打开的页面。
    var page: SecondaryPage {
        switch self {
        case .history: .history
        case .terms: .terms
        case .privacy: .privacy
        case .language: .language
        case .about: .about
        }
    }
}

/// 二、三级页：一律下拉关闭，左上角只有一个关闭按钮，没有返回。
enum SecondaryPage {
    case userCenter
    case terms
    case privacy
    case language
    case about
    case search
    case history
    /// 历史详情：从历史列表 push 进来，关闭后回到列表。
    case historyDetail

    init(_ legal: LegalPage) {
        switch legal {
        case .terms: self = .terms
        case .privacy: self = .privacy
        }
    }

    /// 供尚未接入语言环境的搜索页使用。
    var closeLabel: String { closeLabel(in: .simplifiedChinese) }

    func closeLabel(in language: AppLanguage) -> String {
        switch self {
        case .userCenter: language.string("settings.close", defaultValue: "关闭设置", table: "Settings")
        case .terms: language.string("settings.close.terms", defaultValue: "关闭用户条款", table: "Settings")
        case .privacy: language.string("settings.close.privacy", defaultValue: "关闭隐私政策", table: "Settings")
        case .language: language.string("settings.close.language", defaultValue: "关闭语言设置", table: "Settings")
        case .about: language.string("settings.close.about", defaultValue: "关闭关于页", table: "Settings")
        case .search: language.string("settings.close.search", defaultValue: "关闭搜索", table: "Settings")
        case .history: language.string("settings.close.history", defaultValue: "关闭历史", table: "Settings")
        case .historyDetail: language.string("settings.close.historyDetail", defaultValue: "关闭历史详情", table: "Settings")
        }
    }
}

/// nil 对应「跟随系统」，语言自称在所有界面语言下相同。
enum LanguageSettings {
    static let options: [AppLanguage?] = [nil] + AppLanguage.allCases.map(Optional.some)

    static func title(for option: AppLanguage?, in language: AppLanguage) -> String {
        switch option {
        case nil: language.string("settings.language.followSystem", defaultValue: "跟随系统", table: "Settings")
        case .simplifiedChinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .english: "English"
        case .japanese: "日本語"
        case .spanish: "Español"
        case .brazilianPortuguese: "Português (Brasil)"
        }
    }
}

/// 条款与隐私政策网址的唯一来源：改这里一处，两行都跟着变。
/// 页面内容在仓库的 web/ 里（/terms/、/privacy/）。换域名只改 `siteRoot` 这一行。
enum LegalLinks {
    static let siteRoot: URL? = URL(string: "https://zouzou.airhost.site")
    /// 网页加载超时（秒）：不得短于 15。同时用作 URLRequest 超时和自己的总时长计时。
    static let loadTimeout: TimeInterval = 15

    static func loadingTitle(in language: AppLanguage) -> String {
        language.string("settings.legal.loading", defaultValue: "正在打开", table: "Settings")
    }

    static func failureTitle(in language: AppLanguage) -> String {
        language.string("settings.legal.failure", defaultValue: "页面打不开", table: "Settings")
    }

    static func retryTitle(in language: AppLanguage) -> String {
        language.string("settings.legal.retry", defaultValue: "再试一次", table: "Settings")
    }
}

/// 条款类网页。路径与 web/ 目录一致。
enum LegalPage: String, Identifiable {
    case terms
    case privacy

    var id: Self { self }

    /// 行标题，与设置页里的行一致。
    func title(in language: AppLanguage) -> String {
        switch self {
        case .terms: language.string("settings.terms", defaultValue: "用户条款", table: "Settings")
        case .privacy: language.string("settings.privacy", defaultValue: "隐私政策", table: "Settings")
        }
    }

    func failureLabel(in language: AppLanguage) -> String {
        language.string("settings.legal.failureLabel", defaultValue: "\(title(in: language))打不开", table: "Settings")
    }

    /// 网站里的路径；web/terms/index.html、web/privacy/index.html。
    var path: String {
        switch self {
        case .terms: "/terms/"
        case .privacy: "/privacy/"
        }
    }

    /// 完整网址；根地址没配好时为 nil。
    func url(root: URL? = LegalLinks.siteRoot) -> URL? {
        guard let root, var components = URLComponents(url: root, resolvingAgainstBaseURL: false) else { return nil }
        components.path = path
        return components.url
    }

    /// 带超时的加载请求。
    func request(root: URL? = LegalLinks.siteRoot) -> URLRequest? {
        guard let url = url(root: root) else { return nil }
        return URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: LegalLinks.loadTimeout)
    }

    /// 加载失败时显示的网址文字：有完整网址就显示完整网址，没配根地址时才退回路径。
    func addressText(root: URL? = LegalLinks.siteRoot) -> String {
        url(root: root)?.absoluteString ?? path
    }
}

/// 关于页的版本信息：名称、版本号、构建号全部读自 Info.plist，不写死。
struct AppAbout {
    let name: String
    let version: String
    let build: String

    /// 缺失时显示的长横线，不显示 "nil"。
    private static let missing = "—"

    init(infoDictionary: [String: Any]?) {
        let info = infoDictionary ?? [:]
        name = Self.text(info["CFBundleDisplayName"])
            ?? Self.text(info["CFBundleName"])
            ?? "走走"
        version = Self.text(info["CFBundleShortVersionString"]) ?? Self.missing
        build = Self.text(info["CFBundleVersion"]) ?? Self.missing
    }

    /// App 图标的文件名：取 Info.plist 里主图标列表的最后一个（最大的一张）；没有就返回 nil。
    static func iconName(infoDictionary: [String: Any]?) -> String? {
        let icons = infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let files = primary?["CFBundleIconFiles"] as? [String]
        return files?.last(where: { !$0.isEmpty })
    }

    /// 当前 App 的版本信息。
    static var current: AppAbout { AppAbout(infoDictionary: Bundle.main.infoDictionary) }

    func versionValue(in language: AppLanguage) -> String {
        language.string("settings.about.versionValue", defaultValue: "\(version)（\(build)）", table: "Settings")
    }

    func versionLine(in language: AppLanguage) -> String {
        let value = versionValue(in: language)
        return language.string("settings.about.versionLine", defaultValue: "版本 \(value)", table: "Settings")
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
