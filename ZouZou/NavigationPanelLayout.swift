import CoreGraphics

/// 导航底部面板的两个档位（设计 v4：收起 140、展开 250，用系统把手）。
/// 超大字号下档位跟着内容长的那套在 3.1，另一次提交。
///
/// 这两个数是交给系统的**内容高**：系统会再把底部 Home 指示条那条安全区（34）加进来，
/// 所以屏幕上量到的是 174 / 284。规格里「含安全区」的那两个数就是 174 和 284，
/// 需要屏幕上真高时用 `visibleHeight(_:bottomSafeArea:)`，别拿这两个常数当高度用。
enum NavigationPanelLayout {
    /// 收起档：只露三列读数。
    static let collapsedHeight: CGFloat = 140
    /// 展开档：多出「换一条」和「结束」。
    static let expandedHeight: CGFloat = 250

    /// 屏幕上真正占的高度：系统给的 `.height` 档位不含底部安全区。
    static func visibleHeight(_ contentHeight: CGFloat, bottomSafeArea: CGFloat) -> CGFloat {
        contentHeight + bottomSafeArea
    }
}

/// 导航页右侧三颗按钮（回到当前位置 / 地图模式 / 音量）的尺子。
/// 四个数照抄首页那颗（`RecenterOverlayLayout`），全 App 的圆扣子只有一种尺寸和一条右缘线。
enum NavigationButtonColumnLayout {
    /// 与首页那颗同一尺寸。
    static let size: CGFloat = RecenterOverlayLayout.buttonSize
    /// 同一根右缘线。
    static let trailing: CGFloat = RecenterOverlayLayout.trailing
    /// 最下那颗到面板上沿，和首页「按钮到面板」同一个数。
    static let gap: CGFloat = RecenterOverlayLayout.gap
    /// 两颗之间：竖排整列一眼是一个组。
    static let spacing: CGFloat = 12
    /// 三颗竖排的总高（44 × 3 + 12 × 2 = 156）。
    static var columnHeight: CGFloat { size * 3 + spacing * 2 }

    /// 竖列底边距地图底的距离：最下一颗下边缘离面板上沿**永远**是 `gap`，面板一动就跟着动。
    /// 面板上沿未知（sheet 还没上屏）时按收起档的可见高度算，兜底不低那一截，第一帧不闪。
    ///
    /// 可见间距不压缩：面板最高到屏高 45%（3.1 的封顶），874 高时按钮列顶 412、离指南针底 118，
    /// 667 高时 205、离 103，两档都够。所以这里不做「顶到指南针就收窄」的裁剪——
    /// 那会把可见的 20 悄悄压成 15、12，看着像没对齐。
    static func bottomInset(panelTop: CGFloat?, mapHeight: CGFloat, bottomSafeArea: CGFloat) -> CGFloat {
        let collapsedVisible = NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea
        )
        guard mapHeight > 0 else { return collapsedVisible + gap }
        let top = panelTop ?? (mapHeight - collapsedVisible)
        // 面板上沿被量到地图底以下（切页第一帧）时，`gap` 兜住，按钮不出屏。
        return max(gap, mapHeight - top + gap)
    }
}
