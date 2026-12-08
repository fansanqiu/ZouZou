import CoreGraphics

/// 导航底部面板的两个档位（设计 v4：收起 140、展开 250，用系统把手）。
/// 超大字号下档位跟着内容长的那套在 3.1，另一次提交。
enum NavigationPanelLayout {
    /// 收起档：只露三列读数。
    static let collapsedHeight: CGFloat = 140
    /// 展开档：多出「换一条」和「结束」。
    static let expandedHeight: CGFloat = 250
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

    /// 竖列底边距地图底的距离：最下一颗下边缘离面板上沿 `gap`，面板一动就跟着动。
    /// 面板上沿未知（sheet 还没上屏）时按收起档算；地图高度还没量到时同样按收起档。
    /// 竖列顶边不低于「安全区顶 + 指南针 + gap」：面板拉到最高时到线即钉住，不隐藏。
    static func bottomInset(panelTop: CGFloat?, mapHeight: CGFloat, safeTop: CGFloat) -> CGFloat {
        let abovePanel = mapHeight > 0
            ? mapHeight - (panelTop ?? (mapHeight - NavigationPanelLayout.collapsedHeight)) + gap
            : NavigationPanelLayout.collapsedHeight + gap
        guard mapHeight > 0 else { return abovePanel }
        let pinned = mapHeight - columnHeight - (safeTop + RecenterOverlayLayout.compassSize + gap)
        return min(abovePanel, max(gap, pinned))
    }
}
