import SwiftUI

/// 选点页：搜索框为空时列出大头针附近的地点，有搜索词时列出搜索结果。点任意一项即确定终点。
struct DestinationPickerView: View {
    @Bindable var model: PlannerModel
    var isDestinationFocused: FocusState<Bool>.Binding
    let isWideLayout: Bool
    let choose: (Place) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        List {
            Section {
                TextField("搜索地点", text: $model.destinationQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused(isDestinationFocused)
            }

            if let prompt = model.locationPrompt {
                Section {
                    Label(prompt, systemImage: "location.slash")
                        .foregroundStyle(.secondary)
                    Button("前往设置", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }

            Section {
                if isSearchActive {
                    if model.isSearching && model.searchResults.isEmpty {
                        LoadingRow(text: "正在搜索")
                    } else if model.searchResults.isEmpty {
                        Label("未找到地点，请尝试其他关键词", systemImage: "magnifyingglass")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.searchResults) { placeRow($0, systemImage: "magnifyingglass") }
                    }
                } else if model.nearbyPlaces.isEmpty {
                    LoadingRow(text: model.origin == nil ? model.originStatus : "正在查找附近地点")
                } else {
                    ForEach(model.nearbyPlaces) { place in
                        placeRow(place, systemImage: !place.isPin ? "mappin"
                            : place.coordinate == model.origin ? "arrow.triangle.2.circlepath" : "mappin.circle.fill")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(isWideLayout ? .automatic : .hidden)
        .scrollDismissesKeyboard(.interactively)
        .animation(motion, value: model.nearbyPlaces.map(\.id))
        .animation(motion, value: model.searchResults.map(\.id))
    }

    private var isSearchActive: Bool {
        !model.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func placeRow(_ place: Place, systemImage: String) -> some View {
        Button { choose(place) } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(place.name)
                        .foregroundStyle(.primary)
                    if !place.subtitle.isEmpty {
                        Text(place.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(.red)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!model.canChooseDestination)
    }
}
