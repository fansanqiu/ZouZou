import SwiftUI

/// 高度会重新测量，当前档位仍按收起或展开保留。
struct NavigationPanelDetents: Equatable {
    enum Selection: Equatable {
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
    /// 稳定的本地档位绑定：直接交给 `.presentationDetents(_:selection:)`，
    /// 避免导航刷新重算 `body` 时重建动态 `Binding` 把旧展开档写回 `UISheetPresentationController` 打断下拉收起。
    @State private var selectedDetent: PresentationDetent

    init(
        presentation: NavigationPanelPresentation,
        geometry: PanelGeometry,
        includesTurnCard: Bool,
        navigation: NavigationController,
        reminder: HiddenMapReminderCoordinator,
        reminderDurationSeconds: TimeInterval,
        finish: @escaping () -> Void,
        sweepCoordinator: LiquidGlassSweepCoordinator
    ) {
        self.presentation = presentation
        self.geometry = geometry
        self.includesTurnCard = includesTurnCard
        self.navigation = navigation
        self.reminder = reminder
        self.reminderDurationSeconds = reminderDurationSeconds
        self.finish = finish
        self.sweepCoordinator = sweepCoordinator
        let initialDetents = presentation.detents(in: geometry, includesTurnCard: includesTurnCard)
        self._selectedDetent = State(initialValue: .height(initialDetents.height(for: presentation.selection)))
    }

    private var detents: NavigationPanelDetents {
        presentation.detents(in: geometry, includesTurnCard: includesTurnCard)
    }

    var body: some View {
        let currentDetents = detents
        let isExpanded = presentation.selection == .expanded
        let cardBottom = presentation.cardLimit(in: geometry, includesTurnCard: includesTurnCard)
        NavigationPanelTrackedContent(
            geometry: geometry,
            isExpanded: isExpanded,
            cardBottom: cardBottom,
            navigation: navigation,
            finish: finish,
            sweepCoordinator: sweepCoordinator
        )
        .presentationDetents(currentDetents.available, selection: $selectedDetent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .interactiveDismissDisabled(true)
        .onChange(of: selectedDetent) { _, newDetent in
            let mapped = currentDetents.selection(for: newDetent, keeping: presentation.selection)
            if presentation.selection != mapped {
                presentation.selection = mapped
            }
        }
        .onChange(of: presentation.selection) { _, newSelection in
            let target = PresentationDetent.height(currentDetents.height(for: newSelection))
            if selectedDetent != target {
                selectedDetent = target
            }
        }
        .onChange(of: currentDetents) { _, newDetents in
            let target = PresentationDetent.height(newDetents.height(for: presentation.selection))
            if selectedDetent != target {
                selectedDetent = target
            }
        }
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

/// 隔离面板顶边上报的子视图：只把 presentation layer 的实时顶边写给 `geometry`（供地图按钮列跟随与过场揭幕），
/// 不订阅 `navigationPanelTopWindow`，避免拖动期间触发 sheet 内部或外层 `.presentationDetents` 重算。
private struct NavigationPanelTrackedContent: View {
    let geometry: PanelGeometry
    let isExpanded: Bool
    let cardBottom: CGFloat?
    let navigation: NavigationController
    let finish: () -> Void
    let sweepCoordinator: LiquidGlassSweepCoordinator

    var body: some View {
        NavigationPanelContent(
            navigation: navigation,
            finish: finish,
            isExpanded: isExpanded,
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
            },
            onSettledChange: { settled in
                geometry.navigationPanelSettled = settled
            }
        ))
    }
}
