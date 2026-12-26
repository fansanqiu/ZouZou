import SwiftUI

/// 导航浮层顶部的转向卡：系统玻璃质感，大号距离加转向动作。
/// 保留 Apple 当前指令与路名，供用户对照实地。
/// 右侧三颗按钮不在这里，由地图层贴在面板上沿（见 `NavigationButtonColumnLayout`）。
struct NavigationCard: View {
    let navigation: NavigationController
    @Environment(\.appLanguage) private var language
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// 字号跟随系统放大，但有上限：走的时候最该看清的是「往哪拐、还有多远」。
    @ScaledMetric(relativeTo: .title) private var distanceSize: CGFloat = 30
    @ScaledMetric(relativeTo: .title2) private var actionSize: CGFloat = 18
    @ScaledMetric(relativeTo: .title) private var symbolSize: CGFloat = 40

    /// 上限按倍数钉住：主指令最多涨到 1.5 倍，下段再低两档以上。
    private var scaledDistanceSize: CGFloat { min(distanceSize, 30 * 1.4) }
    private var scaledActionSize: CGFloat { min(actionSize, 18 * 1.45) }
    private var scaledSymbolSize: CGFloat { min(symbolSize, 40 * 1.3) }

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        primaryRow
            .foregroundStyle(.primary)
            .modifier(GlassCardSurface(shape: shape, reduceTransparency: reduceTransparency))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .animation(motion, value: navigation.distanceToNextStep)
            .animation(motion, value: navigation.distanceFromRoute)
            .animation(motion, value: navigation.currentInstruction)
    }

    private var primaryRow: some View {
        HStack(alignment: .center, spacing: 14) {
            Group {
                if navigation.state == .rerouting {
                    ProgressView()
                        .controlSize(.large)
                        .accessibilityLabel(language.navigationString("nav.state.rerouting", "正在重算路线"))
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
                    Text(NavigationPanelMetrics.distanceLabel(meters: distance, language: language, locale: locale))
                        .font(.system(size: scaledDistanceSize, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: distance))
                }
                Text(instruction)
                    .font(.system(size: scaledActionSize, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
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
        case .guidingBack: language.navigationString("nav.state.guidingBack", "请返回原路线")
        case .rerouting: language.navigationString("nav.state.rerouting", "正在重算路线")
        default: navigation.currentInstruction
        }
    }

    private var accessibilityText: String {
        NavigationCardCopy.accessibilityText(distance: displayedDistance, action: instruction, language: language, locale: locale)
    }

    private var turnSymbol: String {
        if navigation.state == .guidingBack { return "arrow.uturn.backward" }
        if navigation.state == .arrived { return "checkmark" }
        return navigation.hasCurrentManeuver ? NavigationTurnText.symbol(for: instruction) : "arrow.up"
    }
}

/// 顶部转向卡的玻璃底：`.regular` 液态玻璃；开启「减弱透明度」时退回系统面板实底，保住对比度。
private struct GlassCardSurface<S: Shape>: ViewModifier {
    let shape: S
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color.panelBackground, in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

/// 转向卡的读屏文本按界面语言读距离，并保留当前动作。
enum NavigationCardCopy {
    static func accessibilityText(
        distance: Double?, action: String, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil
    ) -> String {
        guard let distance else { return action }
        let distanceText = NavigationPanelMetrics.distanceLabel(meters: distance, language: language, locale: locale)
        return language.navigationString("nav.card.accessibility", "\(distanceText)，\(action)")
    }
}

/// 地图圆形浮层按钮共用的内图标尺寸与间距：外框与高度交由系统 `.glass` + `.controlSize(.large)` 决定。
enum NavigationRoundButton {
    static let size: CGFloat = NavigationButtonColumnLayout.size
    /// 图标内部固定方框，保证不同 SF Symbol 切换时系统圆形玻璃外径完全一致。
    static let iconSize: CGFloat = 24
    /// 两颗按钮之间：竖排整列一个间距。
    static let spacing: CGFloat = NavigationButtonColumnLayout.spacing
}

extension View {
    /// 导航页圆形浮层按钮统一样式：与底部「结束」按钮同源的原生 `.glass` + `.controlSize(.large)`。
    func mapGlassCircleButton() -> some View {
        buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
    }
}

/// 回到当前位置：跟随 ↔ 全路段总览；手动拖开后点一下回到跟随。
struct NavigationLocateButton: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mode: NavigationCameraMachine.Mode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: mode.locateSymbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
                .animation(.standard(reduceMotion: reduceMotion), value: mode.locateSymbol)
                .frame(width: NavigationRoundButton.iconSize, height: NavigationRoundButton.iconSize)
        }
        .mapGlassCircleButton()
        .accessibilityLabel(language.navigationString("nav.camera.locate", "回到当前位置"))
        .accessibilityValue(mode.locateValue(in: language))
    }
}

/// 地图模式：一键在显示 / 隐藏之间切换，图标按当前档画（一张地图 / 一只计时表）。
struct NavigationMapModeButton: View {
    let mode: NavigationPanelMode
    let action: () -> Void

    @Environment(\.appLanguage) private var language

    var body: some View {
        Button(action: action) {
            Image(systemName: mode.symbolName)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: NavigationRoundButton.iconSize, height: NavigationRoundButton.iconSize)
        }
        .mapGlassCircleButton()
        .accessibilityLabel(language.string(
            "hiddenMap.mode.label", defaultValue: "地图显示方式", table: "HiddenMap"
        ))
        .accessibilityValue(mode.title(language: language))
        .accessibilityHint(language.string(
            "hiddenMap.mode.hint", defaultValue: "切换地图显示方式。", table: "HiddenMap"
        ))
    }
}

/// 导航底部原生 sheet 内容：收起 92（长胶囊紧凑高度）、展开 216，使用系统把手。
/// 三列读数常在；「换一条」和「结束」只在展开时出现。
struct NavigationPanelContent: View {
    let navigation: NavigationController
    /// 点按结束：先记下小结，再停止导航。到达终点由外层自动进入小结。
    let finish: () -> Void
    /// 收起 / 展开由外层 sheet 档位决定，用于控制按钮区的可点状态与无障碍可见性。
    let isExpanded: Bool
    /// 跟手展开进度（0 = 收起，1 = 展开），逐帧驱动按钮区纯渐显。
    var expandProgress: CGFloat? = nil
    /// 读数区自然高：量出来交给外层算档位（设计 §3.1 两档取较大者）。
    var onReadingsHeight: (CGFloat) -> Void = { _ in }
    /// 按钮区自然高：「换一条」+「结束」，展开时才有。
    var onActionsHeight: (CGFloat) -> Void = { _ in }
    /// 封顶之后读数区能滚的高度；nil 表示不用滚。
    var readingsHeightLimit: CGFloat?
    /// 通用液态聚拢与蓝色粒子波浪协调器：「换一条」保留原有毛玻璃外观并触发过场揭开新路线。
    var sweepCoordinator: LiquidGlassSweepCoordinator? = nil

    static let bottomInset: CGFloat = NavigationPanelLayout.bottomPadding
    static let topInset: CGFloat = NavigationPanelLayout.topPadding
    static let itemSpacing: CGFloat = NavigationPanelLayout.itemSpacing

    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    /// 读数区滚到底了没有：到底就不再提示「下面还有」。
    @State private var readingsAtBottom = false

    /// 辅助档起三列改三行：一列数字在超大字号下会挤成两个字一行。
    private var usesRows: Bool { typeSize.isAccessibilitySize }

    private var showsRefresh: Bool {
        NavigationPanelPolicy.showsRefresh(isExpanded: true, state: navigation.state)
    }

    private var actionsOpacity: CGFloat {
        let progress = expandProgress ?? (isExpanded ? 1 : 0)
        return NavigationPanelLayout.actionsOpacity(forProgress: progress)
    }

    /// 正常字号下常驻按钮容器，随面板底边自然掀出/遮住，避免松手才插入导致闪烁；
    /// 仅在超大字号封顶滚动且完全收起时移除，避免挤压读数滚动区。
    private var mountsActions: Bool {
        readingsHeightLimit == nil || isExpanded || actionsOpacity > 0.001
    }

    var body: some View {
        // 用柔性容器承接 sheet 当前实际高度，再把内容顶对齐叠放上去：
        // 避免常驻的 actions 把内容撑高到 206pt 超过 92pt 收起档，导致 UIHostingController 垂直居中把三列指标顶出上沿。
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                VStack(spacing: Self.itemSpacing) {
                    readings

                    if mountsActions {
                        actions
                            .opacity(actionsOpacity)
                            .allowsHitTesting(isExpanded)
                            .accessibilityHidden(!isExpanded)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, Self.topInset)
                .padding(.bottom, Self.bottomInset)
            }
            // 与运动设置弹窗一致：忽略底部安全区，让「结束」按钮距浮动玻璃底边保持精确 20pt。
            .ignoresSafeArea(.container, edges: .bottom)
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
            EndWorkoutButton(action: finish)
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
                title: language.navigationString("nav.panel.arrival", "到达时刻"),
                value: NavigationPanelMetrics.arrivalText(now: now, remainingSeconds: remainingSeconds, language: language, locale: locale),
                accessibility: NavigationPanelMetrics.arrivalLabel(now: now, remainingSeconds: remainingSeconds, language: language, locale: locale)
            )
            row(
                title: language.navigationString("nav.panel.minutes", "分钟"),
                value: NavigationPanelMetrics.remainingMinutes(seconds: remainingSeconds).formatted(.number.grouping(.never).locale(locale)),
                accessibility: NavigationPanelMetrics.minutesLabel(seconds: remainingSeconds, language: language)
            )
            row(
                title: language.navigationString("nav.panel.kilometers", "公里"),
                value: NavigationPanelMetrics.kilometersText(meters: remainingMeters, language: language, locale: locale),
                accessibility: NavigationPanelMetrics.kilometersLabel(meters: remainingMeters, language: language, locale: locale)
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
                value: NavigationPanelMetrics.arrivalText(now: now, remainingSeconds: remainingSeconds, language: language, locale: locale),
                title: language.navigationString("nav.panel.arrival", "到达时刻"),
                accessibility: NavigationPanelMetrics.arrivalLabel(now: now, remainingSeconds: remainingSeconds, language: language, locale: locale)
            )
            stat(
                value: NavigationPanelMetrics.remainingMinutes(seconds: remainingSeconds).formatted(.number.grouping(.never).locale(locale)),
                title: language.navigationString("nav.panel.minutes", "分钟"),
                accessibility: NavigationPanelMetrics.minutesLabel(seconds: remainingSeconds, language: language)
            )
            stat(
                value: NavigationPanelMetrics.kilometersText(meters: remainingMeters, language: language, locale: locale),
                title: language.navigationString("nav.panel.kilometers", "公里"),
                accessibility: NavigationPanelMetrics.kilometersLabel(meters: remainingMeters, language: language, locale: locale)
            )
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// 展开后的一行：「换一条」；失败时下面一行小字（不弹 Alert）。
    @ViewBuilder
    private var refreshRow: some View {
        if showsRefresh || navigation.isRefreshingRoute || navigation.refreshMessage != nil {
            VStack(alignment: .leading, spacing: 6) {
                if showsRefresh || navigation.isRefreshingRoute {
                    let isSweepingRefresh = sweepCoordinator?.isActive(for: LiquidGlassSweepID.navigationRefresh) ?? false
                    LiquidGlassSweepButton(
                        coordinator: sweepCoordinator,
                        id: LiquidGlassSweepID.navigationRefresh,
                        prepareReveal: { navigation.isActive }
                    ) {
                        let outcome = await navigation.refreshRoute()
                        return (outcome == .replaced && navigation.isActive) ? .reveal : .release
                    } label: {
                        HStack(spacing: 6) {
                            if navigation.isRefreshingRoute && !isSweepingRefresh {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(language.navigationString("nav.refresh.action", "换一条"))
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .disabled(navigation.isRefreshingRoute)
                    .accessibilityHint(language.navigationString("nav.refresh.hint", "换一条新路线，起点在 \(Int(NavigationGeometry.maximumStartDistance)) 米内"))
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
        VStack(alignment: .center, spacing: 2) {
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
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }
}

/// 地图模式：显示地图 / 隐藏地图。图标跟着当前档换（一张地图 / 一只计时表）。
enum NavigationPanelMode: CaseIterable, Identifiable {
    case showsMap, hidesMap

    var id: Self { self }

    func title(language: AppLanguage) -> String {
        switch self {
        case .showsMap:
            language.string("hiddenMap.mode.shown", defaultValue: "显示地图", table: "HiddenMap")
        case .hidesMap:
            language.string("hiddenMap.mode.hidden", defaultValue: "隐藏地图", table: "HiddenMap")
        }
    }

    /// 按钮图标画「现在是哪一档」：显示地图一张地图，隐藏地图一只计时表。
    var symbolName: String {
        self == .showsMap ? "map" : "timer"
    }

    /// 点一下切到另一档。
    var toggled: NavigationPanelMode {
        self == .showsMap ? .hidesMap : .showsMap
    }
}

private struct EndWorkoutButton: View {
    @Environment(\.appLanguage) private var language
    let action: () -> Void
    @State private var hasFinished = false

    var body: some View {
        Button {
            guard !hasFinished else { return }
            hasFinished = true
            action()
        } label: {
            Text(language.navigationString("nav.end", "结束"))
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .tint(Color.danger)
        .controlSize(.large)
    }
}
