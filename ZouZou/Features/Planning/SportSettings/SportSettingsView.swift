import SwiftUI
import UIKit

/// 选点与绕圈共用的运动设置。
/// 版面与「设置」sheet 一致：不铺底色，露出 sheet 自带的玻璃；左上角只有关闭。
struct SportSettingsView: View {
    let model: PlannerModel
    let close: () -> Void
    /// 参数是「开始」按钮的屏幕坐标（全局），过场以整颗按钮为黑洞区域。
    let confirm: (CGRect?) -> Void
    var sweepCoordinator: LiquidGlassSweepCoordinator? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.appLanguage) private var language
    @State private var liveMinutes: Double?
    @State private var appearedAt = Date.distantPast
    @State private var panelWidth: CGFloat = 0
    @State private var confirmSource: CGRect?
    #if DEBUG
    @State private var showsSweepPreview = false
    #endif

    private var horizontalInset: CGFloat { panelWidth > 0 && panelWidth <= 320 ? 16 : 20 }

    private var targetMinutes: Double { liveMinutes ?? Double(model.settingsDuration) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView {
                    settingsContent
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                settingsContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // iOS 26 浮动玻璃弹窗底部已脱离屏幕边缘；忽略底部安全区并将内容底边锚定到弹窗底部，
        // 确保「开始」按钮底边距与左右边距同样保持精确 20pt。
        .ignoresSafeArea(.container, edges: .bottom)
        .navigationTitle(language.string("sport.settings", defaultValue: "运动设置", table: "Planning"))
        .navigationSubtitle(model.settingsSubtitle(language: language) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(role: .close) {
                    close()
                }
                .liquidGlassSweepCancelSource(sweepCoordinator, id: LiquidGlassSweepID.settingsBackCancel)
                .accessibilityLabel(language.string("sport.close_settings", defaultValue: "关闭运动设置", table: "Planning"))
            }
            #if DEBUG
            ToolbarItem(placement: .topBarTrailing) {
                Button("过场预览") {
                    showsSweepPreview = true
                }
            }
            #endif
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .onAppear { appearedAt = .now }
        #if DEBUG
        .fullScreenCover(isPresented: $showsSweepPreview) {
            SweepPreviewView(sweepCoordinator: sweepCoordinator)
        }
        #endif
    }

    private var settingsContent: some View {
        // 使用固定纵向间距而非 GeometryReader + Spacer / safeAreaInset，
        // 避免在固定高度 Sheet 上向上轻滑触发橡皮筋拉伸时，内部控件随容器高度变化发生相对抖动。
        VStack(spacing: 0) {
            sports
                .padding(.top, 8)
            durationControl
                .padding(.top, 36)
            confirmButton
                // 与上方原绿色区域到红色区域的间距（24pt）保持一致
                .padding(.top, 24)
        }
        .padding(.horizontal, horizontalInset)
        .padding(.bottom, 20)
    }

    private var confirmButton: some View {
        // 系统 primary 按钮：与其它页的主操作同一个样式，过场仍从这颗按钮起卷。
        Button(action: confirmDurationSettings) {
            Text(language.string("sport.start", defaultValue: "开始", table: "Planning"))
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(!model.canConfirmSettings)
        .liquidGlassSweepSource(sweepCoordinator, id: LiquidGlassSweepID.settingsStart)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { confirmSource = $0 }
        .accessibilityHint(confirmHint)
    }

    private var confirmHint: String {
        if model.origin != nil, model.settingsFloor == .loading {
            return language.string("sport.calculating_minimum_hint", defaultValue: "正在算最短时间", table: "Planning")
        }
        if model.canConfirmSettings {
            return language.string("sport.start_hint", defaultValue: "按这些设置找路线", table: "Planning")
        }
        return language.string("location.finding_current_hint", defaultValue: "正在找你的位置", table: "Planning")
    }

    private func confirmDurationSettings() {
        // Ignore a double tap from the previous panel.
        guard Date.now.timeIntervalSince(appearedAt) > 0.4 else { return }
        confirm(confirmSource)
    }

    /// SwiftUI 分段控制器会忽略子 Text 的 `.font`，需通过 UISegmentedControl appearance 设置为系统「副标题」（15pt，支持动态字体）。
    @MainActor
    private static let configureSegmentedFontOnce: Void = {
        let normalFont = UIFont.preferredFont(forTextStyle: .subheadline)
        let selectedFont = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        let appearance = UISegmentedControl.appearance()
        appearance.setTitleTextAttributes([.font: normalFont], for: .normal)
        appearance.setTitleTextAttributes([.font: selectedFont], for: .selected)
    }()

    /// 散步 / 跑步 / 骑行：系统分段控制器，等宽一行。最大字号下不另做回退形态，接受截断（1.3 有意收窄）。
    private var sports: some View {
        let _ = Self.configureSegmentedFontOnce
        return Picker(language.string("sport.activity", defaultValue: "运动方式", table: "Planning"), selection: Binding(
            get: { model.activity },
            set: { model.chooseActivity($0) }
        )) {
            ForEach(Activity.allCases) { Text($0.title(language: language)).tag($0) }
        }
        .pickerStyle(.segmented)
        .controlSize(.regular)
    }

    /// 上方大数字，下方弧形刻度尺（参考 @rohitcreates_ 的「Select weight」），只能拖动调整。
    private var durationControl: some View {
        VStack(spacing: 4) {
            durationReadout
                .padding(.bottom, 20)
            DurationArcRuler(
                minutes: model.settingsDuration,
                minimum: model.settingsMinimum,
                // 最短时间超过 4 小时时刻度尺锁定在最短时间上，刻度仍要画到那里。
                maximum: max(TargetDuration.maximum, model.settingsMinimum),
                isEnabled: model.canAdjustDuration,
                onPreview: { liveMinutes = $0 },
                onCommit: { model.chooseDuration($0) }
            )
            .frame(
                minHeight: typeSize.isAccessibilitySize ? DurationArcRuler.height : DurationArcRuler.minHeight,
                maxHeight: typeSize.isAccessibilitySize ? DurationArcRuler.height : .infinity
            )
            .padding(.horizontal, -horizontalInset)
            .opacity(model.canAdjustDuration ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: model.canAdjustDuration)
            if let rangeText = model.durationRangeText(language: language) {
                HStack(spacing: 6) {
                    if model.settingsFloor == .loading {
                        ProgressView().controlSize(.small)
                    }
                    Text(rangeText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: typeSize.isAccessibilitySize ? nil : .infinity)
    }

    private var durationReadout: some View {
        let accessible = typeSize.isAccessibilitySize
        let numberFont = (accessible
            ? Font.system(.largeTitle, design: .rounded, weight: .bold)
            : .system(size: 52, weight: .bold, design: .rounded)
        ).monospacedDigit()
        return DurationOdometerView(targetMinutes: targetMinutes, numberFont: numberFont)
            .frame(minHeight: 62)
            .accessibilityHidden(true)
    }
}

#if DEBUG
/// 临时过场预览页（仅 Debug）：不走真实算路，反复触发运动设置「开始」后的聚拢 + 彩色波浪过场，方便调参对比。
struct SweepPreviewView: View {
    let sweepCoordinator: LiquidGlassSweepCoordinator?
    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var isRunning = false
    @State private var showsGatherSettings = false

    private let fastID = LiquidGlassSweepID.custom("sweepPreviewFast")
    private let slowID = LiquidGlassSweepID.custom("sweepPreviewSlow")
    private let cancelID = LiquidGlassSweepID.custom("sweepPreviewCancel")

    var body: some View {
        ZStack {
            background
            controls
        }
        .ignoresSafeArea()
        .overlay(alignment: .topLeading) {
            Button("关闭") { dismiss() }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .padding(.top, 8)
                .padding(.leading, 16)
                .disabled(isRunning)
                .liquidGlassSweepCancelSource(sweepCoordinator, id: cancelID)
        }
        .overlay(alignment: .topTrailing) {
            Button("参数") { showsGatherSettings = true }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .padding(.top, 8)
                .padding(.trailing, 16)
                .disabled(isRunning)
        }
        .sheet(isPresented: $showsGatherSettings) {
            SweepGatherDebugPanel()
        }
    }

    private var background: some View {
        ZStack {
            LinearGradient(
                colors: revealed
                    ? [Color(red: 0.05, green: 0.35, blue: 0.75), Color(red: 0.10, green: 0.65, blue: 0.75)]
                    : [Color(red: 0.85, green: 0.45, blue: 0.20), Color(red: 0.70, green: 0.25, blue: 0.50)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 12) {
                Image(systemName: revealed ? "location.north.line.fill" : "figure.walk")
                    .font(.system(size: 72, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(revealed ? "模拟导航页" : "模拟运动设置")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                Text(revealed ? "路线、转向卡与底部面板就位后的画面" : "点击下方按钮开始过场")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .offset(y: -110)
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            Spacer()
            Text("反复播放 1.5 秒聚拢 + 3.93 秒彩色波浪")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
            startButton(id: fastID, title: "开始（快速算路）", workDelay: 0.5)
            startButton(id: slowID, title: "开始（慢速 6 秒）", workDelay: 6)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 48)
    }

    private func startButton(id: LiquidGlassSweepID, title: String, workDelay: TimeInterval) -> some View {
        Button {
            trigger(from: id, workDelay: workDelay)
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(isRunning || sweepCoordinator == nil)
        .liquidGlassSweepSource(sweepCoordinator, id: id)
    }

    private func trigger(from id: LiquidGlassSweepID, workDelay: TimeInterval) {
        guard let sweepCoordinator, !sweepCoordinator.isRunning else { return }
        isRunning = true
        let started = sweepCoordinator.trigger(
            from: id,
            settleDelay: .zero,
            overlayOptions: LiquidGlassSweepOverlayOptions(
                cancelAnchorID: cancelID,
                language: .simplifiedChinese
            ),
            prepareReveal: {
                revealed.toggle()
                try? await Task.sleep(for: .milliseconds(80))
                return true
            },
            onComplete: { _ in
                isRunning = false
            },
            work: {
                try? await Task.sleep(for: .seconds(workDelay))
                return .reveal
            }
        )
        if !started { isRunning = false }
    }
}
#endif
