import SwiftUI

/// 高度会重新测量，当前档位仍按收起或展开保留。
struct NavigationPanelDetents {
    enum Selection {
        case collapsed, expanded
    }

    let collapsedHeight: CGFloat
    let expandedHeight: CGFloat

    var available: Set<PresentationDetent> { [.height(collapsedHeight), .height(expandedHeight)] }

    func height(for selection: Selection) -> CGFloat {
        selection == .expanded ? expandedHeight : collapsedHeight
    }

    func selection(for detent: PresentationDetent, keeping selection: Selection) -> Selection {
        // 档位封顶到同一高度，或系统回报了旧高度时，保留原来的选择。
        guard collapsedHeight != expandedHeight else { return selection }
        switch detent {
        case .height(collapsedHeight): return .collapsed
        case .height(expandedHeight): return .expanded
        default: return selection
        }
    }
}

@MainActor
@Observable
final class NavigationPanelPresentation {
    fileprivate var selection: NavigationPanelDetents.Selection = .collapsed
    var showsReminderPermission = false

    func collapse() {
        selection = .collapsed
    }

    func obscuredBottom(in geometry: PanelGeometry, includesTurnCard: Bool, navigationActive: Bool) -> CGFloat {
        guard navigationActive else { return 0 }
        // 地图取景和边距固定按收起档高度计算，展开/收起底部 sheet 时不移动地图位置；
        // 右侧按钮列仍按每帧量到的面板上沿跟随移动。
        let detents = detents(in: geometry, includesTurnCard: includesTurnCard)
        return geometry.obscuredBottom(detentHeight: detents.collapsedHeight, navigationActive: true)
    }

    fileprivate func detents(in geometry: PanelGeometry, includesTurnCard: Bool) -> NavigationPanelDetents {
        let cardBottom = cardLimit(in: geometry, includesTurnCard: includesTurnCard)
        return NavigationPanelDetents(
            collapsedHeight: geometry.detentHeight(isExpanded: false, cardBottom: cardBottom),
            expandedHeight: geometry.detentHeight(isExpanded: true, cardBottom: cardBottom)
        )
    }

    fileprivate func cardLimit(in geometry: PanelGeometry, includesTurnCard: Bool) -> CGFloat? {
        guard includesTurnCard, geometry.navigationCardBottom > 0 else { return nil }
        return geometry.navigationCardBottom
    }
}

struct NavigationPanelSheet: View {
    @Bindable var presentation: NavigationPanelPresentation
    let geometry: PanelGeometry
    let includesTurnCard: Bool
    let navigation: NavigationController
    let reminder: HiddenMapReminderCoordinator
    let reminderDurationSeconds: TimeInterval
    let finish: () -> Void
    let sweepCoordinator: LiquidGlassSweepCoordinator

    @Environment(\.appLanguage) private var language

    private var detents: NavigationPanelDetents {
        presentation.detents(in: geometry, includesTurnCard: includesTurnCard)
    }

    private var detentSelection: Binding<PresentationDetent> {
        Binding(
            get: { .height(detents.height(for: presentation.selection)) },
            set: { presentation.selection = detents.selection(for: $0, keeping: presentation.selection) }
        )
    }

    var body: some View {
        let isExpanded = presentation.selection == .expanded
        let cardBottom = presentation.cardLimit(in: geometry, includesTurnCard: includesTurnCard)
        // 把逐帧读取 `navigationPanelTopWindow` 的逻辑隔离到子视图里：
        // 避免拖动/松手收起期间 `NavigationPanelSheet.body` 逐帧重算并把旧的展开档重新写回
        // `UISheetPresentationController`，导致下拉触发收起时偶发弹跳回展开档。
        NavigationPanelTrackedContent(
            geometry: geometry,
            detents: detents,
            selection: presentation.selection,
            isExpanded: isExpanded,
            cardBottom: cardBottom,
            navigation: navigation,
            finish: finish,
            sweepCoordinator: sweepCoordinator
        )
        .presentationDetents(detents.available, selection: detentSelection)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .interactiveDismissDisabled(true)
        // 权限说明由最上面的 sheet 弹出，避免和已经显示的面板争用 UIKit 的呈现层级。
        .alert(
            language.string("hiddenMap.permission.title", defaultValue: "到点提醒需要通知权限", table: "HiddenMap"),
            isPresented: $presentation.showsReminderPermission
        ) {
            Button(
                language.string("hiddenMap.permission.start", defaultValue: "开始", table: "HiddenMap"),
                action: startReminder
            )
            Button(
                language.string("hiddenMap.permission.skip", defaultValue: "先不用", table: "HiddenMap"),
                role: .cancel,
                action: reminder.skipExplaining
            )
        } message: {
            Text(language.string(
                "hiddenMap.permission.message", defaultValue: "到点会提醒你往回走，锁屏也能收到。", table: "HiddenMap"
            ))
        }
    }

    private func startReminder() {
        let delay = HiddenMapReminderPlan.delaySeconds(
            durationSeconds: reminderDurationSeconds, elapsed: navigation.elapsedTime()
        )
        let content = HiddenMapReminderPlan.content(durationSeconds: reminderDurationSeconds, language: language)
        Task { await reminder.startAfterExplaining(delaySeconds: delay, content: content) }
    }
}

/// 隔离逐帧面板顶边订阅的子视图：只驱动按钮区跟手透明度与档位校准，不触发外层 `.presentationDetents` 重算。
private struct NavigationPanelTrackedContent: View {
    let geometry: PanelGeometry
    let detents: NavigationPanelDetents
    let selection: NavigationPanelDetents.Selection
    let isExpanded: Bool
    let cardBottom: CGFloat?
    let navigation: NavigationController
    let finish: () -> Void
    let sweepCoordinator: LiquidGlassSweepCoordinator

    /// 停稳后记录两档在窗口里的真实顶边坐标，用于逐帧算跟手进度（自动兼容 iOS 26 100pt 阈值差异）。
    @State private var calibratedCollapsedTop: CGFloat?
    @State private var calibratedExpandedTop: CGFloat?

    private var fallbackCollapsedTop: CGFloat {
        geometry.screenHeight - NavigationPanelLayout.visibleHeight(
            detents.collapsedHeight, bottomSafeArea: geometry.bottomSafeInset
        )
    }

    private var fallbackExpandedTop: CGFloat {
        geometry.screenHeight - NavigationPanelLayout.visibleHeight(
            detents.expandedHeight, bottomSafeArea: geometry.bottomSafeInset
        )
    }

    private var liveExpandProgress: CGFloat {
        guard detents.expandedHeight > detents.collapsedHeight else { return isExpanded ? 1 : 0 }
        guard let top = geometry.navigationPanelTopWindow, top > 0, geometry.screenHeight > 0 else {
            return isExpanded ? 1 : 0
        }
        let collapsedTop = calibratedCollapsedTop ?? fallbackCollapsedTop
        let expandedTop = calibratedExpandedTop ?? fallbackExpandedTop
        return NavigationPanelLayout.expandProgress(
            panelTop: top,
            collapsedTop: collapsedTop,
            expandedTop: expandedTop
        )
    }

    var body: some View {
        NavigationPanelContent(
            navigation: navigation,
            finish: finish,
            isExpanded: isExpanded,
            expandProgress: liveExpandProgress,
            onReadingsHeight: { geometry.store(readingsHeight: $0) },
            onActionsHeight: { geometry.store(actionsHeight: $0) },
            readingsHeightLimit: geometry.readingsLimit(
                isExpanded: isExpanded,
                cardBottom: cardBottom
            ),
            sweepCoordinator: sweepCoordinator
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
            geometry.navigationPanelTopGlobal = $0
        }
        // 拖动中 SwiftUI 的布局停住，只有 presentation layer 每帧给出实际位置。
        .background(SheetTopReporter(
            onChange: { top in
                geometry.navigationPanelTopWindow = top
                calibrateIfSettled(top: top, settled: geometry.navigationPanelSettled)
            },
            onSettledChange: { settled in
                geometry.navigationPanelSettled = settled
                calibrateIfSettled(top: geometry.navigationPanelTopWindow, settled: settled)
            }
        ))
        .onChange(of: detents.collapsedHeight) { _, _ in calibratedCollapsedTop = nil }
        .onChange(of: detents.expandedHeight) { _, _ in calibratedExpandedTop = nil }
        .onChange(of: geometry.screenHeight) { _, _ in
            calibratedCollapsedTop = nil
            calibratedExpandedTop = nil
        }
    }

    private func calibrateIfSettled(top: CGFloat?, settled: Bool) {
        guard settled, let top, top > 0 else { return }
        switch selection {
        case .collapsed:
            if let expandedTop = calibratedExpandedTop, top <= expandedTop + 10 { return }
            calibratedCollapsedTop = top
        case .expanded:
            if let collapsedTop = calibratedCollapsedTop, top >= collapsedTop - 10 { return }
            calibratedExpandedTop = top
        }
    }
}
