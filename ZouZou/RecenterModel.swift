import UIKit

/// 浮在地图上的「回到原位」：贴面板右上角外侧，不参与面板布局。
enum RecenterOverlayLayout {
    /// 44 见方，与 #65 的按钮一致。
    static let buttonSize: CGFloat = 44
    /// 与面板顶边的间隙。12-08 三球：和右边距取同一个数，两个数相等才算过。
    static let gap: CGFloat = 20
    /// 距屏幕右缘：面板内容列原来是 16，12-08 三球加 4 点，和 `gap` 相等；宽屏下就是地图右缘。
    static let trailing: CGFloat = 20
    /// 指南针的最小占位；MapKit 给的实际尺寸更窄，按 44 算不会压到它。
    static let compassSize: CGFloat = 44

    static var compassBottom: CGFloat { PlannerMapViewport.locationTop + compassSize }

    /// 按钮上边缘距地图顶的偏移。紧凑布局贴在面板顶边上方 `gap`；宽屏没有浮起的面板，改排在指南针下方。
    ///
    /// 12-09 三球：拖动时按钮一抖一抖。根子是这里原来有一道「压到指南针就钉住」的钳位：
    /// 面板拖过那条线的瞬间按钮从跟手变成不动，跨过去又追上，位移断了就是抖。
    /// 现在不再钉按钮，按钮一直跟面板；只留安全区顶这一道，让它不出屏。
    /// 撞到指南针时由指南针让位（见 `compassYields`），不回头压按钮。
    static func topInset(panelTop: CGFloat?, safeTop: CGFloat, wideLayout: Bool) -> CGFloat {
        if wideLayout { return compassBottom + PlannerMapViewport.controlGap }
        let floor = safeTop
        guard let panelTop else { return safeTop + compassBottom + gap }
        return max(panelTop - gap - buttonSize, floor)
    }

    /// 按钮在承载层里的原点：贴右缘 `trailing`，上边缘落在 `topInset`。
    /// 布局放置与面板 reporter 直写共用这一个算法，两条路不会各算一套而对不上。
    static func origin(containerWidth: CGFloat, topInset: CGFloat) -> CGPoint {
        CGPoint(x: containerWidth - trailing - buttonSize, y: topInset)
    }

    /// 指南针让位：按钮顶到指南针这一格时，指南针不画，按钮照旧跟着面板走。
    static func compassYields(recenterTop: CGFloat, safeTop: CGFloat) -> Bool {
        recenterTop < safeTop + compassBottom + PlannerMapViewport.controlGap
    }
}

/// 「回到原位」一轮点击里这一次该做什么：先摆正位置，再回默认比例尺，各管一次；都不偏时按钮隐藏。
struct RecenterNeed: Equatable {
    var positionOff: Bool
    var scaleOff: Bool
}

enum RecenterStep: Equatable {
    case recenter, resetScale, none, hidden

    /// `tap` 是本轮第几次点击，从 1 起；一轮最多两次，第三次重新开始。手动拖动或缩放地图、按钮隐藏也会重新计数。
    static func next(positionOff: Bool, scaleOff: Bool, tap: Int) -> RecenterStep {
        guard positionOff || scaleOff else { return .hidden }
        if (max(1, tap) - 1) % 2 == 0 { return positionOff ? .recenter : .resetScale }
        return scaleOff ? .resetScale : .none
    }
}
