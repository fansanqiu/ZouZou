import Foundation
import Observation

/// 设置页的四行：顺序固定，测试里锁死。
enum UserCenterRow: CaseIterable, Identifiable {
    case history
    case terms
    case privacy
    case about

    var id: Self { self }

    /// 行标题：「历史」「用户条款」「隐私政策」「关于」。
    var title: String {
        switch self {
        case .history: "历史"
        case .terms: "用户条款"
        case .privacy: "隐私政策"
        case .about: "关于"
        }
    }

    /// 行内图标圆里的符号（v2 §2.3）。
    var symbol: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .terms: "doc.text"
        case .privacy: "hand.raised"
        case .about: "info.circle"
        }
    }

    /// 行右侧的值：只有「关于」显示版本号（读 `AppAbout`），其余三行没有（v2 §2.3）。
    func value(about: AppAbout) -> String? {
        self == .about ? about.versionValue : nil
    }

    // 1.3 评审遗留：这个属性没有调用方（打开哪一页由 UserCenterView 自己映射），确认后可删。
    /// 点这一行以 sheet 打开的页面。
    var page: SecondaryPage {
        switch self {
        case .history: .history
        case .terms: .terms
        case .privacy: .privacy
        case .about: .about
        }
    }
}

/// 二、三级页：一律下拉关闭，左上角只有一个关闭按钮，没有返回。
enum SecondaryPage {
    case userCenter
    case terms
    case privacy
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

    /// 关闭按钮的读屏标签：「关闭」加页名。
    var closeLabel: String {
        switch self {
        case .userCenter: "关闭设置"
        case .terms: "关闭用户条款"
        case .privacy: "关闭隐私政策"
        case .about: "关闭关于页"
        case .search: "关闭搜索"
        case .history: "关闭历史"
        case .historyDetail: "关闭历史详情"
        }
    }
}

/// 条款与隐私政策网址的唯一来源：改这里一处，两行都跟着变。
/// 页面内容在仓库的 web/ 里（/terms/、/privacy/）。换域名只改 `siteRoot` 这一行。
enum LegalLinks {
    static let siteRoot: URL? = URL(string: "https://zouzou.airhost.site")
    /// 网页加载超时（秒）：不得短于 15。同时用作 URLRequest 超时和自己的总时长计时。
    static let loadTimeout: TimeInterval = 15
    /// 失败页的标题与按钮（占位文案，改这一处）。
    static let failureTitle = "页面打不开"
    static let retryTitle = "再试一次"
}

/// 条款类网页。路径与 web/ 目录一致。
enum LegalPage: String, Identifiable {
    case terms
    case privacy

    var id: Self { self }

    /// 行标题，与设置页里的行一致。
    var title: String {
        switch self {
        case .terms: "用户条款"
        case .privacy: "隐私政策"
        }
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

    /// 「1.1（2）」：设置页「关于」行右侧的值。
    var versionValue: String { "\(version)（\(build)）" }

    /// 「版本 1.1（2）」。
    var versionLine: String { "版本 \(version)（\(build)）" }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
