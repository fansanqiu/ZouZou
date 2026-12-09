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

    /// 面板在地图里挡住的高度，按档位算，不读面板此刻的位置。
    /// 面板进场、拖动时位置每帧都在变，拿它去改地图边距，跟随模式每帧重新居中一次，看着就是地图在抖。
    /// 档位高度只在换档或内容高度变时才变，边距一次到位。
    /// 地图底边可能比屏幕底高一截（状态栏、指示条那种），所以按屏幕位置换算到地图里。
    static func obscuredBottom(
        detentHeight: CGFloat,
        bottomSafeArea: CGFloat,
        screenHeight: CGFloat,
        mapTop: CGFloat,
        mapHeight: CGFloat
    ) -> CGFloat {
        let visible = visibleHeight(detentHeight, bottomSafeArea: bottomSafeArea)
        guard mapHeight > 0, screenHeight > 0 else { return visible }
        let panelTopOnScreen = screenHeight - visible
        return max(0, min(mapHeight, mapHeight - (panelTopOnScreen - mapTop)))
    }

    // MARK: - 超大字号那一套（设计 §3.1）

    /// 内容内边距，与面板里的实际 padding 同一个数。
    static let topPadding: CGFloat = 10
    static let bottomPadding: CGFloat = 12
    static let itemSpacing: CGFloat = 12
    /// 面板最高不超过屏高四成半。
    static let maxHeightFraction: CGFloat = 0.45
    /// 转向卡在场时，面板上沿离它至少留这么多——宁可读数区滚，也不盖住正在走的那一步。
    static let cardClearance: CGFloat = 12

    /// 内容自然高：内边距 + 读数 +（展开时）按钮区。
    /// 量不到读数（第一帧）就用基准值，别让档位先缩一下再长。
    static func naturalHeight(isExpanded: Bool, readingsHeight: CGFloat, actionsHeight: CGFloat) -> CGFloat {
        let baseline = isExpanded ? expandedHeight : collapsedHeight
        guard readingsHeight > 0 else { return baseline }
        let content = topPadding + readingsHeight + bottomPadding
        guard isExpanded, actionsHeight > 0 else { return content }
        return content + itemSpacing + actionsHeight
    }

    /// 面板最高能到哪（返回的是内容高，屏幕上还要加安全区）：
    /// 屏幕上不超过屏高四成半，且不压住转向卡。转向卡位置未知时只按四成半。
    ///
    /// 量的是屏幕上看得见的高度——设计那句「874 高就是 393」说的是看得见的那块，
    /// 系统给档位加的那条 Home 指示条也要算在里面，不然屏幕上会到 427（四成九）。
    static func maxHeight(
        screenHeight: CGFloat,
        bottomSafeArea: CGFloat = 0,
        cardBottom: CGFloat? = nil
    ) -> CGFloat {
        guard screenHeight > 0 else { return .greatestFiniteMagnitude }
        var cap = screenHeight * maxHeightFraction
        if let cardBottom, cardBottom > 0 {
            cap = min(cap, screenHeight - cardBottom - cardClearance)
        }
        return max(collapsedHeight, cap - bottomSafeArea)
    }

    /// 档位高：基准值和量出来的内容高取较大者，再按上限封顶，取整到点。
    static func detentHeight(
        isExpanded: Bool,
        readingsHeight: CGFloat,
        actionsHeight: CGFloat,
        screenHeight: CGFloat,
        bottomSafeArea: CGFloat = 0,
        cardBottom: CGFloat? = nil
    ) -> CGFloat {
        let baseline = isExpanded ? expandedHeight : collapsedHeight
        let natural = naturalHeight(
            isExpanded: isExpanded, readingsHeight: readingsHeight, actionsHeight: actionsHeight
        )
        let wanted = max(baseline, natural)
        return min(
            wanted,
            maxHeight(screenHeight: screenHeight, bottomSafeArea: bottomSafeArea, cardBottom: cardBottom)
        ).rounded()
    }

    /// 封顶之后读数区能滚多高：档位扣掉内边距和（展开时的）按钮区。
    static func readingsScrollHeight(detent: CGFloat, isExpanded: Bool, actionsHeight: CGFloat) -> CGFloat {
        var height = detent - topPadding - bottomPadding
        if isExpanded, actionsHeight > 0 { height -= itemSpacing + actionsHeight }
        return max(0, height)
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
