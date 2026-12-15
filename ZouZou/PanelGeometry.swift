import SwiftUI
import UIKit

/// 面板、地图与屏幕的几何：量到的数从这里进，面板高度、遮挡底边、浮层按钮位置从这里出。
///
/// 这些数原来是 `ContentView` 的十几个 `@State`：视图自己量、自己算、自己写按钮 frame。
/// 搬出来以后视图只负责在 `onGeometryChange` / reporter 里把值写进来，其余都在这里算。
@MainActor
@Observable
final class PanelGeometry {
    // MARK: - 量进来的原始值

    /// 选点 / 运动设置面板的布局高（不含底部 Home 指示条）。
    var sheetHeight: CGFloat = 0
    /// 地图视图的布局高。
    var mapHeight: CGFloat = 0
    /// 根视图高度：窗口高度取不到时的兜底。
    var windowHeight: CGFloat = 0
    /// 地图顶边在屏幕坐标里的位置。
    var mapTopGlobal: CGFloat = 0
    /// 面板卡片露在屏幕上的顶边（屏幕坐标）。由面板自己量，比推 `sheetHeight` 准。
    var panelTopGlobal: CGFloat = 0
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
    /// 地图报上来的可视区域（含硬件安全区与是否宽屏）。
    var viewport: PlannerMapViewport?

    /// 面板 reporter 每 tick 直接把按钮 hosting view 的 frame 写到这里，不经过 @State 中转。
    let recenterPlacement = RecenterButtonPlacement()

    // MARK: - 算出来的值

    /// 屏高（点）。设计写的是「面板封顶到屏幕四成半」，所以按屏幕算，
    /// 不按地图或根视图的高度——那两个都比屏矮一截（少了状态栏和指示条）。
    var screenHeight: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.bounds.height ?? windowHeight
    }

    /// 面板挡在地图里的高度：面板自己的布局高不含底部硬件安全区。
    func sheetOcclusion(isSheetPresented: Bool) -> CGFloat {
        isSheetPresented ? sheetHeight + (viewport?.safeArea.bottom ?? 0) : 0
    }

    /// 面板上沿之外还有没有地方放「回到当前位置」这颗按钮。
    func locationButtonAvailable(isSheetPresented: Bool, isWideLayout: Bool, insidePanel: Bool) -> Bool {
        guard let viewport else { return false }
        if isWideLayout { return true }
        guard sheetHeight > 0 else { return false }
        // 面板顶量到之后按钮才有可算的落点。两者在同一次布局里写回，所以按钮不会因此晚出现，
        // 只是把「位置未知」这个状态从存在变成不存在。
        guard panelTopGlobal > 0 else { return false }
        // 小屏运动设置退到 .large 时地图上放不下，按钮改在面板里，这里跟着放行。
        return insidePanel || viewport.hasRoomForLocationButton(
            sheetHeight: sheetOcclusion(isSheetPresented: isSheetPresented)
        )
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
        let natural = NavigationPanelLayout.naturalHeight(
            isExpanded: isExpanded, readingsHeight: readingsHeight, actionsHeight: actionsHeight
        )
        guard readingsHeight > 0, natural > detent + 0.5 else { return nil }
        return NavigationPanelLayout.readingsScrollHeight(
            detent: detent, isExpanded: isExpanded, actionsHeight: actionsHeight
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

    /// 底部面板卡片露在屏幕上那条边在「map」坐标系里的位置：浮层按钮贴它上方 `gap`。
    /// 只给「地图让指南针」算重叠用，量到的布局值就够，不需要每帧 presentation 值——
    /// 按钮本身的定位在 `placeRecenterButton` 里每 tick 直写。
    func plannerPanelTop(isSheetPresented: Bool, isWideLayout: Bool) -> CGFloat? {
        guard !isWideLayout, isSheetPresented, sheetHeight > 0 else { return nil }
        let top = panelTopGlobal
        guard top > 0 else { return nil }
        return top - mapTopGlobal
    }

    /// 浮层上边缘距地图顶的距离。按钮常在，压到指南针时钉在指南针下方，不再有隐藏一档。
    /// 这个数从地图顶起算，用来给「地图让指南针」刷 Compass 的位置；按钮本身由
    /// `placeRecenterButton` 每 tick 直写 frame，不经这里的布局。
    func recenterOverlayTop(isSheetPresented: Bool, isWideLayout: Bool) -> CGFloat {
        RecenterOverlayLayout.topInset(
            panelTop: plannerPanelTop(isSheetPresented: isSheetPresented, isWideLayout: isWideLayout),
            safeTop: viewport?.safeArea.top ?? 0,
            wideLayout: isWideLayout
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

    /// 面板 reporter 同一 tick 里读面板 presentation top（窗口坐标）后调用：把按钮的 hosting
    /// view 的 frame 写到地图坐标系的同一位置，读和写同频、不经 @State。
    /// 这就修了 120Hz 真机上按钮一读一写慢半拍追面板的抖（模拟器 19fps 看不出来）。
    func placeRecenterButton(panelTopWindow: CGFloat, isSheetPresented: Bool, isWideLayout: Bool) {
        guard !isWideLayout, isSheetPresented,
              let container = recenterPlacement.container, let host = recenterPlacement.host,
              mapTopGlobal > 0 else { return }
        let inset = RecenterOverlayLayout.topInset(
            panelTop: panelTopWindow - mapTopGlobal,
            safeTop: viewport?.safeArea.top ?? 0,
            wideLayout: isWideLayout
        )
        let size = RecenterOverlayLayout.buttonSize
        // hosting view 的 container 铺满地图，frame 就是地图坐标；按钮贴地图右上角外侧。
        // 宽度为 0 是「这层还没排过版」，等下次再放，不要折到左边去。
        let width = container.bounds.width
        guard width > 0 else { return }
        let origin = RecenterOverlayLayout.origin(containerWidth: width, topInset: inset)
        guard host.frame.origin != origin else { return }
        host.frame = CGRect(origin: origin, size: CGSize(width: size, height: size))
    }

    private func writeWithoutAnimation(_ perform: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, perform)
    }
}
