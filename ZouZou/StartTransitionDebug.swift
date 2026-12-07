// =====================================================================
// 1.3 收尾删除：过场 A/B 调试切换。
// 删除步骤：删掉本文件，再删掉 ContentView.swift 里两处标着「1.3 收尾删除」的 #if DEBUG 块。
// 删除后默认用 StartTransitionStyle.standard（StartTransition.swift），改那一行即可换成另一套。
// =====================================================================
#if DEBUG
import SwiftUI

extension StartTransitionStyle {
    /// 调试构建里记住的那一套；没切换过用默认。
    static let debugStorageKey = "debug.startTransitionStyle"

    static var debugChoice: StartTransitionStyle {
        UserDefaults.standard.string(forKey: debugStorageKey).flatMap(Self.init(rawValue:)) ?? .standard
    }

    var debugName: String {
        switch self {
        case .ripple: "过场 A · 波纹与路线"
        case .liquid: "过场 B · 液态模糊"
        }
    }
}

/// 选点页左下角的小圆形玻璃按钮：点一下在 A/B 间切换，旁边浮一行字说明现在是哪套。
struct StartTransitionDebugToggle: View {
    @AppStorage(StartTransitionStyle.debugStorageKey) private var style: StartTransitionStyle = .standard
    @State private var hintID = 0
    @State private var showsHint = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                style = style == .ripple ? .liquid : .ripple
                hintID += 1
            } label: {
                Text(style == .ripple ? "A" : "B")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("切换过场，现在是\(style.debugName)")

            if showsHint {
                Text(style.debugName)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .glassEffect(.regular, in: .capsule)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsHint)
        .task(id: hintID) {
            guard hintID > 0 else { return }
            showsHint = true
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            showsHint = false
        }
    }
}
#endif
