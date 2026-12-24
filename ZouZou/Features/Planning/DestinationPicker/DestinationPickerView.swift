import SwiftUI

/// 首页底部面板：搜索框 + 设置图标、大头针下的地址行、「最近」。
/// 搜索时搜索结果顶替地址行与最近使用；面板内容整体可滚动。
struct DestinationPickerView: View {
    let model: PlannerModel
    private var picker: DestinationPickerState { model.picker }
    var isDestinationFocused: FocusState<Bool>.Binding
    let isWideLayout: Bool
    /// 点一项地点：进运动设置。
    let choose: (Place) -> Void
    /// 点一条最近使用：先把地图移到该地点，再进运动设置。
    var choosePin: () -> Void = {}
    var chooseRecent: (Place) -> Void = { _ in }
    /// 点一条搜索结果：退出搜索，地图和大头针移到该地点，页面停在选点页。
    var focus: (Place) -> Void = { _ in }
    /// 点 44pt 设置图标：打开设置页。
    var showAccount: (() -> Void)? = nil
    /// 搜索态右上的关闭：退出搜索，清空关键词并收起键盘。
    var closeSearch: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appLanguage) private var language
    @Environment(\.locale) private var locale

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    /// 常规字号把搜索框和设置图标钉在面板顶部；辅助功能字号下放进滚动区域，
    /// 否则固定头部会挤掉下面的列表。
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
        .animation(motion, value: picker.searchResults.map(\.id))
        .animation(motion, value: model.homeRecents.map(\.id))
        .animation(reduceMotion ? nil : Animation.default, value: model.isLocatingCurrentLocation)
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 12) {
            searchField
            avatar
        }
        .padding(.horizontal, 16)
        .padding(.top, isWideLayout ? 8 : 16)
        // 12-08 三球：搜索框到下面「去这里」卡片从 22 拉到 32（顶行 18 + 内容列 14）。
        .padding(.bottom, 18)
    }

    /// 输入框有焦点或关键词非空：设置图标换成关闭。
    private var isInSearch: Bool {
        PickerLayout.isInSearch(isFocused: isDestinationFocused.wrappedValue, query: picker.destinationQuery)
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
                .accessibilityLabel(language.string("picker.close_search", defaultValue: "关闭搜索", table: "Planning"))
            } else if let showAccount {
                Button(action: showAccount) {
                    SettingsGlyph(size: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.string("picker.settings", defaultValue: "设置", table: "Planning"))
                .accessibilityAddTraits(.isButton)
            } else {
                SettingsGlyph(size: 44)
            }
        }
    }

    private var searchField: some View {
        @Bindable var picker = model.picker
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(language.string("picker.search", defaultValue: "搜索地点", table: "Planning"), text: $picker.destinationQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(isDestinationFocused)
            if !picker.destinationQuery.isEmpty {
                Button {
                    picker.destinationQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.string("picker.clear_search", defaultValue: "清除搜索", table: "Planning"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .modifier(GlassCapsuleSurface(reduceTransparency: reduceTransparency))
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if model.isLocatingCurrentLocation {
            Text(language.string("location.finding_current", defaultValue: "正在找你的位置…", table: "Planning"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
        }
        if isSearchActive {
            searchResultsCard
        } else {
            pinCard
            recentSection
        }
    }

    /// 搜索词非空时显示搜索结果。
    private var isSearchActive: Bool {
        picker.hasSearchQuery
    }

    /// 大头针下的一行字：移动中与解析中显示「定位中…」，其余显示地名；下方固定辅助字段「去这里」。
    private var pinCard: some View {
        let content = PinCardCopy.content(isPinMoving: picker.isPinMoving, address: picker.pinAddress, language: language)
        let subtitle = language.string("picker.go_here", defaultValue: "去这里", table: "Planning")
        return Button {
            choosePin()
        } label: {
            rowContent(icon: PlaceIcon.pin, title: content.title, subtitle: subtitle, isTappable: content.isTappable)
        }
        .buttonStyle(.plain)
        // 位置没到手也能点：第一次点会弹系统授权，允许后接着进运动设置。
        .disabled(!picker.canAimAtDestination || !content.isTappable)
        .background(Color.listCardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: 16))
        .padding(.horizontal, 16)
        // 只有箭头的显隐需要过渡，文字是原地换。
        .animation(motion, value: content.isTappable)
    }

    private func rowContent(icon: PlaceIcon, title: String, subtitle: String, isTappable: Bool) -> some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                // 「定位中…」不是地点：藏起箭头但不改变占位，文字不会左右跳。
                .opacity(isTappable ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    /// 搜索结果：与首页同一种卡片行。
    @ViewBuilder
    private var searchResultsCard: some View {
        if picker.isSearching && picker.searchResults.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                Text(language.string("picker.searching", defaultValue: "正在搜索", table: "Planning"))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 16)
        } else if picker.searchResults.isEmpty {
            Label(language.string("picker.no_results", defaultValue: "未找到地点，请尝试其他关键词", table: "Planning"),
                  systemImage: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(picker.searchResults.enumerated()), id: \.element.id) { index, place in
                    if index > 0 {
                        Divider().padding(.leading, 58)
                    }
                    searchResultRow(place)
                }
            }
            .background(Color.listCardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: 16))
            .padding(.horizontal, 16)
        }
    }

    private func searchResultRow(_ place: Place) -> some View {
        let distance = model.distanceDescription(to: place, language: language, locale: locale)
        let address = place.subtitle.isEmpty ? nil : place.subtitle
        return Button {
            focus(place)
        } label: {
            HStack(spacing: 12) {
                PlaceIcon(category: place.category)
                ZStack(alignment: .leading) {
                    twoLineHeightPlaceholder()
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(language.string("picker.view_on_map", defaultValue: "在地图上查看", table: "Planning"))
    }

    @ViewBuilder
    private func searchResultDetail(distance: String?, address: String?) -> some View {
        if let distance, let address, !dynamicTypeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(distance)
                    Text(verbatim: "·").accessibilityHidden(true)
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

    /// 最近使用：纵向列表，主行地点名、副行地址；整行可点，长按可移除。最多 20 条。为空时给一句说明。
    @ViewBuilder
    private var recentSection: some View {
        if model.homeRecents.isEmpty {
            recentEmptyState
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(language.string("picker.recents", defaultValue: "最近使用", table: "Planning"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                VStack(spacing: 0) {
                    ForEach(Array(model.homeRecents.enumerated()), id: \.element.id) { index, place in
                        if index > 0 { Divider().padding(.leading, 56) }
                        recentRow(place)
                    }
                }
                .background(Color.listCardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: 16))
            }
            // 内容列 spacing 14 也在中间：10 + 14 = 24。
            .padding(.top, 10)
            .padding(.horizontal, 16)
        }
    }

    /// 隐藏的双行占位：让没有副标题的单行与「标题 + 详细地址」严格等高，且自动跟随动态字体与语种行高。
    private func twoLineHeightPlaceholder(detailFont: Font = .subheadline) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: " ").font(.body).lineLimit(1)
            Text(verbatim: " ").font(detailFont).lineLimit(1)
        }
        .hidden()
        .accessibilityHidden(true)
    }

    /// 一条最近使用：主行地点名、副行地址（没有地址时只显示主行，但按双行高度保底）。
    private func recentRow(_ place: Place) -> some View {
        Button {
            chooseRecent(place)
        } label: {
            HStack(spacing: 12) {
                PlaceIcon(category: place.category, fallback: .recent)
                ZStack(alignment: .leading) {
                    twoLineHeightPlaceholder()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.displayName(language: language))
                            .font(.body)
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        if let detail = place.recentDetail(language: language) {
                            Text(detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!model.canChooseDestination)
        .contextMenu {
            Button(language.string("picker.remove_recent", defaultValue: "移除", table: "Planning"),
                   systemImage: "trash", role: .destructive) {
                model.removeRecent(place)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(language.string("picker.remove_recent_hint", defaultValue: "长按可以移除", table: "Planning"))
    }

    /// 最近使用为空：一个大图标加一句说明，跟随动态字体。
    /// 12-08 三球：删掉主文案、图标放大到 66（原 22 的三倍）、图标顶边距大头针卡片 56。
    private var recentEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "figure.walk")
                .font(.system(size: 66, weight: .regular))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(language.string("picker.empty_recents", defaultValue: "选一个地方，走第一趟", table: "Planning"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        // 内容列 spacing 14 也在中间：42 + 14 = 56。
        .padding(.top, 42)
        .padding(.bottom, 16)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

}

/// 大头针卡片那一行显示什么：移动中和解析中都是「定位中…」，其余显示地名。
enum PinCardCopy {
    struct Content: Equatable {
        var title: String
        var isTappable: Bool
    }

    static func content(isPinMoving: Bool, address: PinAddress, language: AppLanguage = .simplifiedChinese) -> Content {
        switch address {
        case .awaitingSelection where !isPinMoving:
            return Content(title: "拖动地图选点", isTappable: false)
        case .resolved(let name) where !isPinMoving:
            return Content(title: name, isTappable: true)
        case .failed where !isPinMoving:
            return Content(title: Place.unnamedPinTitle(language: language), isTappable: true)
        default:
            let title = language.string("picker.resolving_pin", defaultValue: "定位中…", table: "Planning")
            return Content(title: title, isTappable: false)
        }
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

/// 搜索框和定位入口共用的玻璃胶囊底：`.regular in: .capsule`；
/// 开启「减弱透明度」时退回实底胶囊，保住对比度。
struct GlassCapsuleSurface: ViewModifier {
    let reduceTransparency: Bool
    var isInteractive: Bool = false

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(.tertiarySystemFill), in: .capsule)
        } else if isInteractive {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}

/// 圆钮的玻璃底：`.regular in: .circle`；开启「减弱透明度」时退回实底圆，保住对比度。
struct GlassCircleSurface: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background { Circle().fill(Color(uiColor: .systemBackground)) }
        } else {
            content.glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

/// 首页 44pt 设置入口：系统玻璃圆钮加 Label 色齿轮，
/// 开启「减弱透明度」时退回实底圆（systemBackground），保住对比度。首页用 44pt。
struct SettingsGlyph: View {
    var size: CGFloat = 44
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Image(systemName: "gearshape.fill")
            .font(.system(size: size * 0.46))
            .foregroundStyle(Color(.label))
            .frame(width: size, height: size)
            .modifier(GlassCircleSurface(reduceTransparency: reduceTransparency))
            .accessibilityHidden(true)
    }
}

/// 列表图标：彩色圆底加白色符号。大头针行墨绿，搜索结果与最近使用按地图类别区分；
/// 无类别时，搜索结果用灰色放大镜，最近使用用主题色大头针兜底。
private struct PlaceIcon: View {
    enum Fallback {
        case search
        case recent
    }

    let symbol: String
    let color: Color

    static let pin = PlaceIcon(symbol: "mappin", color: Color(red: 0.14, green: 0.44, blue: 0.31))

    init(symbol: String, color: Color) {
        self.symbol = symbol
        self.color = color
    }

    init(category: PlaceCategory?, fallback: Fallback = .search) {
        switch category {
        case .subway?: self.init(symbol: "tram.fill", color: .blue)
        case .residential?: self.init(symbol: "house.fill", color: .orange)
        case .office?: self.init(symbol: "building.2.fill", color: .indigo)
        case .restaurant?: self.init(symbol: "fork.knife", color: .pink)
        case .cafe?: self.init(symbol: "cup.and.saucer.fill", color: .brown)
        case .park?: self.init(symbol: "leaf.fill", color: .green)
        case .shopping?: self.init(symbol: "bag.fill", color: .orange)
        case .culture?: self.init(symbol: "building.columns.fill", color: .purple)
        case .fitness?: self.init(symbol: "figure.run", color: .teal)
        case .school?: self.init(symbol: "graduationcap.fill", color: .cyan)
        case .hospital?: self.init(symbol: "cross.fill", color: .red)
        case .hotel?: self.init(symbol: "bed.double.fill", color: .indigo)
        case .parking?: self.init(symbol: "car.fill", color: .gray)
        case nil:
            switch fallback {
            case .search: self.init(symbol: "magnifyingglass", color: .gray)
            case .recent: self.init(symbol: "mappin", color: Color(uiColor: Theme.accent))
            }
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
