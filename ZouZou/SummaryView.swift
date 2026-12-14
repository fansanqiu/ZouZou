import SwiftUI
import UIKit

/// 一次运动的小结：在结束或到达时、导航状态清空之前记下。
struct WorkoutSummary: Identifiable, Equatable {
    let id = UUID()
    let activity: Activity
    let targetMinutes: Int
    let elapsedSeconds: TimeInterval
    let travelledMeters: Double
    /// 规划路线（Apple 地图返回的整条路线）。
    let coordinates: [Coordinate]
    /// 导航中逐点累积的实际轨迹（未抽样）；写历史时才按间距抽样。
    var travelledCoordinates: [Coordinate] = []
    /// 终点名；绕圈为 nil。
    let destinationName: String?
    /// 点按「结束」提前结束（没到终点）。
    var endedEarly: Bool = false
    /// 所选配速（秒/公里）；点评快慢用。骑行也换算成分/公里。
    var targetPaceSecondsPerKilometer: Double = 0
    /// 结束时间。
    var endedAt: Date = .now
    /// 出发时间（导航开始那一刻）：结束卡片的日期行按它算，不按结束时间。
    var startedAt: Date = .now

    var isLoop: Bool { destinationName == nil }

    /// 「跑完了」/「骑完了」/「走完了」；提前结束「这次先到这里」。
    var title: String {
        if endedEarly { return "这次先到这里" }
        return "\(activity.verb)完了"
    }

    /// 「目标 30 分钟，用时 30:42」。
    var subtitle: String {
        "目标 \(targetMinutes) 分钟，用时 \(Formatting.elapsed(elapsedSeconds))"
    }

    /// 平均配速：跑步、骑行都写分:秒/公里。
    var averagePace: String {
        Formatting.averagePace(meters: travelledMeters, seconds: elapsedSeconds, activity: activity)
    }

    /// 即时点评（v25 §5）：只由本次数据算出，不存储不比较历史；一条命中即止。
    var comment: String? {
        let elapsedMinutes = Int((elapsedSeconds / 60).rounded())
        // 提前结束：只陈述长短。
        if endedEarly {
            let short = targetMinutes - elapsedMinutes
            guard short > 0 else { return nil }
            return String(format: "这次 %d 分钟，比目标短了 %d 分钟。", elapsedMinutes, short)
        }
        // 用时在目标 ±10%（压线）：达成，配速点评在它后面（v25 §5）。
        if elapsedSeconds >= TimeInterval(targetMinutes) * 60 * 0.9,
           elapsedSeconds <= TimeInterval(targetMinutes) * 60 * 1.1 {
            return String(format: "目标 %d 分钟，用时 %@，压线。", targetMinutes, Formatting.elapsed(elapsedSeconds))
        }
        // 配速比较：平均配速换算成分:秒/公里。
        if targetPaceSecondsPerKilometer > 0, travelledMeters >= 10 {
            let perKm = Int((elapsedSeconds / (travelledMeters / 1_000)).rounded())
            let actual = String(format: "%d:%02d", perKm / 60, perKm % 60)
            let target = String(
                format: "%d:%02d",
                Int(targetPaceSecondsPerKilometer) / 60,
                Int(targetPaceSecondsPerKilometer) % 60
            )
            let difference = Int(targetPaceSecondsPerKilometer) - perKm
            if difference > 0 {
                return String(format: "平均配速 %@，比目标 %@ 快了 %d 秒。", actual, target, difference)
            }
            if difference < 0 {
                return String(format: "配速 %@，比目标慢了 %d 秒。", actual, -difference)
            }
        }
        // 绕圈完成：只陈述距离。
        if isLoop {
            return String(format: "绕了一圈回到起点，距离 %@。", Formatting.distance(travelledMeters))
        }
        return nil
    }
}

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

    private var summary: WorkoutSummary { session.summary }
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
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    RouteThumbnail(coordinates: summary.travelledCoordinates, isLoop: summary.isLoop, lineWidth: 4, plannedCoordinates: summary.coordinates)
                        .padding(15)
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .background(Color.thumbnailBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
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
                                EndCardFormatting.speedStat(seconds: summary.elapsedSeconds, meters: summary.travelledMeters),
                                spoken: EndCardFormatting.speedSpoken(seconds: summary.elapsedSeconds, meters: summary.travelledMeters)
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
        stat(EndCardCopy.distanceLabel, EndCardFormatting.distanceStat(meters: summary.travelledMeters))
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
        .background(Color.cardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: Radius.card, style: .continuous))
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

/// 路线小图：画路线的形状——主色线、蓝色起点；不是绕圈时再画主色终点。
/// 传入 `plannedCoordinates` 时画双线：实际轨迹在上层（主色不透明），规划路线在下层（同主色、深浅两档 alpha），
/// 起终点标记跟随实际轨迹。历史列表的小缩略图不传，保持单线。
struct RouteThumbnail: View {
    let coordinates: [Coordinate]
    let isLoop: Bool
    var lineWidth: CGFloat = 3.5
    /// 颜色显式传入：ImageRenderer 里环境主色拿不到，`Color.accentColor` 会画成系统蓝。
    var lineColor: Color = .accentColor
    /// 起终点标记固定 14pt，历史列表里的小缩略图放不下，关掉只画折线。
    var showsMarkers = true
    /// 下层淡线（规划路线）：同主色，深浅两档 alpha；nil 时只画 `coordinates` 单线。
    var plannedCoordinates: [Coordinate]? = nil

    var body: some View {
        Canvas { context, size in
            // 实际与规划两组点共用一套包围盒，两条线叠在同一坐标系里。
            let all = (plannedCoordinates ?? []) + coordinates
            guard all.count > 1 else { return }
            let midLatitude = all.map(\.latitude).reduce(0, +) / Double(all.count)
            let xScale = cos(midLatitude * .pi / 180)
            let xs = all.map { $0.longitude * xScale }
            let ys = all.map(\.latitude)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
            // 路线外框等比缩放到 80%，四周各留 10%，再居中。
            let scale = min(size.width * 0.8 / spanX, size.height * 0.8 / spanY)
            let offsetX = (size.width - spanX * scale) / 2
            let offsetY = (size.height - spanY * scale) / 2
            func points(_ coords: [Coordinate]) -> [CGPoint] {
                coords.map { coordinate in
                    let x = coordinate.longitude * xScale
                    let y = coordinate.latitude
                    return CGPoint(x: offsetX + (x - minX) * scale, y: offsetY + (maxY - y) * scale)
                }
            }
            // 下层：规划路线，同主色、深浅两档 alpha，不画标记。
            if let plannedCoordinates, plannedCoordinates.count > 1 {
                var plannedPath = Path()
                plannedPath.addLines(points(plannedCoordinates))
                context.stroke(plannedPath, with: .color(plannedLineColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
            // 上层：实际轨迹，主色不透明。
            guard coordinates.count > 1 else { return }
            var path = Path()
            path.addLines(points(coordinates))
            context.stroke(path, with: .color(lineColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            guard showsMarkers else { return }
            // 起终点标记：半径 7。起点空心（白底、主色描边 3.5），终点实心（主色、白描边 2.5）。
            // 绕圈时起终点是一点，只画起点样式。
            func marker(_ point: CGPoint, fill: Color, stroke: Color, strokeWidth: CGFloat) {
                let outer = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
                context.fill(Path(ellipseIn: outer), with: .color(fill))
                let ring = outer.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
                context.stroke(Path(ellipseIn: ring), with: .color(stroke), style: StrokeStyle(lineWidth: strokeWidth))
            }
            let actualPoints = points(coordinates)
            if !isLoop, let last = actualPoints.last {
                marker(last, fill: lineColor, stroke: .white, strokeWidth: 2.5)
            }
            if let first = actualPoints.first {
                marker(first, fill: .white, stroke: lineColor, strokeWidth: 3.5)
            }
        }
    }

    /// 规划线颜色：同主色，浅色档 alpha 0.35、深色档 0.5（深底提一档免得糊）。
    private var plannedLineColor: Color {
        Color(uiColor: UIColor { traits in
            let alpha: CGFloat = traits.userInterfaceStyle == .dark ? 0.5 : 0.35
            return UIColor(lineColor).withAlphaComponent(alpha)
        })
    }
}
