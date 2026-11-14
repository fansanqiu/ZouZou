import SwiftUI

/// 选点页：顶部固定搜索框；最近使用横排胶囊，附近地点竖排卡片。点任意一项即确定终点（进运动设置）。
struct DestinationPickerView: View {
    @Bindable var model: PlannerModel
    var isDestinationFocused: FocusState<Bool>.Binding
    let isWideLayout: Bool
    /// 点一项地点：进运动设置（还没同意地图服务时先出同意卡，由调用方处理）。
    let choose: (Place) -> Void
    /// 提交搜索：还没同意地图服务时由调用方先出同意卡，同意后再搜。
    var submitSearch: () -> Void = {}
    /// 面板底部「隐私说明」：打开完整说明。
    var showPrivacy: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(spacing: 0) {
            // 搜索框固定在顶部，不随列表滚动。
            searchField
            List {
                if let prompt = model.locationPrompt {
                    Section {
                        locationPromptRow(prompt)
                    }
                }

                if isSearchActive {
                    searchSection
                } else {
                    if !model.recentPlaces.isEmpty {
                        recentSection
                    }
                    nearbySection
                }
                if let showPrivacy {
                    Section {
                        Button("隐私说明", action: showPrivacy)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 4, for: .scrollContent)
            .scrollContentBackground(isWideLayout ? .automatic : .hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .animation(motion, value: model.nearbyPlaces.map(\.id))
        .animation(motion, value: model.searchResults.map(\.id))
        .animation(motion, value: model.isLocatingPin)
        .animation(motion, value: model.recentPlaces.map(\.id))
    }

    /// 定位被拒：一行 tintSoft 提示「打开定位后才能规划路线 · 去设置」，点了去系统设置。
    private func locationPromptRow(_ prompt: String) -> some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "location.slash")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("\(prompt) · \(Text("去设置").foregroundStyle(Color.accentColor).fontWeight(.semibold))")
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
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
        .accessibilityHint("打开系统设置")
    }

    /// 没同意地图服务之前不显示搜索结果（还没搜），列表保持附近那一项。
    private var isSearchActive: Bool {
        model.isMapServiceAllowed && !model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        .padding(.horizontal, 16)
        .padding(.top, isWideLayout ? 8 : 20)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var searchSection: some View {
        Section {
            if model.isSearching && model.searchResults.isEmpty {
                LoadingRow(text: "正在搜索")
            } else if model.searchResults.isEmpty {
                Label("未找到地点，请尝试其他关键词", systemImage: "magnifyingglass")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.searchResults) { place in
                    placeRow(place, icon: PlaceIcon(category: place.category, fallback: .search))
                }
            }
        }
        .listRowBackground(Color.cardBackground)
    }

    /// 最近使用：只有地址的浅绿胶囊，最新在左，长按可移除。
    private var recentSection: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.recentPlaces) { place in
                        Button { choose(place) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: place.isLoopRecord ? "arrow.triangle.capsulepath" : "mappin.and.ellipse")
                                    .font(.system(size: 18, weight: .regular))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 36, height: 36)
                                    .background(Color.cardBackground, in: .circle)
                                Text(place.recentChipText)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.accentColor)
                                    .lineLimit(1)
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 14)
                            .frame(height: 44)
                            .background(Color.accentSoft, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.locationPrompt != nil)
                        .contextMenu {
                            Button("移除", systemImage: "trash", role: .destructive) {
                                model.removeRecent(place)
                            }
                        }
                        .accessibilityLabel(place.recentText)
                        .accessibilityHint("长按可以移除")
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            // 胶囊直接放在面板底色上，外面不再套一条灰底。
            .listRowBackground(Color.clear)
        } header: {
            Text("最近使用")
                .textCase(nil)
                .font(.headline)
                .foregroundStyle(.primary)
        }
    }

    /// 附近：白底卡片列表，第一项是大头针所在位置（离得近时为绕圈）。
    @ViewBuilder
    private var nearbySection: some View {
        Section {
            if let first = model.nearbyPlaces.first {
                pinRow(first)
                if model.showsNearbySkeleton {
                    ForEach(0..<3, id: \.self) { index in
                        SkeletonRow().opacity(index == 2 ? 0.6 : 1)
                    }
                } else if model.isNearbyEmpty {
                    Text("附近没找到地点，拖动地图试试")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.nearbyPlaces.dropFirst()) { place in
                        placeRow(place, icon: PlaceIcon(category: place.category, fallback: .nearby))
                    }
                }
            } else {
                ForEach(0..<3, id: \.self) { index in
                    SkeletonRow().opacity(index == 2 ? 0.6 : 1)
                }
            }
        } header: {
            Text("附近")
                .textCase(nil)
                .font(.headline)
                .foregroundStyle(.primary)
        }
        // 卡片实底：不让面板后面的地图颜色透进来。
        .listRowBackground(Color.cardBackground)
    }

    /// 第一项：地图移动或加载期间显示"正在定位…"，保留其余各项，列表不闪烁。
    @ViewBuilder
    private func pinRow(_ place: Place) -> some View {
        if model.isLocatingPin {
            HStack(spacing: 12) {
                PlaceIcon.pin
                Text("正在定位…")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .accessibilityElement(children: .combine)
        } else if place.isPreConsentPin || (place.isPin && model.isLoopCandidate(place)) {
            placeRow(place, icon: .pin, showsLoopTag: true)
        } else {
            placeRow(place, icon: .pin)
        }
    }

    private func placeRow(_ place: Place, icon: PlaceIcon, showsLoopTag: Bool = false) -> some View {
        let detail = model.placeDetail(place)
        return Button {
            choose(place)
        } label: {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(place.name)
                            .foregroundStyle(.primary)
                        if showsLoopTag {
                            Text("绕圈")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.accentSoft, in: .rect(cornerRadius: 6))
                        }
                    }
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(model.locationPrompt != nil)
    }
}

/// 附近地点加载中的一行骨架：圆图标 + 两条灰条。
private struct SkeletonRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(Color(.tertiarySystemFill)).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 6) {
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 120, height: 12)
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 180, height: 10)
            }
            Spacer()
        }
        .frame(minHeight: 40)
        .accessibilityHidden(true)
    }
}

/// 列表图标：彩色圆底加白色符号。大头针所在位置用主色，附近地点按类别区分，其余为灰色。
private struct PlaceIcon: View {
    let symbol: String
    let color: Color

    enum Fallback { case nearby, search }

    static let pin = PlaceIcon(symbol: "mappin", color: .accentColor)
    static let loop = PlaceIcon(symbol: "arrow.triangle.2.circlepath", color: .accentColor)

    init(symbol: String, color: Color) {
        self.symbol = symbol
        self.color = color
    }

    init(category: PlaceCategory?, fallback: Fallback) {
        switch category {
        case .subway?: self.init(symbol: "tram.fill", color: .blue)
        case .residential?: self.init(symbol: "house.fill", color: .orange)
        case .office?: self.init(symbol: "building.2.fill", color: .indigo)
        case .restaurant?: self.init(symbol: "fork.knife", color: .pink)
        case nil: self.init(symbol: fallback == .search ? "magnifyingglass" : "mappin", color: .gray)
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
