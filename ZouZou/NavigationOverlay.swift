import SwiftUI

/// 导航浮层顶部的转向卡（Apple 地图式两段）：上段黑底白字，大号距离加转向动作；
/// 下段更暗一条，放路名与「然后」的下一个动作图标。
/// 右侧三颗按钮不在这里，由地图层贴在面板上沿（见 `NavigationButtonColumnLayout`）。
struct NavigationCard: View {
    let navigation: NavigationController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 三行字号都跟随系统放大，但各自有上限：走的时候最该看清的是「往哪拐、还有多远」，
    /// 不能让下面「然后 …」那行涨到比主指令还大（AX5 原来就是这样）。
    @ScaledMetric(relativeTo: .title) private var distanceSize: CGFloat = 30
    @ScaledMetric(relativeTo: .title2) private var actionSize: CGFloat = 18
    @ScaledMetric(relativeTo: .subheadline) private var secondarySize: CGFloat = 15
    @ScaledMetric(relativeTo: .title) private var symbolSize: CGFloat = 40

    /// 上限按倍数钉住：主指令最多涨到 1.5 倍，下段再低两档以上。
    private var scaledDistanceSize: CGFloat { min(distanceSize, 30 * 1.4) }
    private var scaledActionSize: CGFloat { min(actionSize, 18 * 1.45) }
    private var scaledSecondarySize: CGFloat { min(secondarySize, scaledActionSize * 0.7) }
    private var scaledSymbolSize: CGFloat { min(symbolSize, 40 * 1.3) }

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
                        .font(.system(size: scaledSymbolSize, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: scaledSymbolSize + 8, height: scaledSymbolSize + 8)

            VStack(alignment: .leading, spacing: 2) {
                if let distance = displayedDistance {
                    Text(Formatting.distance(distance))
                        .font(.system(size: scaledDistanceSize, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: distance))
                }
                Text(turnText.action)
                    .font(.system(size: scaledActionSize, weight: .medium))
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
                    .font(.system(size: scaledSecondarySize, weight: .semibold))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let upcomingSymbol {
                HStack(spacing: 4) {
                    Text("然后")
                        .font(.system(size: scaledSecondarySize))
                    Image(systemName: upcomingSymbol)
                        .font(.system(size: scaledSecondarySize, weight: .semibold))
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

/// 导航右侧三颗按钮共用的外框：44 见方、圆形、毛玻璃。
enum NavigationRoundButton {
    static let size: CGFloat = NavigationButtonColumnLayout.size
    /// 两颗按钮之间：竖排整列一个间距。
    static let spacing: CGFloat = NavigationButtonColumnLayout.spacing
}

extension View {
    func navigationRoundButton() -> some View {
        frame(width: NavigationRoundButton.size, height: NavigationRoundButton.size)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
    }
}

/// 回到当前位置：跟随 ↔ 全路段总览；手动拖开后点一下回到跟随。
struct NavigationLocateButton: View {
    let mode: NavigationCameraMachine.Mode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: mode.locateSymbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(uiColor: Theme.accent))
                .contentTransition(.symbolEffect(.replace))
                .navigationRoundButton()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("回到当前位置")
        .accessibilityValue(mode.locateValue)
    }
}

/// 地图模式：一键在显示 / 隐藏之间切换，图标按当前档画（一张地图 / 一只计时表）。
struct NavigationMapModeButton: View {
    let mode: NavigationPanelMode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: mode.symbolName)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color(uiColor: Theme.accent))
                .contentTransition(.symbolEffect(.replace))
                .navigationRoundButton()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("地图显示方式")
        .accessibilityValue(mode.title)
        .accessibilityHint("轻点切换")
    }
}

/// 导航底部面板：和首页同一个 sheet（收起 140、展开 250、系统把手）。
/// 三列读数常在；「换一条」和「结束」只在展开时出现。
struct NavigationPanelContent: View {
    let navigation: NavigationController
    /// 长按结束：先记下小结，再停止导航。到达终点由外层自动进入小结。
    let finish: () -> Void
    /// 收起 / 展开由 sheet 的档位决定，这里只决定多显示什么。
    let isExpanded: Bool
    /// 读数区自然高：量出来交给外层算档位（设计 §3.1 两档取较大者）。
    var onReadingsHeight: (CGFloat) -> Void = { _ in }
    /// 按钮区自然高：「换一条」+「结束」，展开时才有。
    var onActionsHeight: (CGFloat) -> Void = { _ in }
    /// 封顶之后读数区能滚的高度；nil 表示不用滚。
    var readingsHeightLimit: CGFloat?

    /// 底部内边距：sheet 已经让出 Home 指示条，这里再加 12。
    static let bottomInset: CGFloat = NavigationPanelLayout.bottomPadding
    static let topInset: CGFloat = NavigationPanelLayout.topPadding
    static let itemSpacing: CGFloat = NavigationPanelLayout.itemSpacing

    @Environment(\.dynamicTypeSize) private var typeSize
    /// 读数区滚到底了没有：到底就不再提示「下面还有」。
    @State private var readingsAtBottom = false

    /// 辅助档起三列改三行：一列数字在超大字号下会挤成两个字一行。
    private var usesRows: Bool { typeSize.isAccessibilitySize }

    private var showsRefresh: Bool {
        NavigationPanelPolicy.showsRefresh(isExpanded: isExpanded, state: navigation.state)
    }

    var body: some View {
        VStack(spacing: Self.itemSpacing) {
            readings

            if isExpanded {
                actions
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, Self.topInset)
        .padding(.bottom, Self.bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// 读数区：能滚就只滚这一块，「换一条」和「结束」钉在下面不动。
    @ViewBuilder
    private var readings: some View {
        let block = TimelineView(.periodic(from: .now, by: 1)) { context in
            statsBlock(now: context.date)
                // 版面被压短时仍按自然高报尺寸，档位才不会被自己的约束越压越矮。
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(
                    for: CGFloat.self,
                    of: { $0.size.height },
                    action: { onReadingsHeight($0) }
                )
        }

        if let limit = readingsHeightLimit {
            ScrollView(.vertical) {
                block
            }
            .frame(maxHeight: limit)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.visible)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - 2
            } action: { _, atBottom in readingsAtBottom = atBottom }
            // 能滚的时候给一点暗示，别让人以为下面没了；滚到底就把提示收掉。
            .overlay(alignment: .bottom) {
                if !readingsAtBottom {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.panelBackground.opacity(0), Color.panelBackground],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: 18)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(height: 12)
                            .frame(maxWidth: .infinity)
                            .background(Color.panelBackground)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        } else {
            block
        }
    }

    private var actions: some View {
        VStack(spacing: Self.itemSpacing) {
            refreshRow

            // 隐藏地图的画面（粒子 / 静态指针 / 到点提示条）由 ContentView 按 mapMode 整屏覆盖。
            HoldToEndButton(action: finish)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(
            for: CGFloat.self,
            of: { $0.size.height },
            action: { onActionsHeight($0) }
        )
    }

    @ViewBuilder
    private func statsBlock(now: Date) -> some View {
        if usesRows {
            statsRows(now: now)
        } else {
            stats(now: now)
        }
    }

    /// 辅助档起的读数：三行，左标签右值。值右对齐、不换行、不缩字，标签最多折两行。
    private func statsRows(now: Date) -> some View {
        let remainingSeconds = remainingSeconds()
        return VStack(spacing: 0) {
            row(
                title: "到达时刻",
                value: NavigationPanelMetrics.arrivalText(now: now, remainingSeconds: remainingSeconds),
                accessibility: "到达时刻 \(NavigationPanelMetrics.arrivalText(now: now, remainingSeconds: remainingSeconds))"
            )
            row(
                title: "分钟",
                value: "\(NavigationPanelMetrics.remainingMinutes(seconds: remainingSeconds))",
                accessibility: NavigationPanelMetrics.minutesLabel(seconds: remainingSeconds)
            )
            row(
                title: "公里",
                value: NavigationPanelMetrics.kilometersText(meters: remainingMeters),
                accessibility: NavigationPanelMetrics.kilometersLabel(meters: remainingMeters)
            )
        }
    }

    /// 一行读数：标签在左、值在右，行高不少于 44；整行一个读屏元素，按视觉顺序念一句。
    private func row(title: String, value: String, accessibility: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Text(value)
                .font(.title3.bold())
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    /// 读数里的剩余距离：和分钟同一口径，只算路线内那一段。
    private var remainingMeters: Double {
        NavigationPanelMetrics.remainingDistance(
            routeDistance: navigation.route?.distanceMeters ?? 0,
            distanceRemaining: navigation.distanceRemaining
        )
    }

    /// 剩余秒数：按剩余距离占全程的比例换算；没有路线时为 0。
    private func remainingSeconds() -> TimeInterval {
        navigation.route.map {
            NavigationPanelMetrics.remainingSeconds(
                routeDuration: $0.durationSeconds,
                distanceRemaining: navigation.distanceRemaining,
                routeDistance: $0.distanceMeters
            )
        } ?? 0
    }

    private func stats(now: Date) -> some View {
        let remainingSeconds = remainingSeconds()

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
                value: NavigationPanelMetrics.kilometersText(meters: remainingMeters),
                title: "公里",
                accessibility: NavigationPanelMetrics.kilometersLabel(meters: remainingMeters)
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

/// 地图模式：显示地图 / 隐藏地图。图标跟着当前档换（一张地图 / 一只计时表）。
enum NavigationPanelMode: String, CaseIterable, Identifiable {
    case showsMap = "显示地图"
    case hidesMap = "隐藏地图"

    var id: Self { self }
    var title: String { rawValue }

    /// 按钮图标画「现在是哪一档」：显示地图一张地图，隐藏地图一只计时表。
    var symbolName: String {
        self == .showsMap ? "map" : "timer"
    }

    /// 点一下切到另一档。
    var toggled: NavigationPanelMode {
        self == .showsMap ? .hidesMap : .showsMap
    }
}

/// 「结束」：长按 1 秒才生效（单击无效），按住时从左到右填黑 28%。
/// 1 秒到给一次成功触感并结束；单击浮一句「长按 1 秒结束」1.4 秒。
struct HoldToEndButton: View {
    /// 按住多久才结束（范三球 12-07 改回 1 秒）。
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
            Text("长按 1 秒")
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
                Text("长按 1 秒结束")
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
        .accessibilityLabel("结束，长按 1 秒")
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
