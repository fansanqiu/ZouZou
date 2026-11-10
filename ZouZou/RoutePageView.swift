import SwiftUI

/// 路线页：运动方式、总时长与配速，以及路线列表（规划中、失败重试、批次与换一批）。
struct RoutePageView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    @Binding var isDurationWheelExpanded: Bool
    /// 点路线卡片时进入的路线详情页。
    @Binding var detailRouteID: UUID?
    let depart: (RouteCandidate) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        Form {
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

    /// "总时长 · 配速"一行，点开后显示总时长滚轮和配速选项。
    private var durationAndPaceSection: some View {
        Section {
            Button {
                withAnimation(motion) { isDurationWheelExpanded.toggle() }
            } label: {
                HStack {
                    Text("\(model.durationMinutes) 分钟 · \(model.pace.label)")
                        .monospacedDigit()
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(isDurationWheelExpanded ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("总时长 \(model.durationMinutes) 分钟，\(model.pace.label)")
            .accessibilityHint(isDurationWheelExpanded ? "收起调整" : "展开调整总时长和配速")

            // 记忆值低于时长下限、被自动调高时的提示。
            if let notice = model.durationAdjustmentNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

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

                Picker("配速或速度", selection: Binding(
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

    private func resultSection(_ plan: RoutePlan) -> some View {
        Section {
            ForEach(plan.routes) { route in
                routeCard(route, plan: plan)
            }

            Button {
                model.changeBatch()
            } label: {
                Label(model.isPlanning ? "正在更换路线" : "换一批", systemImage: "arrow.clockwise")
                    .symbolEffect(.rotate, isActive: model.isPlanning && !reduceMotion)
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.isPlanning)
        } header: {
            HStack {
                Text(plan.match.title)
                Spacer()
                Text("\(plan.routes.count) 条路线")
                    .foregroundStyle(.secondary)
                    .textCase(nil)
            }
        } footer: {
            if let explanation = planExplanation(plan) {
                Text(explanation)
            }
        }
    }

    /// 路线卡片：点卡片在地图上高亮该路线并进入详情页；右侧"出发"直接开始导航。
    private func routeCard(_ route: RouteCandidate, plan: RoutePlan) -> some View {
        let isSelected = model.selectedRouteID == route.id
        let blockedReason = model.departureUnavailableReason(for: route)
        return HStack(alignment: .center, spacing: 12) {
            Button {
                model.selectRoute(route)
                detailRouteID = route.id
            } label: {
                HStack(alignment: .top) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(Formatting.duration(route.durationSeconds))
                                .font(.headline)
                                .monospacedDigit()
                            if route.id == plan.recommendedRouteID {
                                Text("推荐")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.15), in: .capsule)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text("\(deltaDescription(route.durationSeconds)) · \(Formatting.distance(route.distanceMeters))")
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(detourDescription(route.detourRatio))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let blockedReason {
                            Text(blockedReason)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(routeAccessibilityLabel(route, plan: plan))
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button("出发") { depart(route) }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(blockedReason != nil)
                .accessibilityHint(blockedReason ?? "开始语音导航")
        }
    }

    private func deltaDescription(_ seconds: TimeInterval) -> String {
        let target = model.durationMinutes
        let minutes = Int(((seconds - Double(target * 60)) / 60).rounded())
        if minutes == 0 { return "符合目标" }
        return minutes > 0 ? "比目标多 \(minutes) 分钟" : "比目标少 \(-minutes) 分钟"
    }

    private func detourDescription(_ ratio: Double) -> String {
        guard ratio > 1.005 else { return "最短直达" }
        return "比直达多 \(Int(((ratio - 1) * 100).rounded()))% 路程"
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
