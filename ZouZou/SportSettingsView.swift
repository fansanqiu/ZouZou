import SwiftUI

/// 选点与绕圈共用的运动设置；「好」由调用方决定去路线页还是直接导航。
struct SportSettingsView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    let close: () -> Void
    /// 参数是「开始」按钮的屏幕坐标（全局），波浪过场从这里起卷（追加六）。
    let confirm: (CGRect?) -> Void
    var buttonDriver = LiquidGlassButtonDriver()
    var sweepCoordinator: LiquidGlassSweepCoordinator? = nil
    /// 标题行右侧 44×44 的空位：小屏放不下浮在地图上的「回到原位」时，按钮落到这里。
    var headerAccessory: AnyView? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var liveMinutes: Int?
    @State private var appearedAt = Date.distantPast
    @State private var panelWidth: CGFloat = 0
    @State private var confirmSource: CGRect?

    private var horizontalInset: CGFloat { panelWidth > 0 && panelWidth <= 320 ? 16 : 20 }

    private var displayedMinutes: Int { liveMinutes ?? model.settingsDuration }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 12) {
                    sports
                    durationControl
                }
                .padding(.horizontal, horizontalInset)
                .padding(.top, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            confirmButton
                .background(Color(uiColor: .systemBackground))
        }
        .background(Color(uiColor: .systemBackground))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .onAppear { appearedAt = .now }
    }

    private var header: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button {
                    close()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .liquidGlassSweepCancelSource(sweepCoordinator, id: LiquidGlassSweepID.settingsBackCancel)
                .accessibilityLabel("返回首页")
                Text("运动设置")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                if let headerAccessory {
                    headerAccessory
                } else {
                    Color.clear.frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            Text(model.settingsSubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 8)
    }

    private var confirmButton: some View {
        LiquidGlassActionButton(
            driver: buttonDriver,
            isEnabled: model.canConfirmSettings,
            interactive: true,
            action: confirmDurationSettings
        )
        .liquidGlassSweepSource(sweepCoordinator, id: LiquidGlassSweepID.settingsStart)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { confirmSource = $0 }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .accessibilityHint(confirmHint)
    }

    private var confirmHint: LocalizedStringKey {
        if model.origin == nil { return "正在找你的位置" }
        if model.settingsFloor == .loading { return "正在算最短时间" }
        guard model.canConfirmSettings else { return "正在找你的位置" }
        return "按这些设置找路线"
    }

    private func confirmDurationSettings() {
        // Ignore a double tap from the previous panel.
        guard Date.now.timeIntervalSince(appearedAt) > 0.4 else { return }
        confirm(confirmSource)
    }

    /// 散步 / 跑步 / 骑行：系统分段控制器，等宽一行。最大字号下不另做回退形态，接受截断（1.3 有意收窄）。
    private var sports: some View {
        Picker("运动方式", selection: Binding(
            get: { model.activity },
            set: { model.chooseActivity($0) }
        )) {
            ForEach(Activity.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// 上方大数字，下方弧形刻度尺（参考 @rohitcreates_ 的「Select weight」），只能拖动调整。
    private var durationControl: some View {
        VStack(spacing: 8) {
            durationReadout
                .padding(.top, 20)
            DurationArcRuler(
                minutes: model.settingsDuration,
                minimum: model.settingsMinimum,
                // 最短时间超过 12 小时时刻度尺锁定在最短时间上，刻度仍要画到那里。
                maximum: max(TargetDuration.maximum, model.settingsMinimum),
                isEnabled: model.canAdjustDuration,
                onPreview: { liveMinutes = $0 },
                onCommit: { model.chooseDuration($0) }
            )
            .frame(height: DurationArcRuler.height)
            .padding(.horizontal, -horizontalInset)
            .opacity(model.canAdjustDuration ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: model.canAdjustDuration)
            HStack(spacing: 6) {
                if model.settingsFloor == .loading {
                    ProgressView().controlSize(.small)
                }
                Text(model.durationRangeText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
    }

    private var durationReadout: some View {
        let accessible = typeSize.isAccessibilitySize
        let numberFont = (accessible ? Font.largeTitle.bold() : .system(size: 52, weight: .bold)).monospacedDigit()
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            ForEach(Array(TargetDuration.parts(displayedMinutes).enumerated()), id: \.offset) { _, part in
                Text("\(part.value)")
                    .font(numberFont)
                    .contentTransition(.numericText(value: Double(part.value)))
                Text(part.unit)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(minHeight: 62)
        .accessibilityHidden(true)
    }
}
