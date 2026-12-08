import SwiftUI

/// 首页底部面板：搜索框 + 头像、大头针下的地址行、「最近」、隐私说明。
/// 搜索时搜索结果顶替地址行与最近使用；面板内容整体可滚动。
struct DestinationPickerView: View {
    @Bindable var model: PlannerModel
    var isDestinationFocused: FocusState<Bool>.Binding
    let isWideLayout: Bool
    /// 点一项地点：进运动设置（还没同意地图服务时先出同意卡，由调用方处理）。
    let choose: (Place) -> Void
    /// 点一条最近使用：先把地图移到该地点，再进运动设置。
    var chooseRecent: (Place) -> Void = { _ in }
    /// 点一条搜索结果：退出搜索，地图和大头针移到该地点，页面停在选点页。
    var focus: (Place) -> Void = { _ in }
    /// 提交搜索：还没同意地图服务时由调用方先出同意卡，同意后再搜。
    var submitSearch: () -> Void = {}
    /// 灰态「未开启地图」：在应用内重新打开地图服务同意卡。
    let showMapConsent: () -> Void
    /// 面板底部「隐私说明」：打开完整说明。
    var showPrivacy: (() -> Void)? = nil
    /// 点 44pt 头像：打开用户中心。
    var showAccount: (() -> Void)? = nil
    /// 搜索态右上的关闭：退出搜索，清空关键词并收起键盘。
    var closeSearch: (() -> Void)? = nil
    /// 头像正下方 12 的「回到原位」；nil 时不显示（地图已摆正或此刻用不了）。
    var recenterButton: RecenterButton? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    /// 常规字号把搜索框和头像钉在面板顶部；辅助功能字号下放进滚动区域，
    /// 否则固定头部会挤掉列表，底部的「隐私说明」滚不到。
    private var pinsHeader: Bool { PickerLayout.pinsHeader(for: dynamicTypeSize) }

    var body: some View {
        VStack(spacing: 0) {
            if pinsHeader { header }
            ScrollView {
                VStack(spacing: 14) {
                    if !pinsHeader { header }
                    content
                }
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(motion, value: model.searchResults.map(\.id))
        .animation(motion, value: model.isLocatingPin)
        .animation(motion, value: model.homeRecents.map(\.id))
    }

    // MARK: - 顶部

    private var header: some View {
        VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 12) {
                searchField
                avatar
            }
            if let recenterButton {
                recenterButton.transition(.opacity)
            }
        }
        .animation(motion, value: recenterButton != nil)
        .padding(.horizontal, 16)
        .padding(.top, isWideLayout ? 8 : 16)
        .padding(.bottom, 8)
    }

    /// 输入框有焦点或关键词非空：头像换成关闭。
    private var isInSearch: Bool {
        PickerLayout.isInSearch(isFocused: isDestinationFocused.wrappedValue, query: model.destinationQuery)
    }

    private var avatar: some View {
        Group {
            if isInSearch, let closeSearch {
                // 搜索页按二级页处理：右上角只有一个关闭。
                Button(role: .close, action: closeSearch) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .background(Color(.tertiarySystemFill), in: .circle)
                .accessibilityLabel(SecondaryPage.search.closeLabel)
            } else if let showAccount {
                Button(action: showAccount) {
                    HomeAvatar(size: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("用户中心")
                .accessibilityAddTraits(.isButton)
            } else {
                HomeAvatar(size: 44)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索地点", text: $model.destinationQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit(submitSearch)
                .focused(isDestinationFocused)
            if !model.destinationQuery.isEmpty {
                Button {
                    model.destinationQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: .capsule)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if let text = model.locationBannerText {
            locationBanner(text)
        }
        if isSearchActive {
            searchResultsCard
        } else {
            pinCard
            recentSection
        }
        if let showPrivacy {
            privacyRow(showPrivacy)
        }
    }

    /// 搜索词非空且已同意地图服务时才显示搜索结果。
    private var isSearchActive: Bool {
        model.isMapServiceAllowed && !model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 定位被拒或还在找位置：一行 tintSoft 提示；失败时可点去系统设置。
    private func locationBanner(_ text: String) -> some View {
        Button {
            guard model.locationBanner == .failed,
                  let url = URL(string: UIApplication.openSettingsURLString) else { return }
            openURL(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: model.locationBanner == .failed ? "location.slash" : "location")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.accentSoft, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(model.locationBanner != .failed)
        .padding(.horizontal, 16)
        .accessibilityHint(model.locationBanner == .failed ? "打开系统设置" : "")
    }

    /// 大头针下的地址（反向地理编码的三态）+「去这里」。
    private var pinCard: some View {
        VStack(spacing: 0) {
            if !model.isMapServiceAllowed {
                Button(action: showMapConsent) {
                    rowContent(
                        icon: PlaceIcon.pinDisabled,
                        title: "未开启地图",
                        detail: "查看地图服务说明"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("未开启地图")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("查看地图服务说明")
            } else if model.isLocatingPin {
                rowContent(icon: PlaceIcon.pin, title: "正在定位…", detail: nil)
                    .accessibilityElement(children: .combine)
            } else {
                Button {
                    choose(model.pinPlace)
                } label: {
                    rowContent(icon: PlaceIcon.pin, title: pinTitle, detail: "去这里")
                }
                .buttonStyle(.plain)
                .disabled(!model.canChoosePin)
            }
        }
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16)
    }

    private var pinTitle: String {
        switch model.pinAddress {
        case .resolving: "正在找这个位置…"
        case .resolved(let name): name
        case .failed(let coordinate): Formatting.coordinate(coordinate)
        }
    }

    private func rowContent(icon: PlaceIcon, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    /// 搜索结果：与首页同一种卡片行。
    @ViewBuilder
    private var searchResultsCard: some View {
        if model.isSearching && model.searchResults.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在搜索").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 16)
        } else if model.searchResults.isEmpty {
            Label("未找到地点，请尝试其他关键词", systemImage: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(model.searchResults.enumerated()), id: \.element.id) { index, place in
                    if index > 0 {
                        Divider().padding(.leading, 58)
                    }
                    searchResultRow(place)
                }
            }
            .background(Color.cardBackground, in: .rect(cornerRadius: 16))
            .padding(.horizontal, 16)
        }
    }

    private func searchResultRow(_ place: Place) -> some View {
        let distance = model.distanceDescription(to: place)
        let address = place.subtitle.isEmpty ? nil : place.subtitle
        return Button {
            focus(place)
        } label: {
            HStack(spacing: 12) {
                PlaceIcon(category: place.category)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .foregroundStyle(.primary)
                    if distance != nil || address != nil {
                        searchResultDetail(distance: distance, address: address)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: [place.name, distance, address].compactMap { $0 }.joined(separator: "，")))
        .accessibilityHint("在地图上查看")
    }

    @ViewBuilder
    private func searchResultDetail(distance: String?, address: String?) -> some View {
        if let distance, let address, !dynamicTypeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(distance)
                    Text("·")
                    Text(address)
                }
                stackedSearchResultDetail(distance: distance, address: address)
            }
        } else {
            stackedSearchResultDetail(distance: distance, address: address)
        }
    }

    private func stackedSearchResultDetail(distance: String?, address: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let distance { Text(distance) }
            if let address { Text(address) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 最近使用：纵向列表，主行地点名、副行地址；整行可点，长按可移除。首页最多三条。为空时给一句说明。
    @ViewBuilder
    private var recentSection: some View {
        if model.homeRecents.isEmpty {
            recentEmptyState
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("最近使用")
                    .font(.headline)
                    .foregroundStyle(.primary)
                VStack(spacing: 0) {
                    ForEach(Array(model.homeRecents.enumerated()), id: \.element.id) { index, place in
                        if index > 0 { Divider().padding(.leading, 52) }
                        recentRow(place)
                    }
                }
                .background(Color.cardBackground, in: .rect(cornerRadius: 16))
            }
            .padding(.horizontal, 16)
        }
    }

    /// 一条最近使用：主行地点名、副行地址（没有地址时只显示主行）。整行可点，高至少 44。
    private func recentRow(_ place: Place) -> some View {
        Button {
            chooseRecent(place)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let detail = place.recentDetail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(model.isMapServiceAllowed && !model.canChooseDestination)
        .contextMenu {
            Button("移除", systemImage: "trash", role: .destructive) {
                model.removeRecent(place)
            }
        }
        .accessibilityLabel(place.recentDetail.map { "\(place.name)，\($0)" } ?? place.name)
        .accessibilityHint("长按可以移除")
    }

    /// 最近使用为空：居中的符号加两行说明，跟随动态字体。
    private var recentEmptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "figure.walk")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("还没有走过的路线")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("选一个地方，开始第一次散步")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    private func privacyRow(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("隐私说明")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }
}

/// 面板顶部排版：常规字号固定头部，辅助功能字号下随内容一起滚动。
enum PickerLayout {
    static func pinsHeader(for size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }

    /// 搜索态：输入框有焦点，或关键词去掉空白后非空。
    static func isInSearch(isFocused: Bool, query: String) -> Bool {
        isFocused || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 头像占位：圆形主色底加人形符号。浅色白、深色近黑，来自 `Theme.avatarGlyphUIColor`。
/// 首页用 44pt。用户中心的无图头像样式不同（`AvatarView`），不要直接套用。
struct HomeAvatar: View {
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: "person.fill")
            .font(.system(size: size * 0.46))
            .foregroundStyle(Color(uiColor: Theme.avatarGlyphUIColor))
            .frame(width: size, height: size)
            .background(Color.accentColor, in: .circle)
            .accessibilityHidden(true)
    }
}

/// 列表图标：彩色圆底加白色符号。大头针行墨绿，搜索结果按类别区分，其余为灰色。
private struct PlaceIcon: View {
    let symbol: String
    let color: Color

    static let pin = PlaceIcon(symbol: "mappin", color: Color(red: 0.14, green: 0.44, blue: 0.31))
    static let pinDisabled = PlaceIcon(symbol: "mappin", color: .gray)

    init(symbol: String, color: Color) {
        self.symbol = symbol
        self.color = color
    }

    init(category: PlaceCategory?) {
        switch category {
        case .subway?: self.init(symbol: "tram.fill", color: .blue)
        case .residential?: self.init(symbol: "house.fill", color: .orange)
        case .office?: self.init(symbol: "building.2.fill", color: .indigo)
        case .restaurant?: self.init(symbol: "fork.knife", color: .pink)
        case nil: self.init(symbol: "magnifyingglass", color: .gray)
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: .circle)
            .accessibilityHidden(true)
    }
}
