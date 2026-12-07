import SwiftUI

/// 导航浮层顶部的转向卡（Apple 地图式两段）：上段黑底白字，大号距离加转向动作；
/// 下段更暗一条，放路名与「然后」的下一个动作图标。右侧浮着定位、音量两颗同款按钮。
struct NavigationCard: View {
    let navigation: NavigationController
    /// 定位按钮的图标与旁白按它变。
    let cameraMode: NavigationCameraMachine.Mode
    let onLocate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        VStack(spacing: 0) {
            primaryRow
            if showsSecondaryRow { secondaryRow }
        }
        .foregroundStyle(.white)
        .background(Self.primaryBackground)
        .clipShape(shape)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .overlay(alignment: .bottomTrailing) {
            // 两颗按钮浮在转向卡下方 12，右边缘与转向卡对齐：上定位、下音量。
            VStack(spacing: NavigationRoundButton.spacing) {
                NavigationLocateButton(mode: cameraMode, action: onLocate)
                VoiceVolumeControl(announcer: navigation.announcer)
            }
            .alignmentGuide(.bottom) { $0[.top] - NavigationRoundButton.spacing }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .animation(motion, value: navigation.distanceToNextStep)
        .animation(motion, value: navigation.distanceFromRoute)
        .animation(motion, value: navigation.currentInstruction)
    }

    /// 上段近黑、下段纯黑：两段在浅色与深色下都是同一套黑卡。
    static let primaryBackground = Color(white: 0.12)
    static let secondaryBackground = Color.black

    private var primaryRow: some View {
        HStack(alignment: .center, spacing: 14) {
            Group {
                if navigation.state == .rerouting {
                    ProgressView()
                        .tint(.white)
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
                Text(turnText.action)
                    .font(.system(size: 18, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
    }

    private var secondaryRow: some View {
        HStack(spacing: 8) {
            if let road = turnText.road {
                Text(road)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let upcomingSymbol {
                HStack(spacing: 4) {
                    Text("然后")
                        .font(.subheadline)
                    Image(systemName: upcomingSymbol)
                        .font(.subheadline.weight(.semibold))
                }
                .opacity(0.85)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(Self.secondaryBackground)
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

    private var turnText: NavigationTurnText { NavigationTurnText(instruction: instruction) }

    /// 正常导航时才给下一个动作；引导返回、重算时下段只留路名。
    private var upcomingSymbol: String? {
        navigation.upcomingInstruction.map(NavigationTurnText.symbol(for:))
    }

    private var showsSecondaryRow: Bool { turnText.road != nil || upcomingSymbol != nil }

    private var accessibilityText: String {
        [
            displayedDistance.map(Formatting.distance),
            turnText.action,
            turnText.road,
            navigation.upcomingInstruction.map { "然后\($0)" }
        ].compactMap { $0 }.joined(separator: "，")
    }

    private var turnSymbol: String {
        if navigation.state == .guidingBack { return "arrow.uturn.backward" }
        return NavigationTurnText.symbol(for: instruction)
    }
}

/// 导航右侧两颗按钮共用的外框：44 见方、圆形、毛玻璃。
enum NavigationRoundButton {
    static let size: CGFloat = 44
    /// 两颗按钮之间、按钮与转向卡之间都是 12。
    static let spacing: CGFloat = 12
}

extension View {
    func navigationRoundButton() -> some View {
        frame(width: NavigationRoundButton.size, height: NavigationRoundButton.size)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
    }
}

/// 定位按钮：跟随 ↔ 全路段总览；手动拖开后点一下回到跟随。
struct NavigationLocateButton: View {
    let mode: NavigationCameraMachine.Mode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: mode.locateSymbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
                .navigationRoundButton()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.locateLabel)
        .accessibilityValue(mode == .following ? "跟随中" : mode == .overview ? "总览中" : "已拖开地图")
    }
}

/// 导航底部面板：到达时刻 / 分钟 / 公里三列；点抓手或上拉展开，下滑或再点收起。
struct NavigationControls: View {
    let navigation: NavigationController
    /// 长按结束：先记下小结，再停止导航。到达终点由外层自动进入小结。
    let finish: () -> Void
    /// 显示地图 / 隐藏地图：外层用它决定是否盖住地图、隐藏转向卡。
    @Binding var mapMode: NavigationPanelMode
    /// 屏幕底部安全区：面板与 Home 指示条之间留 4。
    var bottomInset: CGFloat = 0

    static let gapAboveSafeArea: CGFloat = 4

    @State private var panel: NavigationPanelState = .collapsed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    private var showsRefresh: Bool {
        NavigationPanelPolicy.showsRefresh(
            isExpanded: panel.isExpanded, isTimedTrip: navigation.isTimedTrip, state: navigation.state
        )
    }

    var body: some View {
        panelView
            .padding(.horizontal, 16)
            .padding(.bottom, bottomInset + Self.gapAboveSafeArea)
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

                // 隐藏地图的画面（粒子 / 静态指针 / 到点提示条）由 ContentView 按 mapMode 整屏覆盖，
                // 这里只保留系统分段控件与选中态。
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
                                Image(systemName: "arrow.clockwise")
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
enum NavigationPanelMode: String, CaseIterable, Identifiable {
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
