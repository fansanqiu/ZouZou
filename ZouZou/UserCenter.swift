import Foundation
import Observation

/// 用户中心的四行：顺序固定，测试里锁死。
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
        case .userCenter: "关闭用户中心"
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

    /// 行标题，与用户中心里的行一致。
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

    /// 「1.1（2）」：用户中心「关于」行右侧的值。
    var versionValue: String { "\(version)（\(build)）" }

    /// 「版本 1.1（2）」。
    var versionLine: String { "版本 \(version)（\(build)）" }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// 延时执行：生产环境按真实时间等待，测试注入手动时钟，不再依赖真实等待。
@MainActor
protocol DelayScheduler {
    /// 到点后执行 `action`，返回可取消的句柄。
    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any DelayToken
}

/// `DelayScheduler` 返回的句柄：取消后到点不再执行。
@MainActor
protocol DelayToken {
    func cancel()
}

/// 真实时间：到点后执行。
@MainActor
final class LiveDelayScheduler: DelayScheduler {
    private final class Token: DelayToken {
        let task: Task<Void, Never>

        init(task: Task<Void, Never>) { self.task = task }

        func cancel() { task.cancel() }
    }

    nonisolated init() {}

    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any DelayToken {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            action()
        }
        return Token(task: task)
    }
}

/// 内置网页的加载状态：加载中显示系统转圈，失败显示网址和「重试」，绝不留白屏。
@MainActor
@Observable
final class WebPageModel {
    enum State: Equatable {
        case loading
        case loaded
        case failed
    }

    private(set) var state: State
    /// 每次重试加一；网页视图据此重新加载。
    private(set) var reloadToken = 0
    private let hasURL: Bool
    private let timeout: TimeInterval
    private let spinnerDelay: TimeInterval
    private let scheduler: any DelayScheduler
    private var watchdog: (any DelayToken)?
    private var spinnerToken: (any DelayToken)?
    /// 转圈延迟出现：0.5 秒内加载完就不闪那一下。
    private(set) var showsSpinner = false

    /// 没有网址时直接算失败：不加载、不留白屏。
    /// `timeout` 是整页加载的总时长上限，默认 15 秒；URLRequest 自带的超时只管「多久没收到数据」，所以另设计时。
    init(hasURL: Bool, timeout: TimeInterval = LegalLinks.loadTimeout, spinnerDelay: TimeInterval = 0.5,
         scheduler: any DelayScheduler = LiveDelayScheduler()) {
        self.hasURL = hasURL
        self.timeout = timeout
        self.spinnerDelay = spinnerDelay
        self.scheduler = scheduler
        state = hasURL ? .loading : .failed
        if hasURL {
            startWatchdog()
            scheduleSpinner()
        }
    }

    func didFinish() {
        guard state == .loading else { return }
        watchdog?.cancel()
        spinnerToken?.cancel()
        state = .loaded
    }

    /// 取消（-999）是切换页面时的正常现象，不算失败；已经加载完的页面也不再被旧错误覆盖。
    func didFail(_ error: Error) {
        guard state == .loading else { return }
        if (error as? URLError)?.code == .cancelled { return }
        watchdog?.cancel()
        spinnerToken?.cancel()
        state = .failed
    }

    func retry() {
        guard hasURL else { return }
        state = .loading
        reloadToken += 1
        startWatchdog()
        scheduleSpinner()
    }

    /// 超过 `spinnerDelay` 还在加载才显示转圈。
    private func scheduleSpinner() {
        spinnerToken?.cancel()
        showsSpinner = false
        spinnerToken = scheduler.schedule(after: spinnerDelay) { [weak self] in
            self?.showsSpinner = true
        }
    }

    /// 超过时限还在加载就算失败。
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = scheduler.schedule(after: timeout) { [weak self] in
            self?.didFail(URLError(.timedOut))
        }
    }
}
