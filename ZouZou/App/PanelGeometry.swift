import SwiftUI
import UIKit

/// 面板、地图与屏幕的几何：量到的数从这里进，面板高度、遮挡底边从这里出。
///
/// 这些数原来是 `ContentView` 的十几个 `@State`：视图自己量、自己算。
/// 搬出来以后视图只负责在 `onGeometryChange` / reporter 里把值写进来，其余都在这里算。
@MainActor
@Observable
final class PanelGeometry {
    // MARK: - 量进来的原始值

    /// 选点面板的布局高（不含底部 Home 指示条）。
    var sheetHeight: CGFloat = 0
    /// 地图视图的布局高。
    var mapHeight: CGFloat = 0
    /// 根视图高度：窗口高度取不到时的兜底。
    var windowHeight: CGFloat = 0
    /// 地图顶边在屏幕坐标里的位置。
    var mapTopGlobal: CGFloat = 0
    /// 屏幕顶部安全区高度（状态栏）：顶部渐隐遮罩 = 它 + 16。
    var topSafeInset: CGFloat = 0
    /// 屏幕底部安全区高度（Home 指示条）。
    var bottomSafeInset: CGFloat = 0
    /// 转向卡下沿（地图坐标系）。
    var navigationCardBottom: CGFloat = 0
    /// 导航面板读数区、按钮区量出来的自然高（设计 §3.1：两档取基准与内容高的较大者）。
    var readingsHeight: CGFloat = 0
    var actionsHeight: CGFloat = 0
    /// 导航面板顶边（屏幕坐标），由面板自己量。
    var navigationPanelTopGlobal: CGFloat = 0
    /// 拖动中每帧读到的面板顶边（窗口坐标）；读不到时退回 `navigationPanelTopGlobal`。
    var navigationPanelTopWindow: CGFloat?
    /// 面板呈现动画已停稳：过场在覆盖层底下等它，好让导航面板先就位再揭幕。
    var navigationPanelSettled = false

    // MARK: - 算出来的值

    /// 屏高（点）。设计写的是「面板封顶到屏幕四成半」，所以按屏幕算，
    /// 不按地图或根视图的高度——那两个都比屏矮一截（少了状态栏和指示条）。
    var screenHeight: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.bounds.height ?? windowHeight
    }

    /// 档位高：基准值与量出来的内容高取较大者，按屏高与转向卡封顶。
    func detentHeight(isExpanded: Bool, cardBottom: CGFloat?) -> CGFloat {
        NavigationPanelLayout.detentHeight(
            isExpanded: isExpanded,
            readingsHeight: readingsHeight,
            actionsHeight: actionsHeight,
            screenHeight: screenHeight,
            bottomSafeArea: bottomSafeInset,
            cardBottom: cardBottom
        )
    }

    /// 读数区能滚的高度：封顶之后剩下的那一截；没封顶就是 nil（不滚）。
    func readingsLimit(isExpanded: Bool, cardBottom: CGFloat?) -> CGFloat? {
        let detent = detentHeight(isExpanded: isExpanded, cardBottom: cardBottom)
        // 展开档内容忽略了底部安全区，实际可用高度是 detent + bottomSafeInset。
        let availableHeight = isExpanded
            ? NavigationPanelLayout.visibleHeight(detent, bottomSafeArea: bottomSafeInset)
            : detent
        let natural = NavigationPanelLayout.naturalHeight(
            isExpanded: isExpanded, readingsHeight: readingsHeight, actionsHeight: actionsHeight
        )
        guard readingsHeight > 0, natural > availableHeight + 0.5 else { return nil }
        return NavigationPanelLayout.readingsScrollHeight(
            detent: availableHeight, isExpanded: isExpanded, actionsHeight: actionsHeight
        )
    }

    /// 面板在地图里挡住的高度，按档位算。
    func obscuredBottom(detentHeight: CGFloat, navigationActive: Bool) -> CGFloat {
        guard navigationActive else { return 0 }
        return NavigationPanelLayout.obscuredBottom(
            detentHeight: detentHeight,
            bottomSafeArea: bottomSafeInset,
            screenHeight: screenHeight,
            mapTop: mapTopGlobal,
            mapHeight: mapHeight
        )
    }

    /// 导航面板卡片顶边在「map」坐标系里的位置。拖动中读窗口里的 presentation 位置，
    /// `onGeometryChange` 当兜底。
    func navigationPanelTop(navigationActive: Bool) -> CGFloat? {
        guard navigationActive, mapHeight > 0 else { return nil }
        let top = navigationPanelTopWindow ?? navigationPanelTopGlobal
        guard top > 0 else { return nil }
        return top - mapTopGlobal
    }

    /// 导航右侧竖列底边距地图底的距离：最下一颗离面板上沿永远 `gap`，面板一动就跟着走。
    func buttonColumnBottom(navigationActive: Bool) -> CGFloat {
        NavigationButtonColumnLayout.bottomInset(
            panelTop: navigationPanelTop(navigationActive: navigationActive),
            mapHeight: mapHeight,
            bottomSafeArea: bottomSafeInset
        )
    }

    // MARK: - 写回

    /// 量出来的高写回档位：变化超过 1 点才写，且不带隐式动画——
    /// 否则「写回档位 → 布局变 → 又量出新高」会自己抖。
    func store(readingsHeight height: CGFloat) {
        guard abs(height - readingsHeight) > 1 else { return }
        writeWithoutAnimation { readingsHeight = height }
    }

    func store(actionsHeight height: CGFloat) {
        guard abs(height - actionsHeight) > 1 else { return }
        writeWithoutAnimation { actionsHeight = height }
    }

    private func writeWithoutAnimation(_ perform: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, perform)
    }
}
