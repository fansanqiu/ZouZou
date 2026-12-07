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

/// 导航浮层底部的玻璃浮卡：还剩 / 已用时，右边长按「结束」；不跟随时多一个回到当前位置。
struct NavigationControls: View {
    let navigation: NavigationController
    /// 长按结束：先记下小结，再停止导航。到达终点由外层自动进入小结。
    let finish: () -> Void
    @Binding var isFollowingUser: Bool
    @Binding var recenterRequest: Int
    /// 面板展开：只有展开时才有「换一条」，收起时一个都不出现。
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    private var showsRefresh: Bool {
        NavigationPanelPolicy.showsRefresh(
            isExpanded: isExpanded, isTimedTrip: navigation.isTimedTrip,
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

            VStack(spacing: 12) {
            if isExpanded {
                refreshRow
                    .transition(.opacity)
            }
            HStack(spacing: 20) {
                stat("还剩", Formatting.distance(navigation.distanceRemaining))
                    .contentTransition(.numericText(value: navigation.distanceRemaining))
                    .animation(motion, value: navigation.distanceRemaining)

                TimelineView(.periodic(from: navigation.startedAt ?? .now, by: 1)) { context in
                    stat("已用时", Formatting.elapsed(navigation.elapsedTime(at: context.date)))
                }

                Spacer(minLength: 0)

                Button {
                    isExpanded.toggle()
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "收起面板" : "展开面板")

                HoldToEndButton(action: finish)
            }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
        }
        .padding(.horizontal, 12)
        .animation(motion, value: isFollowingUser)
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

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 22, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 「结束」：长按 2.5 秒才生效（单击无效），按住时从左到右填充白 25%；2.5 秒到 .impact(.medium)。
/// 中途松手进度回退，并在上方短暂提示「按住 2.5 秒结束」。旁白用户可直接执行操作。
struct HoldToEndButton: View {
    /// 按住多久才结束（范三球定为 2.5 秒）。
    static let holdSeconds: Double = 2.5
    let action: () -> Void
    @State private var isPressing = false
    @State private var showsHint = false
    @State private var finishCount = 0
    @State private var hintTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            Text("结束")
                .font(.system(size: 17, weight: .semibold))
            Text("长按 2.5 秒")
                .font(.system(size: 11))
                .opacity(0.85)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 52)
        .background {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Color.danger
                    Color.white.opacity(0.25)
                        .frame(width: isPressing ? proxy.size.width : 0)
                        .animation(isPressing ? .linear(duration: Self.holdSeconds) : .easeOut(duration: 0.2), value: isPressing)
                }
            }
        }
        .clipShape(.capsule)
        .contentShape(.capsule)
        .overlay(alignment: .top) {
            if showsHint {
                Text("按住 2.5 秒结束")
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
        .onLongPressGesture(minimumDuration: Self.holdSeconds, maximumDistance: 30) {
            isPressing = false
            finishCount += 1
            action()
        } onPressingChanged: { pressing in
            if pressing {
                hideHint()
            } else if isPressing {
                // 中途松手：进度回退并提示。（完成时 perform 先把 isPressing 置为 false，不会走到这里。）
                flashHint()
            }
            isPressing = pressing
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: finishCount)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("结束运动")
        .accessibilityHint("长按两秒半结束")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
        .onDisappear { hintTask?.cancel() }
    }

    private func flashHint() {
        hintTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { showsHint = true }
        hintTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { showsHint = false }
        }
    }

    private func hideHint() {
        hintTask?.cancel()
        if showsHint { withAnimation(.easeOut(duration: 0.2)) { showsHint = false } }
    }
}
