import SwiftUI
import UIKit

/// 结束卡片（全屏）：一句文案、路线小图、距离 / 时长 / 配速。
/// 成功（≥ 5:00）与未成功都是：「完成」。
struct SummaryView: View {
    let session: EndCardSession
    let done: () -> Void

    /// 数据卡之后的日期行，随数据卡一起淡入。
    @State private var showsDetails = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var summary: HistoryRecord { session.summary }
    private var variant: EndCardVariant { session.variant }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    Image(systemName: variant == .success ? "checkmark" : "clock")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(variant == .success ? Color.accentColor : Color.secondary)
                        .frame(width: 76, height: 76)
                        .background(variant == .success ? Color.accentSoft : Color(.systemFill), in: .circle)
                        .padding(.top, 30)
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)

                    VStack(spacing: 6) {
                        Text(session.line.title)
                            .font(.largeTitle.weight(.bold))
                            .multilineTextAlignment(.center)
                        Text(session.line.subtitle)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    RouteThumbnail(coordinates: summary.travelledCoordinates, isLoop: summary.isLoop, lineWidth: 4, plannedCoordinates: summary.plannedCoordinates)
                        .padding(15)
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .background(Color.thumbnailBackground, in: .rect(cornerRadius: 18))
                        .allowsHitTesting(false)
                        .padding(.top, 22)
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)

                    VStack(spacing: 0) {
                        VStack(spacing: 10) {
                            ViewThatFits(in: .horizontal) {
                                if !dynamicTypeSize.isAccessibilitySize {
                                    HStack(spacing: 10) { distanceAndDuration }
                                }
                                VStack(spacing: 10) { distanceAndDuration }
                            }
                            stat(
                                EndCardCopy.speedLabel,
                                EndCardFormatting.speedStat(seconds: summary.elapsedSeconds, meters: summary.meters),
                                spoken: EndCardFormatting.speedSpoken(seconds: summary.elapsedSeconds, meters: summary.meters)
                            )
                        }

                        Text(session.dateLine())
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 8)
                            .accessibilityLabel(session.dateSpoken())
                    }
                    .opacity(showsDetailsOrUnsuccessful ? 1 : 0)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)

            buttons
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .background(Color(.systemGroupedBackground))
        .task { await showDetails() }
    }

    /// 未成功卡整屏一次淡入，数据卡不再单独淡入（规格 §六）。
    private var showsDetailsOrUnsuccessful: Bool { showsDetails || variant == .unsuccessful }

    /// 数据卡、日期一起淡入；减少动态时直接出现。
    private func showDetails() async {
        guard variant == .success, !showsDetails else { return }
        guard !reduceMotion else {
            showsDetails = true
            return
        }
        withAnimation(.easeOut(duration: 0.35).delay(0.3)) { showsDetails = true }
    }

    // MARK: - 按钮

    @ViewBuilder
    private var buttons: some View {
        switch variant {
        case .success:
            VStack(spacing: 10) {
                Button(action: done) { Text(EndCardCopy.doneButton) }
                    .buttonStyle(SecondaryEndCardButtonStyle())
                    .accessibilityLabel(EndCardCopy.doneAccessibilityLabel)
            }
        case .unsuccessful:
            VStack(spacing: 10) {
                Button(action: done) { Text(EndCardCopy.doneButton) }
                    .buttonStyle(SecondaryEndCardButtonStyle())
                    .accessibilityLabel(EndCardCopy.doneAccessibilityLabel)
            }
        }
    }

    // MARK: - 动作

    @ViewBuilder
    private var distanceAndDuration: some View {
        stat(EndCardCopy.distanceLabel, EndCardFormatting.distanceStat(meters: summary.meters))
        stat(EndCardCopy.durationLabel, EndCardFormatting.durationStat(seconds: summary.elapsedSeconds, variant: variant))
    }

    /// 标签 13 secondary；数值 34 bold 等宽，单位 15 semibold secondary。
    /// `spoken` 给旁白读的整句（单位读法和屏幕上不同时用）。
    @ViewBuilder
    private func stat(_ title: String, _ stat: EndCardFormatting.Stat, spoken: String? = nil) -> some View {
        if let spoken {
            statBox(title, stat)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(spoken)
        } else {
            statBox(title, stat)
                .accessibilityElement(children: .combine)
        }
    }

    private func statBox(_ title: String, _ stat: EndCardFormatting.Stat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        statNumber(stat.value)
                        statUnit(stat.unit)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    statNumber(stat.value)
                    statUnit(stat.unit)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.cardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: 16))
    }

    /// 数值用系统文字样式（常规字号下 34），随字号放大；不手写 pt。
    private var statNumberFont: Font {
        .largeTitle.weight(.bold)
    }

    private func statNumber(_ value: String) -> some View {
        Text(value)
            .font(statNumberFont)
            .foregroundStyle(value == "—" ? Color.secondary : Color.primary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    @ViewBuilder
    private func statUnit(_ unit: String?) -> some View {
        if let unit {
            Text(unit)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// 次要按钮：高 54 全宽，卡片底色，主色字；字号规则同主按钮。
struct SecondaryEndCardButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.cardBackground(reduceTransparency: reduceTransparency), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
    }
}
