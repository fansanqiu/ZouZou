import SwiftUI

/// 地图上的算路卡片：点「开始」之后出现，算路中显示转圈和取消，8 秒没算出来变成失败（同一张卡片，不弹窗）。
struct CalculatingCardView: View {
    let model: PlannerModel
    /// 取消（或失败后返回）：回到运动设置，地点、运动方式和时长都保留。
    let cancel: () -> Void
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 14) {
            if model.page == .failed {
                failedContent
            } else {
                calculatingContent
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.panelBackground, in: .rect(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 2)
        .accessibilityElement(children: .contain)
    }

    private var calculatingContent: some View {
        Group {
            ProgressView()
                .controlSize(.large)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("正在找一条 \(model.durationMinutes) 分钟的路线")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("一般一两秒")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Button(action: cancel) {
                Text("取消")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(.tertiarySystemFill), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
    }

    private var failedContent: some View {
        Group {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("没算出路线")
                    .font(.headline)
                if let reason = model.errorMessage {
                    Text(reason)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            if model.canRetryCalculation {
                Button(action: retry) {
                    Text("重试")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.accentColor, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
            Button("返回设置", action: cancel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
        }
    }
}
