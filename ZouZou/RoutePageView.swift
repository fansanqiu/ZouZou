import SwiftUI

/// 路线页：只做一件事——挑一条路线然后出发。终点标题、（调整提示）、路线卡片、换一批，底部固定"出发"。
struct RoutePageView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    let depart: (RouteCandidate) -> Void
    let openInMaps: () -> Void
    /// 点 ✕：回到运动设置（地点不变）。
    let back: () -> Void
    /// 「换个起点」：回到选点页，大头针停在原来的位置。
    let changeStart: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let notice = model.durationAdjustmentNotice, model.plan != nil {
                        noticeRow(notice)
                    }
                    if model.locationPrompt != nil || model.origin == nil {
                        originRow
                    }
                    planContent
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) { departBar }
        .animation(motion, value: model.plan?.recommendedRouteID)
        .animation(motion, value: model.selectedRouteID)
        .animation(motion, value: model.isPlanning)
        .animation(motion, value: model.locationPrompt)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isLoop ? "绕圈" : (model.selectedPlace?.name ?? "终点"))
                    .font(.system(size: 20, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button(action: back) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemFill), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("改设置")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.top, isWideLayout ? 6 : 14)
        .padding(.bottom, 6)
    }

    private var subtitle: String {
        if model.isLoop { return "从我的位置出发并返回" }
        guard let distance = model.destinationDistance else { return "从我的位置出发" }
        return "从我的位置出发 · \(Formatting.distance(distance))外"
    }

    private func noticeRow(_ notice: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(notice)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.accentSoft, in: .rect(cornerRadius: 12))
    }

    private var originRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let prompt = model.locationPrompt {
                Label(prompt, systemImage: "location.slash")
                    .foregroundStyle(.secondary)
                if model.offersLocationSettings {
                    Button("前往设置", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            } else {
                Label(model.originStatus, systemImage: "location.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
    }

    /// 成功时当前卡片满宽横滑（v25 §3），页点 + 右侧「换一批」；算路中骨架卡也走横滑。
    @ViewBuilder
    private var planContent: some View {
        if let plan = model.plan {
            RouteCardPager(
                routes: plan.routes,
                selectedID: Binding(
                    get: { model.selectedRoute?.id },
                    set: { id in
                        guard let id, let route = plan.routes.first(where: { $0.id == id }) else { return }
                        model.selectRoute(route)
                    }
                ),
                isLoop: model.isLoop,
                isDurationAdjusted: model.isDurationAdjusted,
                recommendedID: plan.recommendedRouteID,
                isPlanning: model.isPlanning,
                reduceMotion: reduceMotion,
                onSelect: { model.selectRoute($0) }
            )
            if !model.isDurationAdjusted {
                HStack {
                    Spacer()
                    Button {
                        model.changeBatch()
                    } label: {
                        Label(model.isPlanning ? "正在更换路线" : "换一批", systemImage: "arrow.clockwise")
                            .symbolEffect(.rotate, isActive: model.isPlanning && !reduceMotion)
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .disabled(model.isPlanning)
                }
            }
        } else if model.isPlanning {
            RouteCardPager(
                routes: [],
                selectedID: .constant(nil),
                isLoop: model.isLoop,
                isDurationAdjusted: false,
                recommendedID: nil,
                isPlanning: true,
                reduceMotion: reduceMotion,
                onSelect: { _ in }
            )
            Text("正在找一条正好 \(model.durationMinutes) 分钟的路线…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
        } else if model.errorMessage != nil, model.isLoopUnavailable {
            loopUnavailableCard
        } else if model.errorMessage != nil {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("没算出路线")
                    .font(.body.weight(.semibold))
                Text("地图服务暂时没有响应，检查网络后再试一次。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button { model.retry() } label: {
                    Text("重试")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 22)
                        .frame(height: 36)
                        .background(Color.accentSoft, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(20)
            .background(Color.cardBackground, in: .rect(cornerRadius: 16))
        }
    }

    /// 服务正常、附近绕不出回头路可接受的圈：引导改时长或换起点，不给「重试」（重试多半还是一样）。
    private var loopUnavailableCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "map")
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("这附近不好绕圈")
                .font(.body.weight(.semibold))
            Text("挪一下大头针换个起点，或者改一下时长再试。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 4) {
                Button(action: back) {
                    Text("改时长")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 22)
                        .frame(height: 36)
                        .background(Color.accentSoft, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                Button(action: changeStart) {
                    Text("换个起点")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 10)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
    }

    private var skeletonCard: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemFill)).frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 90, height: 18)
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 60, height: 12)
            }
            Spacer()
        }
        .padding(10)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
        .accessibilityHidden(true)
    }

    /// 路线卡片：左边路线小图，中间大号时长（推荐/直达标记）与距离，右边单选圈。点卡片选中并在地图上高亮。
    private func routeCard(_ route: RouteCandidate, plan: RoutePlan) -> some View {
        let isSelected = model.selectedRoute?.id == route.id
        let tag: String? = model.isDurationAdjusted ? "直达" : (route.id == plan.recommendedRouteID ? "推荐" : nil)
        let baseDistance = model.isLoop
            ? "\(Formatting.distance(route.distanceMeters)) · 回到起点"
            : Formatting.distance(route.distanceMeters)
        // 回头路超过 5%（兜底给出的路线）：轻轻提一句，不用警示色。
        let distance = route.repeatedSegmentRatio > RoutePlanner.maximumRepeatedSegmentRatio
            ? "\(baseDistance) · 有一段折返"
            : baseDistance
        return Button {
            model.selectRoute(route)
        } label: {
            HStack(spacing: 12) {
                RouteThumbnail(coordinates: route.coordinates, isLoop: model.isLoop, lineWidth: 3)
                    .frame(width: 76, height: 76)
                    .background(Color.thumbnailBackground, in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(Formatting.duration(route.durationSeconds))
                            .font(.system(size: 26, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        if let tag {
                            Text(tag)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentSoft, in: .rect(cornerRadius: 8))
                        }
                    }
                    Text(distance)
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Circle()
                        .strokeBorder(isSelected ? Color.accentColor : Color(.separator), lineWidth: 2)
                    if isSelected {
                        Circle().fill(Color.accentColor)
                        Circle().fill(Color.onAccent).frame(width: 8, height: 8)
                    }
                }
                .frame(width: 22, height: 22)
            }
            .padding(.vertical, 10)
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .background {
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.cardBackground)
                    .overlay {
                        if isSelected { RoundedRectangle(cornerRadius: 16).fill(Color.accentSoft) }
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tag.map { "\($0)路线，" } ?? "")\(Formatting.duration(route.durationSeconds))，\(distance)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 底部固定的"出发"：以选中的路线出发；不能出发时写明原因。
    /// 算路中和失败时也在，只是不可点（不透明度 0.35）。
    private var departBar: some View {
        let route = model.isPlanning ? nil : model.selectedRoute
        let reason = route.flatMap { model.departureUnavailableReason(for: $0) }
        return VStack(spacing: 6) {
            if let reason {
                Label(reason, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button {
                if let route { depart(route) }
            } label: {
                Label("出发", systemImage: "location.north.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(route == nil || reason != nil)
            .accessibilityHint(reason ?? (route == nil ? "路线还没算好" : "开始语音导航"))
            if route != nil, !model.isLoop {
                Button("在 Apple 地图中重新规划", systemImage: "map", action: openInMaps)
                    .font(.footnote)
                    .accessibilityHint("Apple 地图会计算自己的路线")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }
}

/// 路线卡片横滑（v25 §3）：TabView 横滑切换候选，页点指示器在下方。
struct RouteCardPager: View {
    let routes: [RouteCandidate]
    /// 当前选中：横滑 / 页点会写回（调用方经 model.selectRoute 落库）。
    @Binding var selectedID: UUID?
    let isLoop: Bool
    let isDurationAdjusted: Bool
    let recommendedID: UUID?
    let isPlanning: Bool
    let reduceMotion: Bool
    let onSelect: (RouteCandidate) -> Void

    /// 页点在骨架（无路线）时固定显示 2 个。
    private var pageCount: Int { isPlanning && routes.isEmpty ? 2 : routes.count }

    var body: some View {
        VStack(spacing: 10) {
            TabView(selection: $selectedID) {
                if isPlanning && routes.isEmpty {
                    skeletonCard.tag(UUID())
                    skeletonCard.opacity(0.6).tag(UUID())
                } else {
                    ForEach(routes) { route in
                        card(route).tag(route.id)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: cardHeight)
            .onChange(of: selectedID) { _, id in
                if let id, let route = routes.first(where: { $0.id == id }) { onSelect(route) }
            }
            .animation(.smooth(duration: reduceMotion ? 0.2 : 0.25), value: selectedID)

            HStack(spacing: 6) {
                ForEach(0..<max(pageCount, 1), id: \.self) { index in
                    Circle()
                        .fill(isSelected(index) ? Color.accentColor : Color(.separator))
                        .frame(width: 8, height: 8)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityValue(pageText)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "上一条路线") { step(-1) }
        .accessibilityAction(named: "下一条路线") { step(1) }
    }

    private func isSelected(_ index: Int) -> Bool {
        guard pageCount > 0, let id = selectedID else { return index == 0 }
        let position = routes.firstIndex(where: { $0.id == id }) ?? 0
        return position == index
    }

    private var pageText: String {
        let position = routes.firstIndex(where: { $0.id == selectedID }).map { $0 + 1 } ?? 1
        return "第 \(position) 张，共 \(max(pageCount, 1)) 张"
    }

    private func step(_ delta: Int) {
        guard let current = selectedID ?? routes.first?.id,
              let index = routes.firstIndex(where: { $0.id == current }) else { return }
        let next = min(routes.count - 1, max(0, index + delta))
        guard next != index else { return }
        selectedID = routes[next].id
    }

    private var cardHeight: CGFloat { routes.isEmpty && isPlanning ? 100 : 118 }

    @ViewBuilder
    private func card(_ route: RouteCandidate) -> some View {
        let tag: String? = isDurationAdjusted ? "直达" : (route.id == recommendedID ? "推荐" : nil)
        let baseDistance = isLoop
            ? "\(Formatting.distance(route.distanceMeters)) · 回到起点"
            : Formatting.distance(route.distanceMeters)
        let distance = route.repeatedSegmentRatio > RoutePlanner.maximumRepeatedSegmentRatio
            ? "\(baseDistance) · 有一段折返"
            : baseDistance
        HStack(spacing: 12) {
            RouteThumbnail(coordinates: route.coordinates, isLoop: isLoop, lineWidth: 3)
                .frame(width: 76, height: 76)
                .background(Color.thumbnailBackground, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Formatting.duration(route.durationSeconds))
                        .font(.system(size: 26, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    if let tag {
                        Text(tag)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentSoft, in: .rect(cornerRadius: 8))
                    }
                }
                Text(distance)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle()
                    .strokeBorder(selectedID == route.id ? Color.accentColor : Color(.separator), lineWidth: 2)
                if selectedID == route.id {
                    Circle().fill(Color.accentColor)
                    Circle().fill(Color.onAccent).frame(width: 8, height: 8)
                }
            }
            .frame(width: 22, height: 22)
        }
        .padding(.vertical, 10)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.cardBackground)
                .overlay {
                    if selectedID == route.id { RoundedRectangle(cornerRadius: 16).fill(Color.accentSoft) }
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(selectedID == route.id ? Color.accentColor : .clear, lineWidth: 2)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(tag.map { "\($0)路线，" } ?? "")\(Formatting.duration(route.durationSeconds))，\(distance)")
        .accessibilityAddTraits(selectedID == route.id ? .isSelected : [])
    }

    private var skeletonCard: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemFill)).frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 8) {
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 90, height: 18)
                Capsule().fill(Color(.tertiarySystemFill)).frame(width: 60, height: 12)
            }
            Spacer()
        }
        .padding(10)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
        .accessibilityHidden(true)
    }
}
