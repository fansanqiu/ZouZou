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
    /// 终点名；绕圈 / 定时往返为 nil。
    let destinationName: String?
    /// 长按「结束」提前结束（没到终点）。
    var endedEarly: Bool = false
    /// 定时往返：路线一格写「定时往返」，点评按时到家文案（v25 §5）。
    var isTimedTrip: Bool = false
    /// 所选配速（秒/公里）；点评快慢用。骑行也换算成分/公里。
    var targetPaceSecondsPerKilometer: Double = 0
    /// 结束时间：定时往返点评里写到家时刻。
    var endedAt: Date = .now
    /// 出发时间（导航开始那一刻）：结束卡片的日期行按它算，不按结束时间。
    var startedAt: Date = .now

    var isLoop: Bool { destinationName == nil && !isTimedTrip }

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
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let elapsedMinutes = Int((elapsedSeconds / 60).rounded())
        // 提前结束：只陈述长短。
        if endedEarly {
            let short = targetMinutes - elapsedMinutes
            guard short > 0 else { return nil }
            return String(format: "这次 %d 分钟，比目标短了 %d 分钟。", elapsedMinutes, short)
        }
        // 定时往返按时回家：写定时与到家时刻。
        if isTimedTrip {
            return String(format: "定时 %d 分钟，%@ 到家，赶上了。", targetMinutes, formatter.string(from: endedAt))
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
/// 成功（≥ 5:00）：「保存成图片」「完成」；未成功：「完成」「再来一次」。
struct SummaryView: View {
    let session: EndCardSession
    let done: () -> Void
    let again: () -> Void
    /// 名字和头像：填了才显示。默认读本机设置，测试传自己的。
    var profile: EndCardProfile = .current

    /// 数据卡之后的日期行和名字行，随数据卡一起淡入。
    @State private var showsDetails = false

    @State private var saver = EndCardSaveController(library: SystemPhotoLibrary())
    @State private var showsToast = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    RouteThumbnail(coordinates: summary.coordinates, isLoop: summary.isLoop, lineWidth: 4)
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

                        nameRow
                    }
                    .opacity(showsDetailsOrUnsuccessful ? 1 : 0)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)

            if saver.showsDeniedRow { deniedRow }

            buttons
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottom) { toast }
        .sensoryFeedback(.success, trigger: saver.savedCount) { _, count in count > 0 }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { saver.refreshAuthorization() }
        }
        .task(id: saver.toastID) { await showToast() }
        .task { await showDetails() }
    }

    /// 未成功卡整屏一次淡入，数据卡不再单独淡入（规格 §六）。
    private var showsDetailsOrUnsuccessful: Bool { showsDetails || variant == .unsuccessful }

    /// 数据卡、日期、名字一起淡入；减少动态时直接出现。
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
                Button(action: save) { Text(EndCardCopy.saveImageButton) }
                    .buttonStyle(EndCardPrimaryButtonStyle())
                    .disabled(saver.state == .saving)
                    .accessibilityLabel(EndCardCopy.saveImageAccessibilityLabel)
                Button(action: done) { Text(EndCardCopy.doneButton) }
                    .buttonStyle(SecondaryEndCardButtonStyle())
                    .accessibilityLabel(EndCardCopy.doneAccessibilityLabel)
            }
        case .unsuccessful:
            VStack(spacing: 10) {
                Button(action: done) { Text(EndCardCopy.doneButton) }
                    .buttonStyle(SecondaryEndCardButtonStyle())
                    .accessibilityLabel(EndCardCopy.doneAccessibilityLabel)
                if session.retry != nil {
                    Button(action: again) { Text(EndCardCopy.retryButton) }
                        .buttonStyle(EndCardPrimaryButtonStyle())
                        .accessibilityLabel(EndCardCopy.retryAccessibilityLabel)
                }
            }
        }
    }

    /// 被拒后的一整行：说明加「去设置」，不弹窗。
    private var deniedRow: some View {
        HStack(spacing: 8) {
            Text(EndCardCopy.saveDeniedLine)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(EndCardCopy.settingsButton, action: openSettings)
                .font(.system(size: 13, weight: .semibold))
                .accessibilityLabel(EndCardCopy.settingsAccessibilityLabel)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(EndCardCopy.deniedRowAccessibilityLabel)
    }

    // MARK: - 提示条

    @ViewBuilder
    private var toast: some View {
        if showsToast, let text = saver.toastText(at: .now) {
            HStack(spacing: 6) {
                if saver.state == .saved {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                }
                Text(text).font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Color.black.opacity(0.82), in: .capsule)
            .padding(.bottom, 150)
            .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            .accessibilityElement(children: .combine)
        }
    }

    /// 出现后 2 秒收起；减弱动态效果时不做动画。
    private func showToast() async {
        guard saver.toastID > 0 else { return }
        if let text = saver.toastText(at: .now) {
            AccessibilityNotification.Announcement(text).post()
        }
        set(showing: true)
        try? await Task.sleep(for: .seconds(EndCardSaveController.toastDuration))
        guard !Task.isCancelled else { return }
        set(showing: false)
    }

    private func set(showing: Bool) {
        if reduceMotion {
            showsToast = showing
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { showsToast = showing }
        }
    }

    // MARK: - 动作

    private func save() {
        let content = EndCardImageContent(
            title: session.line.title,
            subtitle: session.line.subtitle,
            distance: EndCardFormatting.distance(meters: summary.travelledMeters),
            duration: EndCardFormatting.duration(seconds: summary.elapsedSeconds, variant: variant),
            speed: EndCardFormatting.speed(seconds: summary.elapsedSeconds, meters: summary.travelledMeters),
            dateLine: session.dateLine(),
            coordinates: summary.coordinates,
            isLoop: summary.isLoop,
            profile: profile
        )
        guard let image = EndCardImage.render(content) else {
            saver.renderFailed()
            return
        }
        Task { await saver.save(image) }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// 名字行：头像 22 圆 + 间距 8 + 名字，单行最宽 200；都没填整块不画。
    /// 整行一个元素：名字念名字，头像念「头像」，没头像不念。
    @ViewBuilder
    private var nameRow: some View {
        if profile.showsNameRow {
            HStack(spacing: 8) {
                if let avatar = profile.avatar {
                    Image(uiImage: avatar)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 22, height: 22)
                        .clipShape(Circle())
                }
                if let name = profile.name {
                    CappedWidthLayout(maxWidth: 200) {
                        Text(name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(profile.nameRowAccessibilityLabel)
        }
    }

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
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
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

/// 结束卡片的主按钮：字用系统文字样式随字号放大，封顶 xxxLarge（固定在底部，不能吃掉内容区）；高度不小于 54。
struct EndCardPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Color.onAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.accentColor, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
    }
}

/// 次要按钮：高 54 全宽，卡片底色，主色字；字号规则同主按钮。
struct SecondaryEndCardButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.cardBackground, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
    }
}

/// 路线小图：只画这条路线的形状——主色线、蓝色起点；不是绕圈时再画主色终点。
struct RouteThumbnail: View {
    let coordinates: [Coordinate]
    let isLoop: Bool
    var lineWidth: CGFloat = 3.5
    /// 颜色显式传入：ImageRenderer 里环境主色拿不到，`Color.accentColor` 会画成系统蓝。
    var lineColor: Color = .accentColor
    /// 起终点标记固定 14pt，历史列表里的小缩略图放不下，关掉只画折线。
    var showsMarkers = true

    var body: some View {
        Canvas { context, size in
            guard coordinates.count > 1 else { return }
            let midLatitude = coordinates.map(\.latitude).reduce(0, +) / Double(coordinates.count)
            let xScale = cos(midLatitude * .pi / 180)
            let xs = coordinates.map { $0.longitude * xScale }
            let ys = coordinates.map(\.latitude)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
            // 路线外框等比缩放到 80%，四周各留 10%，再居中。
            let scale = min(size.width * 0.8 / spanX, size.height * 0.8 / spanY)
            let offsetX = (size.width - spanX * scale) / 2
            let offsetY = (size.height - spanY * scale) / 2
            let points = zip(xs, ys).map { x, y in
                CGPoint(x: offsetX + (x - minX) * scale, y: offsetY + (maxY - y) * scale)
            }
            var path = Path()
            path.addLines(points)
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
            if !isLoop, let last = points.last {
                marker(last, fill: lineColor, stroke: .white, strokeWidth: 2.5)
            }
            if let first = points.first {
                marker(first, fill: .white, stroke: lineColor, strokeWidth: 3.5)
            }
        }
    }
}
