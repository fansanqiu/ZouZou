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
        // 地图取景用稳定的档位高度，按钮仍跟每帧量到的面板上沿移动。
        let detents = detents(in: geometry, includesTurnCard: includesTurnCard)
        return geometry.obscuredBottom(detentHeight: detents.height(for: selection), navigationActive: true)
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
        NavigationPanelContent(
            navigation: navigation,
            finish: finish,
            isExpanded: isExpanded,
            onReadingsHeight: { geometry.store(readingsHeight: $0) },
            onActionsHeight: { geometry.store(actionsHeight: $0) },
            readingsHeightLimit: geometry.readingsLimit(
                isExpanded: isExpanded,
                cardBottom: presentation.cardLimit(in: geometry, includesTurnCard: includesTurnCard)
            ),
            sweepCoordinator: sweepCoordinator
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
            geometry.navigationPanelTopGlobal = $0
        }
        // 拖动中 SwiftUI 的布局停住，只有 presentation layer 每帧给出实际位置。
        .background(SheetTopReporter(
            onChange: { geometry.navigationPanelTopWindow = $0 },
            onSettledChange: { geometry.navigationPanelSettled = $0 }
        ))
        .presentationDetents(detents.available, selection: detentSelection)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .interactiveDismissDisabled(true)
        // 权限说明由最上面的 sheet 弹出，避免和已经显示的面板争用 UIKit 的呈现层级。
        .alert(HiddenMapPermission.title, isPresented: $presentation.showsReminderPermission) {
            Button(HiddenMapPermission.startTitle, action: startReminder)
            Button(HiddenMapPermission.skipTitle, role: .cancel, action: reminder.skipExplaining)
        } message: {
            Text(HiddenMapPermission.message)
        }
    }

    private func startReminder() {
        let delay = HiddenMapReminderPlan.delaySeconds(
            durationSeconds: reminderDurationSeconds, elapsed: navigation.elapsedTime()
        )
        let content = HiddenMapReminderPlan.content(durationSeconds: reminderDurationSeconds)
        Task { await reminder.startAfterExplaining(delaySeconds: delay, content: content) }
    }
}
