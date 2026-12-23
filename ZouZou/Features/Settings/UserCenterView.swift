import SwiftUI
import WebKit

enum SettingsSheetLayout {
    static let height: CGFloat = 530
    static let sportSettingsHeight: CGFloat = 452
}

/// 设置和各二级页面使用同一套关闭方式。
struct UserCenterSheet: View {
    var body: some View {
        NavigationStack {
            UserCenterView()
                .secondaryPage(.userCenter)
        }
    }
}

extension View {
    func settingsSheetPresentation() -> some View {
        presentationDetents([.height(SettingsSheetLayout.height)])
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.disabled)
    }

    /// 二、三级页统一的关闭方式：下拉关闭，左上角只有一个系统关闭按钮，没有返回。
    /// 挂在 sheet 内 NavigationStack 的根页上。
    func secondaryPage(_ page: SecondaryPage) -> some View {
        modifier(SecondaryPageChrome(page: page))
    }
}

private struct SecondaryPageChrome: ViewModifier {
    let page: SecondaryPage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .close) {
                        dismiss()
                    }
                    .accessibilityLabel(page.closeLabel(in: language))
                }
            }
    }
}

struct UserCenterView: View {
    @State private var presentedRow: UserCenterRow?
    @Environment(\.appLanguage) private var language
    @Environment(AppLanguagePreference.self) private var preference
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var about: AppAbout { .current }

    var body: some View {
        List {
            Section {
                ForEach(UserCenterRow.allCases) { row in
                    let title = row.title(in: language)
                    let value = row.value(about: about, selection: preference.selection, in: language)
                    Button {
                        presentedRow = row
                    } label: {
                        rowLabel(row, title: title, value: value)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel(title)
                    .accessibilityValue(row == .language ? value ?? "" : "")
                    .accessibilityHint(row == .terms || row == .privacy ? opensWebHint : "")
                    // 分隔线从标题左沿开始（v2 §2.2）：系统默认起点已经对齐到标题，不再加偏移（实测加 42 会偏到标题右边约 38pt）。
                }
            }
            .listRowBackground(Color.listCardBackground(reduceTransparency: reduceTransparency))
        }
        // 行高最短 52，系统行内边距不覆盖（v2 §2.2）。
        .environment(\.defaultMinListRowHeight, 52)
        // 系统分组卡：左右 20、圆角与行内边距都取系统默认，不手写。
        .listStyle(.insetGrouped)
        // 露出弹窗背景。
        .scrollContentBackground(.hidden)
        // 卡到列表比系统默认间距略大，让头部和卡各自独立。
        .listSectionSpacing(20)
        // 分组列表默认在顶部留 34；规格要导航栏下 8（v2 §2.2）。
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle(language.string("settings.title", defaultValue: "设置", table: "Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $presentedRow) { row in
            Group {
                switch row {
                case .history: HistorySheet()
                case .terms: LegalPageSheet(page: .terms)
                case .privacy: LegalPageSheet(page: .privacy)
                case .language: LanguageSettingsSheet()
                case .about: AboutSheet()
                }
            }
            // iOS 26 部分高度 sheet 默认 Liquid Glass，不再自定义背景顶掉它（Colo 规格二）。
            // 条款和隐私的网页自带底色，会盖住玻璃，这是预期，和之前相同。
        }
    }

    private var opensWebHint: String {
        language.string("settings.legal.opensInApp", defaultValue: "在 App 内打开网页", table: "Settings")
    }

    /// 辅助字号下将值放到标题下方，给长译文留出整行宽度。
    private func rowLabel(_ row: UserCenterRow, title: String, value: String?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(row.iconBackground.gradient)
                .overlay {
                    Image(systemName: row.symbol)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            layout {
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color(.label))
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let value {
                    Text(value)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

private extension UserCenterRow {
    /// 参照 iOS 原生「设置」的语义配色，使用系统自带彩色随深浅色自动适配。
    var iconBackground: Color {
        switch self {
        case .history: .orange
        case .terms: .indigo
        case .privacy: .blue
        case .language: .teal
        case .about: .gray
        }
    }
}

private struct LanguageSettingsSheet: View {
    @Environment(\.appLanguage) private var language
    @Environment(AppLanguagePreference.self) private var preference

    var body: some View {
        NavigationStack {
            List(LanguageSettings.options, id: \.self) { option in
                let isSelected = option == preference.selection
                Button {
                    preference.selection = option
                } label: {
                    HStack(spacing: 12) {
                        Text(LanguageSettings.title(for: option, in: language))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(.rect)
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            .listStyle(.insetGrouped)
            .navigationTitle(UserCenterRow.language.title(in: language))
            .navigationBarTitleDisplayMode(.inline)
            .secondaryPage(.language)
        }
    }
}

/// 关于：从设置页以 sheet 打开，关闭方式与其他二级页一致。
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
    @Environment(\.appLanguage) private var language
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
                    Text(about.versionLine(in: language))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(Color.clear)
            Section {
                LabeledContent(language.string("settings.about.version", defaultValue: "版本", table: "Settings")) {
                    Text(about.version).foregroundStyle(.secondary)
                }
                LabeledContent(language.string("settings.about.build", defaultValue: "构建", table: "Settings")) {
                    Text(about.build).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(UserCenterRow.about.title(in: language))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 内置网页：加载中转圈，失败显示网址和「重试」，不弹 Alert，也不留白屏。
struct LegalPageSheet: View {
    let page: LegalPage
    @State private var model: WebPageModel
    @Environment(\.appLanguage) private var language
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
                                let loadingTitle = LegalLinks.loadingTitle(in: language)
                                VStack(spacing: 10) {
                                    ProgressView()
                                        .controlSize(.large)
                                    Text(loadingTitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color(.systemBackground))
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(loadingTitle)
                            }
                        }
                }
            }
            .navigationTitle(page.title(in: language))
            .navigationBarTitleDisplayMode(.inline)
            .secondaryPage(SecondaryPage(page))
        }
    }

    private var failure: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 32, weight: .regular))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(LegalLinks.failureTitle(in: language))
                    .font(.headline)
                Text(page.addressText())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button(LegalLinks.retryTitle(in: language)) { model.retry() }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(page.failureLabel(in: language))
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .background(Color(.systemBackground))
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
