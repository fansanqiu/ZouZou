#if DEBUG
import Observation
import SwiftUI
import UIKit

/// 刻度滚轮触感的调试调节器（仅 Debug 构建）：
/// 两个可切换的预设槽 A / B，配合实时滑杆调参；最终数值通过「复制参数」回传给开发固化。
@MainActor
@Observable
final class DurationRulerHapticTuner {
    static let shared = DurationRulerHapticTuner()

    enum Slot: String, Codable, Sendable {
        case a, b
    }

    private struct Persisted: Codable {
        var slotA: DurationRulerHapticSettings
        var slotB: DurationRulerHapticSettings
        var activeSlot: Slot
    }

    private static let storageKey = "debug.durationRulerHapticSettings.v1"

    private let defaults: UserDefaults
    private(set) var slotA: DurationRulerHapticSettings
    private(set) var slotB: DurationRulerHapticSettings
    private(set) var activeSlot: Slot

    var settings: DurationRulerHapticSettings {
        activeSlot == .a ? slotA : slotB
    }

    var otherSlotTitle: String {
        activeSlot == .a ? "B" : "A"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(Persisted.self, from: data) {
            slotA = saved.slotA
            slotB = saved.slotB
            activeSlot = saved.activeSlot
        } else {
            slotA = .current
            slotB = .alternative
            activeSlot = .a
        }
    }

    func select(_ slot: Slot) {
        guard activeSlot != slot else { return }
        activeSlot = slot
        persist()
    }

    func update(_ transform: (inout DurationRulerHapticSettings) -> Void) {
        var next = settings
        transform(&next)
        if activeSlot == .a { slotA = next } else { slotB = next }
        persist()
    }

    /// 把当前槽位恢复成默认参数。
    func resetCurrentToDefault() {
        if activeSlot == .a { slotA = .current } else { slotB = .current }
        persist()
    }

    /// 把当前槽位复制到另一槽，作为下一轮对比的起点。
    func copyCurrentToOtherSlot() {
        if activeSlot == .a { slotB = slotA } else { slotA = slotB }
        persist()
    }

    func restoreAllDefaults() {
        slotA = .current
        slotB = .alternative
        activeSlot = .a
        persist()
    }

    private func persist() {
        let payload = Persisted(slotA: slotA, slotB: slotB, activeSlot: activeSlot)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

extension DurationRulerHapticTier {
    static let tunerTiers: [DurationRulerHapticTier] = [
        .minute, .fiveMinutes, .tenMinutes, .hour, .boundary, .settle,
    ]

    var tunerTitle: String {
        switch self {
        case .minute: "1 分钟"
        case .fiveMinutes: "5 分钟"
        case .tenMinutes: "10 分钟"
        case .hour: "整小时"
        case .boundary: "边界"
        case .settle: "落位"
        }
    }
}

extension DurationRulerHapticSettings {
    /// 可粘贴回传给开发的参数摘要。
    var summaryText: String {
        var lines = ["档位  强度  锐度"]
        for tier in DurationRulerHapticTier.tunerTiers {
            let value = self[tier]
            lines.append(String(format: "%@  %.2f  %.2f", tier.tunerTitle, value.intensity, value.sharpness))
        }
        lines.append(String(format: "限频间隔 %.3f s", minimumTickInterval))
        lines.append(String(format: "快滑缩放 %.2f", fastScale))
        lines.append(String(format: "事件时长 %.3f s", eventDuration))
        return lines.joined(separator: "\n")
    }
}

/// 调试面板：顶部一条可滚动的时长刻度尺（同一套触感组件），下方滑杆实时调参。
struct DurationRulerHapticTunerPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tuner = DurationRulerHapticTuner.shared
    @State private var previewMinutes = 30
    @State private var liveMinutes: Double?
    @State private var copied = false

    private var displayedMinutes: Int {
        Int((liveMinutes ?? Double(previewMinutes)).rounded())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        slotControls
                        tierControls
                        globalControls
                        footerControls
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("刻度触感调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - 预览刻度尺

    private var preview: some View {
        VStack(spacing: 2) {
            Text("\(displayedMinutes) 分钟")
                .font(.title2.bold().monospacedDigit())
            DurationArcRuler(
                minutes: previewMinutes,
                minimum: 10,
                maximum: 240,
                isEnabled: true,
                onPreview: { liveMinutes = $0 },
                onCommit: { value in
                    previewMinutes = value
                    liveMinutes = nil
                }
            )
            .frame(height: 120)
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - 预设与操作

    private var slotControls: some View {
        HStack(spacing: 12) {
            Picker("预设", selection: Binding(
                get: { tuner.activeSlot },
                set: { tuner.select($0) }
            )) {
                Text("A").tag(DurationRulerHapticTuner.Slot.a)
                Text("B").tag(DurationRulerHapticTuner.Slot.b)
            }
            .pickerStyle(.segmented)
            .frame(width: 120)

            Button("复制到 \(tuner.otherSlotTitle)") {
                tuner.copyCurrentToOtherSlot()
            }
            .buttonStyle(.bordered)

            Button("重置当前") {
                tuner.resetCurrentToDefault()
            }
            .buttonStyle(.bordered)
        }
        .font(.subheadline)
    }

    // MARK: - 分档参数

    private var tierControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("分档参数")
                .font(.headline)
            ForEach(DurationRulerHapticTier.tunerTiers, id: \.self) { tier in
                VStack(alignment: .leading, spacing: 4) {
                    Text(tier.tunerTitle)
                        .font(.subheadline.weight(.medium))
                    parameterRow("强度", value: tuner.settings[tier].intensity, range: 0...1) { value in
                        tuner.update { $0[tier].intensity = value }
                    }
                    parameterRow("锐度", value: tuner.settings[tier].sharpness, range: 0...1) { value in
                        tuner.update { $0[tier].sharpness = value }
                    }
                }
            }
        }
    }

    // MARK: - 全局参数

    private var globalControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("全局参数")
                .font(.headline)
            parameterRow(
                "限频间隔", value: tuner.settings.minimumTickInterval,
                range: 0.016...0.080, step: 0.002, format: { String(format: "%.0f ms", $0 * 1000) }
            ) { value in tuner.update { $0.minimumTickInterval = value } }
            parameterRow(
                "快滑缩放", value: tuner.settings.fastScale,
                range: 0.30...1.00, step: 0.05, format: { String(format: "%.2f", $0) }
            ) { value in tuner.update { $0.fastScale = value } }
            parameterRow(
                "事件时长", value: tuner.settings.eventDuration,
                range: 0...0.080, step: 0.005, format: { $0 == 0 ? "瞬态" : String(format: "%.0f ms", $0 * 1000) }
            ) { value in tuner.update { $0.eventDuration = value } }
        }
    }

    // MARK: - 底部操作

    private var footerControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button(copied ? "已复制" : "复制参数") {
                    UIPasteboard.general.string = tuner.settings.summaryText
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("全部恢复默认") {
                    tuner.restoreAllDefaults()
                }
                .buttonStyle(.bordered)
            }
            Text(tuner.settings.summaryText)
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    // MARK: - 滑杆行

    private func parameterRow(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        step: Double? = nil,
        format: @escaping (Double) -> String = { String(format: "%.2f", $0) },
        set: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            if let step {
                Slider(value: Binding(get: { value }, set: set), in: range, step: step)
            } else {
                Slider(value: Binding(get: { value }, set: set), in: range)
            }
            Text(format(value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
    }
}
#endif
