import SwiftUI

/// 选点页：顶部快速开始条（v25 §1）与固定搜索框；大头针行（拖地图移动大头针，点它用这里出发）+ 定时往返胶囊 + 最近使用横排胶囊。点任意一项即确定终点（进运动设置）。
struct DestinationPickerView: View {
    @Bindable var model: PlannerModel
    var isDestinationFocused: FocusState<Bool>.Binding
    let isWideLayout: Bool
    /// 点一项地点：进运动设置（还没同意地图服务时先出同意卡，由调用方处理）。
    let choose: (Place) -> Void
    /// 提交搜索：还没同意地图服务时由调用方先出同意卡，同意后再搜。
    var submitSearch: () -> Void = {}
    /// 灰态「未开启地图」：在应用内重新打开地图服务同意卡。
    let showMapConsent: () -> Void
    /// 面板底部「隐私说明」：打开完整说明。
    var showPrivacy: (() -> Void)? = nil
    /// 点快速开始条：按上次的设置直接出发（v25 §1）。
    var quickStart: () -> Void = {}
    /// 点模式胶囊：去某地只切模式；绕圈 / 定时往返由调用方直接弹设置。
    var chooseMode: (PlannerMode) -> Void = { _ in }
    /// 未同意地图服务之前：不出快速开始条和模式胶囊（占位面板保持 v24 样子）。
    var showsV25Entries: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(spacing: 0) {
            // 快速开始条、模式胶囊与搜索框固定在顶部，不随列表滚动。
            if showsV25Entries {
                if let last = model.lastDeparture {
                    QuickStartBar(last: last, start: quickStart)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }
                modeCapsuleRow
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
            searchField
            List {
                if model.isMapServiceAllowed, model.preciseOrigin == nil || model.manualOrigin != nil {
                    Section {
                        if let prompt = model.locationPrompt { locationPromptRow(prompt) }
                        if model.preciseOrigin == nil {
                            Button(model.manualOrigin == nil ? "将大头针设为起点" : "将大头针设为新起点") {
                                model.setManualOriginAtPin()
                            }
                            .disabled(!model.canSetManualOrigin)
                        } else if model.manualOrigin != nil {
                            Button("使用当前位置作为起点", action: model.clearManualOrigin)
                        }
                    }
                }

                if isSearchActive {
                    searchSection
                } else {
                    pinSection
                    if !model.recentPlaces.isEmpty {
                        recentSection
                    }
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

    /// 没同意地图服务之前不显示搜索结果（还没搜），列表保持大头针行和最近使用。
    private var isSearchActive: Bool {
        model.isMapServiceAllowed && !model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 三选一模式胶囊（v25 §1）：去某地 / 绕圈 / 定时往返，等宽 h44，记住上次选择。
    private var modeCapsuleRow: some View {
        HStack(spacing: 8) {
            modeCapsule(.destination)
            modeCapsule(.loop)
            modeCapsule(.timedTrip)
        }
        .sensoryFeedback(.selection, trigger: model.mode)
    }

    private func modeCapsule(_ mode: PlannerMode) -> some View {
        let isOn = model.mode == mode
        return Button {
            chooseMode(mode)
        } label: {
            Label(mode.title, systemImage: mode.symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isOn ? Color.onAccent : .primary)
                .background(isOn ? Color.accentColor : Color(.tertiarySystemFill), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
                    searchResultRow(place)
                }
            }
        }
        .listRowBackground(Color.cardBackground)
    }

    private func searchResultRow(_ place: Place) -> some View {
        let distance = model.distanceDescription(to: place)
        let address = place.subtitle.isEmpty ? nil : place.subtitle
        return Button {
            choose(place)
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
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(model.isMapServiceAllowed && !model.canChooseDestination)
        .accessibilityLabel(Text(verbatim: [place.name, distance, address].compactMap { $0 }.joined(separator: "，")))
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
                        .disabled(model.isMapServiceAllowed && !model.canChooseDestination)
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

    /// 大头针行（原型 v5）：独立一行，不在「附近」分组下；图标墨绿。地图移动时显示"正在定位…"。
    /// 未同意地图服务（原型 v6）：灰态「未开启地图」一行，点它重新打开应用内同意卡。
    @ViewBuilder
    private var pinSection: some View {
        Section {
            if !model.isMapServiceAllowed {
                Button(action: showMapConsent) {
                    HStack(spacing: 12) {
                        PlaceIcon.pinDisabled
                        VStack(alignment: .leading, spacing: 2) {
                            Text("未开启地图")
                                .foregroundStyle(.secondary)
                            Text("查看地图服务说明")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("未开启地图")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("查看地图服务说明")
            } else if model.isLocatingPin {
                HStack(spacing: 12) {
                    PlaceIcon.pin
                    Text("正在定位…")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .accessibilityElement(children: .combine)
            } else if model.isNamingPin {
                HStack(spacing: 12) {
                    PlaceIcon.pin
                    Text("正在获取地址…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
                .accessibilityElement(children: .combine)
            } else {
                placeRow(model.pinPlace, icon: .pin)
                    .disabled(!model.canChoosePin)
            }
        }
        // 卡片实底：不让面板后面的地图颜色透进来。
        .listRowBackground(Color.cardBackground)
    }

    private func placeRow(_ place: Place, icon: PlaceIcon) -> some View {
        let detail = model.placeDetail(place)
        return Button {
            choose(place)
        } label: {
            HStack(spacing: 12) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .foregroundStyle(.primary)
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
        .disabled(model.isMapServiceAllowed && !model.canChooseDestination)
    }
}

/// 快速开始条（v25 §1）：按上次的设置直接出发。
private struct QuickStartBar: View {
    let last: LastDeparture
    let start: () -> Void

    var body: some View {
        Button(action: start) {
            HStack(spacing: 12) {
                Image(systemName: "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Color.accentColor, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("快速开始")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("上次 · \(last.line)")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 22))
                    Text("出发")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .frame(height: 52)
            .background(Color.accentSoft, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("快速开始，按上次的设置出发")
        .accessibilityValue("上次 · \(last.line)")
    }
}

/// 列表图标：彩色圆底加白色符号。大头针行墨绿，搜索结果按类别区分，其余为灰色。
private struct PlaceIcon: View {
    let symbol: String
    let color: Color

    static let pin = PlaceIcon(symbol: "mappin", color: Color(red: 0.14, green: 0.44, blue: 0.31))
    static let pinDisabled = PlaceIcon(symbol: "mappin", color: .gray)
    static let loop = PlaceIcon(symbol: "arrow.triangle.2.circlepath", color: .accentColor)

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
