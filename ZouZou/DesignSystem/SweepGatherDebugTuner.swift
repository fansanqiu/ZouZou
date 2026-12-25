#if DEBUG
import Observation
import SwiftUI
import UIKit

/// 聚拢（黑洞）参数调试器（仅 Debug）：调整后回到预览页点「开始」即用新参数重播。
@MainActor
@Observable
final class SweepGatherDebugTuner {
    static let shared = SweepGatherDebugTuner()

    struct Settings: Equatable, Codable {
        var pull: Double = 24
        var pullNearScale: Double = 0.07
        var pullFarScale: Double = 4.0
        var pullFalloff: Double = 900
        var inhale: Double = 56
        var gatherGlow: Double = 0.33
        var gatherDots: Double = 1.0
        var particleCount: Int = 96
        var particleReach: Double = 420
        var particleFlight: Double = 44
        var particleGap: Double = 24
        var particleSpread: Double = 1.0

        static let defaults = Settings()
    }

    private static let storageKey = "debug.sweepGatherSettings.v1"

    private let defaults: UserDefaults
    private(set) var settings: Settings

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = saved
        } else {
            settings = .defaults
        }
    }

    func apply(to style: inout LiquidGlassWaveModel.Style) {
        let s = settings
        style.pull = s.pull
        style.pullNearScale = s.pullNearScale
        style.pullFarScale = s.pullFarScale
        style.pullFalloff = s.pullFalloff
        style.inhale = s.inhale
        style.gatherGlow = s.gatherGlow
        style.gatherDots = s.gatherDots
        style.particleCount = max(8, s.particleCount)
        style.particleGap = max(0, s.particleGap)
        style.particleReach = max(style.particleGap, s.particleReach)
        style.particleFlight = max(0, s.particleFlight)
        style.particleSpread = s.particleSpread
    }

    func update(_ transform: (inout Settings) -> Void) {
        var next = settings
        transform(&next)
        settings = next
        persist()
    }

    func reset() {
        settings = .defaults
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    var summaryText: String {
        let s = settings
        func f(_ value: Double, _ digits: Int) -> String {
            String(format: "%.\(digits)f", value)
        }
        return [
            "pull=\(f(s.pull, 1)) near=\(f(s.pullNearScale, 2)) far=\(f(s.pullFarScale, 2)) falloff=\(f(s.pullFalloff, 0))",
            "inhale=\(f(s.inhale, 0)) glow=\(f(s.gatherGlow, 2)) dots=\(f(s.gatherDots, 2))",
            "count=\(s.particleCount) reach=\(f(s.particleReach, 0)) flight=\(f(s.particleFlight, 0)) gap=\(f(s.particleGap, 0)) spread=\(f(s.particleSpread, 2))",
        ].joined(separator: "\n")
    }
}

struct SweepGatherDebugPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tuner = SweepGatherDebugTuner.shared
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("调整后关闭面板，在预览页点「开始」用新参数重播；正在播放的这一轮不会变化。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    section("拉扯形变") {
                        row("基础引力 pull", value: tuner.settings.pull, range: 0...48, step: 1, format: "%.0f") { v in
                            tuner.update { $0.pull = v }
                        }
                        row("近端缩放 near", value: tuner.settings.pullNearScale, range: 0...0.5, step: 0.01) { v in
                            tuner.update { $0.pullNearScale = v }
                        }
                        row("远端缩放 far", value: tuner.settings.pullFarScale, range: 0.5...6, step: 0.1) { v in
                            tuner.update { $0.pullFarScale = v }
                        }
                        row("过渡距离 falloff", value: tuner.settings.pullFalloff, range: 300...1800, step: 50, format: "%.0f") { v in
                            tuner.update { $0.pullFalloff = v }
                        }
                    }
                    section("聚拢") {
                        row("吸气半径 inhale", value: tuner.settings.inhale, range: 0...120, step: 2, format: "%.0f") { v in
                            tuner.update { $0.inhale = v }
                        }
                        row("光晕强度 glow", value: tuner.settings.gatherGlow, range: 0...0.8, step: 0.02) { v in
                            tuner.update { $0.gatherGlow = v }
                        }
                        row("粒子强度 dots", value: tuner.settings.gatherDots, range: 0...2, step: 0.05) { v in
                            tuner.update { $0.gatherDots = v }
                        }
                    }
                    section("粒子") {
                        row("粒子数量 count", value: Double(tuner.settings.particleCount), range: 16...200, step: 8, format: "%.0f") { v in
                            tuner.update { $0.particleCount = Int(v) }
                        }
                        row("出现范围 reach", value: tuner.settings.particleReach, range: 150...800, step: 10, format: "%.0f") { v in
                            tuner.update { $0.particleReach = v }
                        }
                        row("每次吸入 flight", value: tuner.settings.particleFlight, range: 10...120, step: 2, format: "%.0f") { v in
                            tuner.update { $0.particleFlight = v }
                        }
                        row("最小间距 gap", value: tuner.settings.particleGap, range: 0...80, step: 4, format: "%.0f") { v in
                            tuner.update { $0.particleGap = v }
                        }
                        row("散布 spread", value: tuner.settings.particleSpread, range: 0...2, step: 0.05) { v in
                            tuner.update { $0.particleSpread = v }
                        }
                    }
                    Text(tuner.summaryText)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    HStack(spacing: 12) {
                        Button(copied ? "已复制" : "复制参数") {
                            UIPasteboard.general.string = tuner.summaryText
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("恢复默认") { tuner.reset() }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .navigationTitle("聚拢参数调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }

    private func row(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        step: Double,
        format: String = "%.2f",
        set: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: set), in: range, step: step)
        }
    }
}
#endif
