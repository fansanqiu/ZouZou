import SwiftUI

/// 地图上的算路卡片：点「开始」之后出现，算路中显示转圈和取消，8 秒没算出来变成失败（同一张卡片，不弹窗）。
struct CalculatingCardView: View {
    let model: PlannerModel
    /// 取消（或失败后返回）：回到运动设置，地点、运动方式和时长都保留。
    let cancel: () -> Void
    let retry: () -> Void
    @Environment(\.appLanguage) private var language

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
        let duration = Formatting.minutes(model.durationMinutes, language: language)
        return Group {
            ProgressView()
                .controlSize(.large)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(language.string("plan.calculating", defaultValue: "正在找一条 \(duration)的路线", table: "Planning"))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.string("plan.usual_wait", defaultValue: "一般一两秒", table: "Planning"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Button(action: cancel) {
                Text(language.string("plan.cancel", defaultValue: "取消", table: "Planning"))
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
                Text(language.string("plan.failed", defaultValue: "没算出路线", table: "Planning"))
                    .font(.headline)
                if let reason = model.errorMessage(language: language) {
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
                    Text(language.string("plan.retry", defaultValue: "重试", table: "Planning"))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Color.accentColor, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
            Button(language.string("plan.back_to_settings", defaultValue: "返回设置", table: "Planning"), action: cancel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
        }
    }
}
