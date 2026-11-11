import SwiftUI

/// 路线页：起终点卡片、运动方式、总时长与配速，以及路线列表（规划中、失败重试、批次与换一批）。
struct RoutePageView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    @Binding var isDurationWheelExpanded: Bool
    /// 点路线卡片时进入的路线详情页。
    @Binding var detailRouteID: UUID?
    let depart: (RouteCandidate) -> Void
    /// 点终点一行：回到选点页（等同关闭路线页）。
    let changeDestination: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        Form {
            endpointsSection
            if model.locationPrompt != nil || model.origin == nil {
                originSection
            }
            activitySection
            durationAndPaceSection
            planSection
        }
        .formStyle(.grouped)
        // In the sheet, let the material show between rows.
        .scrollContentBackground(isWideLayout ? .automatic : .hidden)
        .animation(motion, value: model.plan?.recommendedRouteID)
        .animation(motion, value: model.selectedRouteID)
        .animation(motion, value: model.isPlanning)
        .animation(motion, value: model.locationPrompt)
    }

    /// 起终点卡片：我的位置 / 终点名（可换行，不截断）。点终点一行回到选点页。
    private var endpointsSection: some View {
        Section {
            HStack(spacing: 12) {
                endpointDot(.green)
                Text("我的位置")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("起点，我的位置")

            Button(action: changeDestination) {
                HStack(spacing: 12) {
                    endpointDot(.red)
                    Text(model.selectedPlace?.name ?? "终点")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("更改")
                        .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("终点，\(model.selectedPlace?.name ?? "终点")")
            .accessibilityHint("回到选点页更改终点")
        }
    }

    private func endpointDot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .strokeBorder(.white, lineWidth: 2)
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
            .frame(width: 24)
            .accessibilityHidden(true)
    }

    private var originSection: some View {
        Section("起点") {
            if let prompt = model.locationPrompt {
                Label(prompt, systemImage: "location.slash")
                    .foregroundStyle(.secondary)
                if model.offersLocationSettings {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        Label("前往设置", systemImage: "gear")
                    }
                }
            } else {
                Label(model.originStatus, systemImage: "location.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var activitySection: some View {
        Section {
            Picker("运动方式", selection: Binding(
                get: { model.activity },
                set: { model.chooseActivity($0) }
            )) {
                ForEach(Activity.allCases) { activity in
                    Label(activity.title, systemImage: activity.symbol)
                        .tag(activity)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// 总时长一行（点开展开滚轮）与配速一行（菜单选择器）。
    private var durationAndPaceSection: some View {
        Section {
            Button {
                withAnimation(motion) { isDurationWheelExpanded.toggle() }
            } label: {
                LabeledContent("总时长") {
                    HStack(spacing: 6) {
                        Text("\(model.durationMinutes) 分钟")
                            .monospacedDigit()
                            .foregroundStyle(isDurationWheelExpanded ? Color.accentColor : .secondary)
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .rotationEffect(.degrees(isDurationWheelExpanded ? 180 : 0))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("总时长 \(model.durationMinutes) 分钟")
            .accessibilityHint(isDurationWheelExpanded ? "收起滚轮" : "展开滚轮调整总时长")

            if isDurationWheelExpanded {
                // 滚轮只列出不低于时长下限的档位；拨动才写回偏好存储。
                Picker("总时长", selection: Binding(
                    get: { model.durationMinutes },
                    set: { model.chooseDuration($0) }
                )) {
                    ForEach(model.durationOptions, id: \.self) { minutes in
                        Text("\(minutes) 分钟").tag(minutes)
                    }
                }
                .pickerStyle(.wheel)
                .labelsHidden()
            }

            Picker("配速", selection: Binding(
                get: { model.pace.value },
                set: { value in
                    if let pace = Pace.options(for: model.activity).first(where: { $0.value == value }) {
                        model.choosePace(pace)
                    }
                }
            )) {
                ForEach(Pace.options(for: model.activity), id: \.value) { pace in
                    Text(pace.label).tag(pace.value)
                }
            }
            .pickerStyle(.menu)
        } footer: {
            // 记忆值低于时长下限、被自动调高时的提示。
            if let notice = model.durationAdjustmentNotice {
                Text(notice)
            }
        }
    }

    /// 路线列表：规划中显示加载状态，失败时显示提示和重试，成功时显示卡片和"换一批"。
    @ViewBuilder
    private var planSection: some View {
        if let plan = model.plan {
            resultSection(plan)
        } else if model.isPlanning {
            Section {
                LoadingRow(text: "正在规划路线")
            }
        } else if let message = model.errorMessage {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Button("重试", systemImage: "arrow.clockwise") { model.retry() }
            }
        }
    }

    /// 每张路线卡片单独成组，推荐路线用强调色底突出；"换一批"在最后。
    @ViewBuilder
    private func resultSection(_ plan: RoutePlan) -> some View {
        ForEach(Array(plan.routes.enumerated()), id: \.element.id) { index, route in
            Section {
                routeCard(route, plan: plan)
                    .listRowBackground(cardBackground(isRecommended: route.id == plan.recommendedRouteID))
            } header: {
                if index == 0 {
                    HStack {
                        Text(plan.match.title)
                        Spacer()
                        Text("\(plan.routes.count) 条路线")
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                    }
                }
            }
        }

        Section {
            Button {
                model.changeBatch()
            } label: {
                Label(model.isPlanning ? "正在更换路线" : "换一批", systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, isActive: model.isPlanning && !reduceMotion)
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.isPlanning)
        } footer: {
            if let explanation = planExplanation(plan) {
                Text(explanation)
            }
        }
    }

    @ViewBuilder
    private func cardBackground(isRecommended: Bool) -> some View {
        if isRecommended {
            ZStack {
                Color(.secondarySystemGroupedBackground)
                Color.accentColor.opacity(0.12)
            }
        } else {
            Color(.secondarySystemGroupedBackground)
        }
    }

    /// 路线卡片两行：大号预计耗时与推荐标记；"目标差值 · 距离 · 路线类型"摘要。点卡片在地图上高亮该路线并进入详情页；右侧"出发"直接开始导航。
    private func routeCard(_ route: RouteCandidate, plan: RoutePlan) -> some View {
        let isSelected = model.selectedRouteID == route.id
        let isRecommended = route.id == plan.recommendedRouteID
        let blockedReason = model.departureUnavailableReason(for: route)
        return HStack(alignment: .center, spacing: 12) {
            Button {
                model.selectRoute(route)
                detailRouteID = route.id
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                        Text(Formatting.duration(route.durationSeconds))
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                        if isRecommended {
                            Text("推荐")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor, in: .capsule)
                                .foregroundStyle(.white)
                        }
                    }
                    Text("\(deltaDescription(route.durationSeconds)) · \(Formatting.distance(route.distanceMeters)) · \(detourDescription(route.detourRatio))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let blockedReason {
                        Label(blockedReason, systemImage: "exclamationmark.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(routeAccessibilityLabel(route, plan: plan))
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button {
                depart(route)
            } label: {
                Text("出发")
                    .font(.headline)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(.green)
            .disabled(blockedReason != nil)
            .accessibilityHint(blockedReason ?? "开始语音导航")
        }
        .padding(.vertical, 4)
    }

    private func deltaDescription(_ seconds: TimeInterval) -> String {
        let target = model.durationMinutes
        let minutes = Int(((seconds - Double(target * 60)) / 60).rounded())
        if minutes == 0 { return "符合目标" }
        return minutes > 0 ? "比目标多 \(minutes) 分钟" : "比目标少 \(-minutes) 分钟"
    }

    private func detourDescription(_ ratio: Double) -> String {
        guard ratio > 1.005 else { return "最短直达" }
        return "比直达远 \(Int(((ratio - 1) * 100).rounded()))%"
    }

    private func routeAccessibilityLabel(_ route: RouteCandidate, plan: RoutePlan) -> String {
        let kind = route.id == plan.recommendedRouteID ? "推荐路线" : "备选路线"
        return "\(kind)，\(Formatting.duration(route.durationSeconds))，\(Formatting.distance(route.distanceMeters))，\(deltaDescription(route.durationSeconds))，\(detourDescription(route.detourRatio))"
    }

    private func planExplanation(_ plan: RoutePlan) -> String? {
        guard plan.match == .direct else { return nil }
        let target = TimeInterval(model.durationMinutes * 60)
        return plan.recommended.durationSeconds > target
            ? "目标时长短于直达耗时，已显示最早预计到达路线。"
            : "没有更接近目标的可用路线，已显示直达路线。"
    }
}
