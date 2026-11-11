import SwiftUI

/// 选点页：顶部固定搜索框；搜索框为空时列出大头针附近的地点，有搜索词时列出搜索结果。点任意一项即确定终点。
struct DestinationPickerView: View {
    @Bindable var model: PlannerModel
    var isDestinationFocused: FocusState<Bool>.Binding
    let isWideLayout: Bool
    let choose: (Place) -> Void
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
                        Label(prompt, systemImage: "location.slash")
                            .foregroundStyle(.secondary)
                        Button("前往设置", systemImage: "gear") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                }

                if isSearchActive {
                    searchSection
                } else {
                    nearbySections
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
    }

    private var isSearchActive: Bool {
        !model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
    }

    /// 附近列表：第一组只有大头针所在位置（或"回到起点（绕圈）"），第二组是附近地点。
    @ViewBuilder
    private var nearbySections: some View {
        if let first = model.nearbyPlaces.first {
            Section { pinRow(first) }
            let rest = Array(model.nearbyPlaces.dropFirst())
            if !rest.isEmpty {
                Section("附近") {
                    ForEach(rest) { place in
                        placeRow(place, icon: PlaceIcon(category: place.category, fallback: .nearby))
                    }
                }
            }
        } else {
            Section {
                LoadingRow(text: model.origin == nil ? model.originStatus : "正在查找附近地点")
            }
        }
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
        } else if model.isReturnToStart(place) {
            placeRow(place, icon: .loop, subtitle: "从当前位置出发，再回到这里")
        } else {
            placeRow(place, icon: .pin)
        }
    }

    private func placeRow(_ place: Place, icon: PlaceIcon, subtitle: String? = nil) -> some View {
        let detail = subtitle ?? [model.distanceDescription(to: place), place.subtitle.isEmpty ? nil : place.subtitle]
            .compactMap { $0 }
            .joined(separator: " · ")
        return Button { choose(place) } label: {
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
        .disabled(!model.canChooseDestination)
    }
}

/// 列表图标：彩色圆底加白色符号。大头针所在位置为红色，绕圈为绿色，附近地点按类别区分，其余为灰色。
private struct PlaceIcon: View {
    let symbol: String
    let color: Color

    enum Fallback { case nearby, search }

    static let pin = PlaceIcon(symbol: "mappin", color: .red)
    static let loop = PlaceIcon(symbol: "arrow.triangle.2.circlepath", color: .green)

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
