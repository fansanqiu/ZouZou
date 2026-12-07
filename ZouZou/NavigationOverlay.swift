import SwiftUI

/// 导航浮层顶部的转向卡：tint 底 onTint 字，左边转向符号，右边距离和指令；下面一条 6pt 进度条。
struct NavigationCard: View {
    let navigation: NavigationController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                Group {
                    if navigation.state == .rerouting {
                        ProgressView()
                            .tint(Color.onAccent)
                            .controlSize(.large)
                            .accessibilityLabel("正在重算路线")
                    } else {
                        Image(systemName: turnSymbol)
                            .font(.system(size: 40, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    if let distance = displayedDistance {
                        Text(Formatting.distance(distance))
                            .font(.system(size: 30, weight: .bold))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: distance))
                    }
                    Text(instruction)
                        .font(.system(size: 18, weight: .medium))
                        .opacity(0.92)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .foregroundStyle(Color.onAccent)
            .background(Color.accentColor, in: .rect(cornerRadius: 24))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)

            NavigationProgressBar(progress: progress)
        }
        .overlay(alignment: .bottomTrailing) {
            // R4 音量按钮：转弯条下方，右边缘与转弯条对齐（外边距 12）。
            VoiceVolumeControl(announcer: navigation.announcer)
                .offset(y: VoiceVolumeControl.size + VoiceVolumeControl.gapBelowCard)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .animation(motion, value: navigation.distanceToNextStep)
        .animation(motion, value: navigation.distanceFromRoute)
        .animation(motion, value: navigation.currentInstruction)
        .animation(motion, value: progress)
    }

    private var displayedDistance: Double? {
        switch navigation.state {
        case .guidingBack: navigation.distanceFromRoute
        case .arrived, .idle: nil
        default: navigation.distanceToNextStep
        }
    }

    private var instruction: String {
        switch navigation.state {
        case .guidingBack: "请返回原路线"
        case .rerouting: "正在重算路线"
        default: navigation.currentInstruction
        }
    }

    private var accessibilityText: String {
        [displayedDistance.map(Formatting.distance), instruction].compactMap { $0 }.joined(separator: "，")
    }

    /// 左右转用 arrow.turn.up.right / left，其余直行 arrow.turn.up。
    private var turnSymbol: String {
        if navigation.state == .guidingBack { return "arrow.uturn.backward" }
        let text = instruction
        if text.contains("右") { return "arrow.turn.up.right" }
        if text.contains("左") { return "arrow.turn.up.left" }
        return "arrow.turn.up"
    }

    /// 已走比例 =（路线距离 − 剩余距离）÷ 路线距离。
    private var progress: Double {
        Self.progress(total: navigation.route?.distanceMeters, remaining: navigation.distanceRemaining)
    }

    static func progress(total: Double?, remaining: Double) -> Double {
        guard let total, total > 0 else { return 0 }
        return min(1, max(0, (total - remaining) / total))
    }
}

/// 定时往返计时卡（v25 §6）：转向卡位置。tint 底居中「已走 XX:XX」34pt bold；下 13pt「N 分钟定时 · 还剩 mm:ss」；提醒后换「该往回走了」。
/// 定时往返计时卡（v25 §6）：转向卡位置。tint 底居中「已走 XX:XX」34pt bold；下 13pt「N 分钟定时 · 还剩 mm:ss」；提醒后换「该往回走了」。
/// 下方接同款 6pt 进度条（进度 = 已走 / 总时长）。
struct TimedNavigationCard: View {
    let navigation: NavigationController
    /// 定时总时长（秒）：进度与「还剩」用。
    let totalSeconds: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 4) {
                if navigation.isReminderActive {
                    Text("该往回走了")
                        .font(.system(size: 18, weight: .semibold))
                    Text("往回走，保证按点到家")
                        .font(.system(size: 13))
                        .opacity(0.92)
                } else {
                    Text(Formatting.elapsed(navigation.elapsedTime()))
                        .font(.system(size: 34, weight: .bold))
                        .monospacedDigit()
                    Text(remainingText)
                        .font(.system(size: 13))
                        .opacity(0.92)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .foregroundStyle(Color.onAccent)
            .background(Color.accentColor, in: .rect(cornerRadius: 24))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(navigation.isReminderActive ? "该往回走了，往回走保证按点到家" : accessibilityText)

            NavigationProgressBar(progress: progress)
        }
        .overlay(alignment: .bottomTrailing) {
            VoiceVolumeControl(announcer: navigation.announcer)
                .offset(y: VoiceVolumeControl.size + VoiceVolumeControl.gapBelowCard)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .animation(motion, value: navigation.isReminderActive)
        .animation(motion, value: progress)
    }

    /// 进度 = 已走 / 总时长（v25 §6：顶部进度条按时长计）。
    private var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return min(1, navigation.elapsedTime() / totalSeconds)
    }

    private var remainingSeconds: TimeInterval {
        max(0, totalSeconds - navigation.elapsedTime())
    }

    private var remainingText: String {
        "\(Int(totalSeconds / 60)) 分钟定时 · 还剩 \(Formatting.elapsed(remainingSeconds))"
    }

    private var accessibilityText: String {
        "已走 \(Formatting.elapsed(navigation.elapsedTime()))"
    }
}
struct NavigationProgressBar: View {
    let progress: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor)
                    .frame(width: proxy.size.width * progress)
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("进度")
        .accessibilityValue("已完成 \(Int((progress * 100).rounded()))%")
    }
}

/// 导航底部面板：到达时刻 / 分钟 / 公里三列；点抓手或上拉展开，下滑或再点收起。
struct NavigationControls: View {
    let navigation: NavigationController
    /// 长按结束：先记下小结，再停止导航。到达终点由外层自动进入小结。
    let finish: () -> Void
    @Binding var isFollowingUser: Bool
    @Binding var recenterRequest: Int
    /// 屏幕底部安全区：面板与 Home 指示条之间留 12。
    var bottomInset: CGFloat = 0

    @State private var panel: NavigationPanelState = .collapsed
    @State private var mapMode: NavigationPanelMode = .showsMap
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    private var showsRefresh: Bool {
        NavigationPanelPolicy.showsRefresh(
            isExpanded: panel.isExpanded, isTimedTrip: navigation.isTimedTrip,
            isReturningToStart: navigation.isReturningToStart, state: navigation.state
        )
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if !isFollowingUser {
                Button {
                    isFollowingUser = true
                    recenterRequest += 1
                } label: {
                    Image(systemName: "location.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("回到当前位置")
                .transition(.scale.combined(with: .opacity))
            }

            panelView
        }
        .padding(.horizontal, 16)
        .padding(.bottom, bottomInset + 12)
        .animation(motion, value: isFollowingUser)
        .animation(motion, value: panel)
    }

    private var panelView: some View {
        VStack(spacing: 12) {
            handle

            TimelineView(.periodic(from: .now, by: 1)) { context in
                stats(now: context.date)
            }

            if panel.isExpanded {
                Picker("地图显示方式", selection: $mapMode) {
                    ForEach(NavigationPanelMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                refreshRow

                // shortcut: 隐藏地图画面由后续票接入，这里只保留系统分段控件与选中态。
                HoldToEndButton(action: finish)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(Color.panelBackground, in: shape)
        .clipShape(shape)
        .shadow(color: .black.opacity(0.14), radius: 17, y: -10)
    }

    /// 36×5 的抓手，整条 22 高的区域可点可拖。
    private var handle: some View {
        Capsule()
            .fill(Color(.tertiaryLabel).opacity(0.45))
            .frame(width: 36, height: 5)
            .padding(.top, 4)
            .frame(height: 22, alignment: .top)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(motion) { panel.toggle() }
            }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onEnded { value in
                        withAnimation(motion) {
                            panel = NavigationPanelState.afterDrag(
                                from: panel,
                                translation: Double(value.translation.height),
                                predictedEnd: Double(value.predictedEndTranslation.height)
                            )
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(panel.isExpanded ? "收起面板" : "展开面板")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                withAnimation(motion) { panel.toggle() }
            }
    }

    private func stats(now: Date) -> some View {
        let remainingSeconds = navigation.route.map {
            NavigationPanelMetrics.remainingSeconds(
                routeDuration: $0.durationSeconds,
                distanceRemaining: navigation.distanceRemaining,
                routeDistance: $0.distanceMeters
            )
        } ?? 0

        return HStack(spacing: 0) {
            stat(
                value: NavigationPanelMetrics.arrivalText(now: now, remainingSeconds: remainingSeconds),
                title: "到达时刻",
                accessibility: NavigationPanelMetrics.arrivalLabel(now: now, remainingSeconds: remainingSeconds)
            )
            stat(
                value: "\(NavigationPanelMetrics.remainingMinutes(seconds: remainingSeconds))",
                title: "分钟",
                accessibility: NavigationPanelMetrics.minutesLabel(seconds: remainingSeconds)
            )
            stat(
                value: NavigationPanelMetrics.kilometersText(meters: navigation.distanceRemaining),
                title: "公里",
                accessibility: NavigationPanelMetrics.kilometersLabel(meters: navigation.distanceRemaining)
            )
        }
    }

    /// 展开后的一行：「换一条」；失败时下面一行小字（不弹 Alert）。
    @ViewBuilder
    private var refreshRow: some View {
        if showsRefresh || navigation.isRefreshingRoute || navigation.refreshMessage != nil {
            VStack(alignment: .leading, spacing: 6) {
                if showsRefresh || navigation.isRefreshingRoute {
                    Button {
                        Task { await navigation.refreshRoute() }
                    } label: {
                        HStack(spacing: 6) {
                            if navigation.isRefreshingRoute {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text("换一条")
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glass)
                    .disabled(navigation.isRefreshingRoute)
                    .accessibilityHint("换一条新路线，起点在 200 米内")
                }
                if let message = navigation.refreshMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 数字在上、标签在下；超大字号时标签可换行，面板随内容长高。
    private func stat(value: String, title: String, accessibility: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title.bold())
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }
}

/// 面板分段：显示地图 / 隐藏地图。
private enum NavigationPanelMode: String, CaseIterable, Identifiable {
    case showsMap = "显示地图"
    case hidesMap = "隐藏地图"

    var id: Self { self }
    var title: String { rawValue }
}

/// 「结束」：长按 2.5 秒才生效（单击无效），按住时从左到右填黑 28%。
/// 2.5 秒到给一次成功触感并结束；单击浮一句「长按 2.5 秒结束」1.4 秒。
struct HoldToEndButton: View {
    /// 按住多久才结束（范三球定为 2.5 秒）。
    static let holdSeconds: Double = HoldToEndMachine.holdSeconds
    let action: () -> Void
    @State private var machine = HoldToEndMachine()
    @State private var showsHint = false
    @State private var hapticCount = 0
    @State private var hasFired = false
    @State private var hintTask: Task<Void, Never>?

    private var showsFill: Bool { machine.isPressing || machine.isCompleted }

    private var fillAnimation: Animation {
        machine.isPressing
            ? .linear(duration: HoldToEndMachine.holdSeconds)
            : .easeOut(duration: HoldToEndMachine.releaseSeconds)
    }

    var body: some View {
        VStack(spacing: 1) {
            Text("结束")
                .font(.headline)
            Text("长按 2.5 秒")
                .font(.caption2)
                .opacity(0.85)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 54)
        .background {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Color.danger
                    Color.black.opacity(0.28)
                        .frame(width: showsFill ? proxy.size.width : 0)
                        .animation(fillAnimation, value: showsFill)
                }
            }
        }
        .clipShape(.capsule)
        .contentShape(.capsule)
        .overlay(alignment: .top) {
            if showsHint {
                Text("长按 2.5 秒结束")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular, in: .capsule)
                    .fixedSize()
                    .offset(y: -40)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .onLongPressGesture(minimumDuration: HoldToEndMachine.holdSeconds, maximumDistance: 30) {
            completeIfNeeded()
        } onPressingChanged: { pressing in
            if pressing {
                startPress()
            } else {
                endPress()
            }
        }
        .sensoryFeedback(.success, trigger: hapticCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("结束，长按 2.5 秒")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { fire() }
        .accessibilityAction(named: "结束") { fire() }
        .onDisappear { hintTask?.cancel() }
    }

    private func startPress() {
        hintTask?.cancel()
        if showsHint { withAnimation(.easeOut(duration: 0.15)) { showsHint = false } }
        if machine.isCompleted {
            machine.reset()
            hasFired = false
        }
        _ = machine.press(at: .now)
    }

    private func endPress() {
        switch machine.release(at: .now) {
        case .completed:
            completeIfNeeded()
        case .tap:
            flashHint()
        default:
            break
        }
    }

    /// 长按回调与松手回调的先后顺序不固定：两个入口都走这里，按状态机去重。
    private func completeIfNeeded() {
        if machine.update(at: .now) == .completed || machine.isCompleted {
            fire()
        }
    }

    private func fire() {
        guard !hasFired else { return }
        hasFired = true
        hapticCount += 1
        action()
    }

    private func flashHint() {
        hintTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { showsHint = true }
        hintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { showsHint = false }
        }
    }
}
