import SwiftUI
import WebKit

/// 用户中心入口页：顶部头像与名字，下面固定四行——历史、用户条款、隐私政策、关于。
/// 入口：首页面板 44pt 头像。不碰选点页和地图。
struct UserCenterSheet: View {
    var body: some View {
        NavigationStack {
            UserCenterView()
                .secondaryPage(.userCenter)
        }
    }
}

extension View {
    /// 二、三级页统一的关闭方式：下拉关闭，右上角只有一个系统关闭按钮，没有返回。
    /// 挂在 sheet 内 NavigationStack 的根页上。
    func secondaryPage(_ page: SecondaryPage) -> some View {
        modifier(SecondaryPageChrome(page: page))
    }
}

private struct SecondaryPageChrome: ViewModifier {
    let page: SecondaryPage
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) {
                        dismiss()
                    }
                    .accessibilityLabel(page.closeLabel)
                }
            }
    }
}

struct UserCenterView: View {
    /// 四行都以 sheet 打开，同一时间只有一张。
    @State private var presentedRow: UserCenterRow?
    @State private var showingProfile = false
    @State private var store = ProfileStore()

    var body: some View {
        List {
            Section {
                profileEntry
                    .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
            }
            Section {
                ForEach(UserCenterRow.allCases) { row in
                    Button {
                        presentedRow = row
                    } label: {
                        rowLabel(row.title)
                    }
                    .foregroundStyle(.primary)
                    // 不用 .ignore：保留系统按钮 trait，读作「标题，按钮」。
                    .accessibilityHint(row == .terms || row == .privacy ? "在 App 内打开网页" : "")
                }
            }
        }
        // 卡片到列表比系统默认分组间距略大，让卡片独立出来。
        .listSectionSpacing(20)
        .navigationTitle("用户中心")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingProfile) {
            ProfileEditView(store: store)
        }
        .sheet(item: $presentedRow) { row in
            switch row {
            case .history: HistorySheet()
            case .terms: LegalPageSheet(page: .terms)
            case .privacy: LegalPageSheet(page: .privacy)
            case .about: AboutSheet()
            }
        }
    }

    /// 名字和头像的唯一入口：整张卡可点，进编辑页。spec §4.1。
    /// 不设账号：名字和头像只在这台手机上，没填时显示「还没填名字」，不出现「未设置」。
    /// 辅助功能字号下也保持一行：箭头不能掉到下一行，名字和说明改为换行。
    private var profileEntry: some View {
        Button {
            showingProfile = true
        } label: {
            HStack(spacing: 16) {
                AvatarView(image: store.avatar, version: store.avatarFile, size: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.name ?? "还没填名字")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(store.name == nil ? Color(.secondaryLabel) : Color(.label))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("不设账号，数据只在这台手机上")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("名字和头像")
        .accessibilityValue(store.name ?? "还没填名字")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("打开编辑")
    }

    private func rowLabel(_ title: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

/// 头像：有图显示方形原图的圆形裁切（存的是方形，圆切只在显示层）；没图显示人形图标。
/// 底是 tertiarySystemFill，人形用 secondaryLabel。图标本身作装饰，读屏不念。
struct AvatarView: View {
    var image: UIImage?
    /// 头像文件名：换了头像它就变，用来触发 0.15 秒淡入。
    var version: String?
    var size: CGFloat = 72

    var body: some View {
        ZStack {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    // 半身人形在前，圆底在后：整圆的底色是 tertiarySystemFill。
                    Image(systemName: "person.crop.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(.secondaryLabel), Color(.tertiarySystemFill))
                        .font(.system(size: size))
                }
            }
            .id(version)
            .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.15), value: version)
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// 关于：从用户中心以 sheet 打开，关闭方式与其他二级页一致。
struct AboutSheet: View {
    var body: some View {
        NavigationStack {
            AboutView()
                .secondaryPage(.about)
        }
    }
}

/// 关于：名称、版本和构建号都读自 Info.plist。
struct AboutView: View {
    private let about = AppAbout.current

    /// 从 bundle 读到的 App 图标；读不到就不显示（不新建素材）。
    private var appIcon: UIImage? {
        AppAbout.iconName(infoDictionary: Bundle.main.infoDictionary).flatMap { UIImage(named: $0) }
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    if let appIcon {
                        // 系统 App 图标的圆角约为边长的 22.37%。
                        Image(uiImage: appIcon)
                            .resizable()
                            .frame(width: 80, height: 80)
                            .clipShape(.rect(cornerRadius: 80 * 0.2237, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    Text(about.name)
                        .font(.title2.weight(.semibold))
                    Text(about.versionLine)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(Color.clear)
            Section {
                LabeledContent("版本") {
                    Text(about.version).foregroundStyle(.secondary)
                }
                LabeledContent("构建") {
                    Text(about.build).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 内置网页：加载中转圈，失败显示网址和「重试」，不弹 Alert，也不留白屏。
struct LegalPageSheet: View {
    let page: LegalPage
    @State private var model: WebPageModel
    private let url: URL?
    private let request: URLRequest?

    init(page: LegalPage) {
        self.page = page
        let url = page.url()
        self.url = url
        request = page.request()
        _model = State(initialValue: WebPageModel(hasURL: url != nil))
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.state == .failed {
                    failure
                } else if let request {
                    LegalWebView(request: request, model: model, reloadToken: model.reloadToken)
                        .overlay {
                            if model.state == .loading, model.showsSpinner {
                                VStack(spacing: 10) {
                                    ProgressView()
                                        .controlSize(.large)
                                    Text("正在打开")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color(.systemBackground))
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("正在打开")
                            }
                        }
                }
            }
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
            .secondaryPage(SecondaryPage(page))
        }
    }

    private var failure: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(LegalLinks.failureTitle)
                .font(.headline)
            // 完整网址：次要色，可换行，不截断。
            Text(page.addressText())
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .textSelection(.enabled)
            Button(LegalLinks.retryTitle) { model.retry() }
                .buttonStyle(.bordered)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(page.title)打不开")
    }
}

/// 系统网页控件（WKWebView）：把加载成败回报给 WebPageModel。
private struct LegalWebView: UIViewRepresentable {
    let request: URLRequest
    let model: WebPageModel
    let reloadToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.loadedToken = reloadToken
        webView.load(request)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedToken != reloadToken else { return }
        context.coordinator.loadedToken = reloadToken
        webView.load(request)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: WebPageModel
        var loadedToken = -1

        init(model: WebPageModel) {
            self.model = model
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.didFinish()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            model.didFail(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            model.didFail(error)
        }

        /// 首页 4xx/5xx 也算打不开，交给失败状态显示网址和「重试」。
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse
        ) async -> WKNavigationResponsePolicy {
            if navigationResponse.isForMainFrame,
               let response = navigationResponse.response as? HTTPURLResponse,
               response.statusCode >= 400 {
                model.didFail(URLError(.badServerResponse))
                return .cancel
            }
            return .allow
        }
    }
}
