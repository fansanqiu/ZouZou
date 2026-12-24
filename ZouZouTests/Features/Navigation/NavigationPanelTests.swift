import Foundation
import SwiftUI
import Testing
import UIKit
@testable import ZouZou

/// #56 导航底部面板：三列读数、收起/展开。
struct NavigationPanelTests {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: hour, minute: minute))!
    }

    // MARK: - 三列读数

    @Test func arrivalUsesRoundedRemainingMinutes() {
        // 18.6 分钟 → 19 分钟；16:55 + 19 分钟 = 17:14。
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: 18.6 * 60) == 19)
        #expect(NavigationPanelMetrics.arrivalText(
            now: time(16, 55), remainingSeconds: 18.6 * 60, calendar: calendar
        ) == "17:14")
    }

    @Test func arrivalCrossesMidnight() {
        #expect(NavigationPanelMetrics.arrivalText(
            now: time(23, 50), remainingSeconds: 19 * 60, calendar: calendar
        ) == "00:09")
    }

    @Test func remainingMinutesRoundToNearestMinute() {
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: 0) == 0)
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: 30) == 1)
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: 89) == 1)
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: 90) == 2)
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: 150) == 3)
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: -60) == 0)
    }

    @Test func kilometersKeepOneDecimal() {
        #expect(NavigationPanelMetrics.kilometersText(meters: 0) == "0.0")
        #expect(NavigationPanelMetrics.kilometersText(meters: 1_000) == "1.0")
        #expect(NavigationPanelMetrics.kilometersText(meters: 3_740) == "3.7")
        #expect(NavigationPanelMetrics.kilometersText(meters: 12_100) == "12.1")
        #expect(NavigationPanelMetrics.kilometersText(meters: -100) == "0.0")
    }

    @Test func spokenLabelsReadEachColumnOnItsOwn() {
        #expect(NavigationPanelMetrics.arrivalLabel(
            now: time(16, 55), remainingSeconds: 18.6 * 60, calendar: calendar
        ) == "预计 17:14 到达")
        #expect(NavigationPanelMetrics.minutesLabel(seconds: 18.6 * 60) == "19 分钟")
        #expect(NavigationPanelMetrics.kilometersLabel(meters: 3_740) == "3.7 公里")
    }

    @Test func spokenMetricsUseSelectedLanguageAndMetricUnits() {
        #expect(NavigationPanelMetrics.minutesLabel(seconds: 60, language: .english) == "1 minute")
        #expect(NavigationPanelMetrics.minutesLabel(seconds: 120, language: .english) == "2 minutes")
        #expect(NavigationPanelMetrics.kilometersLabel(meters: 3_740, language: .brazilianPortuguese) == "3,7 km")
    }

    @Test func remainingTimeFollowsRemainingDistanceShare() {
        #expect(NavigationPanelMetrics.remainingSeconds(
            routeDuration: 1_200, distanceRemaining: 500, routeDistance: 1_000
        ) == 600)
        #expect(NavigationPanelMetrics.remainingSeconds(
            routeDuration: 1_200, distanceRemaining: 0, routeDistance: 1_000
        ) == 0)
        // 剩余距离超过全程时按全程算，不放大。
        #expect(NavigationPanelMetrics.remainingSeconds(
            routeDuration: 1_200, distanceRemaining: 1_500, routeDistance: 1_000
        ) == 1_200)
        // 数据缺失时为 0，不出现 NaN。
        #expect(NavigationPanelMetrics.remainingSeconds(
            routeDuration: 1_200, distanceRemaining: 100, routeDistance: 0
        ) == 0)
        #expect(NavigationPanelMetrics.remainingSeconds(
            routeDuration: 0, distanceRemaining: 100, routeDistance: 1_000
        ) == 0)
    }

    /// 偏航会让人离路线越来越远，但读数只报路线内剩下的那段：
    /// 否则会出现「32 分钟走 12.9 公里」——分钟封在全程时长，公里还在涨。
    @Test func readingsShareOneRouteInternalDistance() {
        #expect(NavigationPanelMetrics.remainingDistance(
            routeDistance: 3_700, distanceRemaining: 12_900) == 3_700)
        #expect(NavigationPanelMetrics.remainingDistance(
            routeDistance: 3_700, distanceRemaining: 1_200) == 1_200)
        #expect(NavigationPanelMetrics.remainingDistance(
            routeDistance: 3_700, distanceRemaining: -5) == 0)
        // 没有路线时按实际剩余报，不凭空归零。
        #expect(NavigationPanelMetrics.remainingDistance(
            routeDistance: 0, distanceRemaining: 800) == 800)
        // 同一组数据下两个读数都对得上：公里 3.7、分钟 32，都是全程。
        let meters = NavigationPanelMetrics.remainingDistance(
            routeDistance: 3_700, distanceRemaining: 12_900)
        #expect(NavigationPanelMetrics.kilometersText(meters: meters) == "3.7")
        let seconds = NavigationPanelMetrics.remainingSeconds(
            routeDuration: 1_920, distanceRemaining: 12_900, routeDistance: 3_700)
        #expect(NavigationPanelMetrics.remainingMinutes(seconds: seconds) == 32)
    }

    // MARK: - 定位按钮：跟随 / 总览 / 偏离默认视角

    @Test func locateButtonTogglesBetweenFollowAndOverview() {
        var camera = NavigationCameraMachine()
        #expect(camera.mode == .following)
        camera.tapLocate()
        #expect(camera.mode == .overview)
        camera.tapLocate()
        #expect(camera.mode == .following)
    }

    @Test func gestureInFollowReturnsToFollowOnTapOrAfterNineSeconds() {
        var camera = NavigationCameraMachine()
        let t0 = time(16, 0)
        camera.beginGesture()
        #expect(camera.mode == .manual(returningTo: .following))
        camera.endGesture(at: t0)
        let stillManual = camera.returnToDefaultIfIdle(at: t0.addingTimeInterval(8.9))
        #expect(!stillManual)
        #expect(camera.mode == .manual(returningTo: .following))
        let returned = camera.returnToDefaultIfIdle(at: t0.addingTimeInterval(9))
        #expect(returned)
        #expect(camera.mode == .following)

        camera.beginGesture()
        #expect(camera.mode == .manual(returningTo: .following))
        camera.tapLocate()
        #expect(camera.mode == .following)
    }

    @Test func gestureInOverviewReturnsToOverviewOnTapOrAfterNineSeconds() {
        var camera = NavigationCameraMachine()
        camera.tapLocate()
        #expect(camera.mode == .overview)
        let t0 = time(16, 0)
        camera.beginGesture()
        #expect(camera.mode == .manual(returningTo: .overview))
        camera.endGesture(at: t0)
        let stillManualOverview = camera.returnToDefaultIfIdle(at: t0.addingTimeInterval(8.9))
        #expect(!stillManualOverview)
        let returnedOverview = camera.returnToDefaultIfIdle(at: t0.addingTimeInterval(9))
        #expect(returnedOverview)
        #expect(camera.mode == .overview)

        camera.beginGesture()
        camera.tapLocate()
        #expect(camera.mode == .overview)
    }

    @Test func locateButtonIconsMatchThreeStates() {
        #expect(NavigationCameraMachine.Mode.following.locateSymbol
                == "point.topleft.down.to.point.bottomright.filled.curvepath")
        #expect(NavigationCameraMachine.Mode.overview.locateSymbol == "location.north.line.fill")
        #expect(NavigationCameraMachine.Mode.manual(returningTo: .following).locateSymbol == "location.fill")
        #expect(NavigationCameraMachine.Mode.manual(returningTo: .overview).locateSymbol == "location.fill")
        #expect(NavigationFollowZoom.defaultVisibleWidth == 140)
        #expect(NavigationCameraMachine.idleSeconds == 9)
    }

    // MARK: - 总览取景

    private func point(_ latitude: Double, _ longitude: Double) -> Coordinate {
        Coordinate(latitude: latitude, longitude: longitude)
    }

    @Test func overviewFramesOnlyTheRouteStillAhead() {
        let route = [point(31.0, 121.0), point(31.2, 121.4), point(31.1, 121.2), point(31.3, 121.1)]
        let box = NavigationOverview.remainingBox(route: route, passedShapeIndex: 2, current: point(31.15, 121.25))
        // 已走过的 31.0 / 121.0 与 31.2 / 121.4 不再计入；当前位置计入。
        #expect(box == NavigationOverview.Box(minLatitude: 31.1, maxLatitude: 31.3,
                                              minLongitude: 121.1, maxLongitude: 121.25))
    }

    @Test func overviewWithoutPositionStartsFromTheRouteStart() {
        let route = [point(31.0, 121.0), point(31.2, 121.4)]
        #expect(NavigationOverview.remainingBox(route: route, passedShapeIndex: 0, current: nil)
                == NavigationOverview.Box(minLatitude: 31.0, maxLatitude: 31.2,
                                          minLongitude: 121.0, maxLongitude: 121.4))
        // 进度越界时按最后一点算，不崩溃。
        #expect(NavigationOverview.remainingBox(route: route, passedShapeIndex: 9, current: nil)
                == NavigationOverview.Box(minLatitude: 31.2, maxLatitude: 31.2,
                                          minLongitude: 121.4, maxLongitude: 121.4))
        #expect(NavigationOverview.remainingBox(route: [], passedShapeIndex: 0, current: nil) == nil)
    }

    // MARK: - 转向卡

    @Test func roadNameIsParsedOutOfTheInstruction() {
        #expect(NavigationTurnText(instruction: "右转进入福州路")
                == NavigationTurnText(action: "右转", road: "福州路"))
        #expect(NavigationTurnText(instruction: "左转，进入南京东路。")
                == NavigationTurnText(action: "左转", road: "南京东路"))
        #expect(NavigationTurnText(instruction: "右转，左转转入黄河路")
                == NavigationTurnText(action: "右转，左转", road: "黄河路"))
    }

    @Test func instructionWithoutRoadStaysWholeOnTop() {
        #expect(NavigationTurnText(instruction: "已到达目的地")
                == NavigationTurnText(action: "已到达目的地", road: nil))
        #expect(NavigationTurnText(instruction: "开始散步导航，沿路线前进")
                == NavigationTurnText(action: "开始散步导航，沿路线前进", road: nil))
        // 「进入」后面没有路名时不拆。
        #expect(NavigationTurnText(instruction: "右转进入")
                == NavigationTurnText(action: "右转进入", road: nil))
    }

    @Test(arguments: ["通过路口进入福州路", "Turn right onto Orchard Road", "右转后沿 Broadway 前进", "環状交差点に入り、2番目の出口から青山通りに入ります"])
    func turnCardKeepsTheCompleteInstructionWhenRoadSplittingIsUnreliable(instruction: String) {
        #expect(NavigationTurnText(instruction: instruction) == NavigationTurnText(action: instruction, road: nil))
    }

    @Test func turnSymbolFollowsRecognizedDirections() {
        #expect(NavigationTurnText.symbol(for: "右转进入福州路") == "arrow.turn.up.right")
        #expect(NavigationTurnText.symbol(for: "右转后沿 Broadway 前进") == "arrow.turn.up.right")
        #expect(NavigationTurnText.symbol(for: "左转，进入南京东路。") == "arrow.turn.up.left")
        #expect(NavigationTurnText.symbol(for: "继续直行") == "arrow.up")
        #expect(NavigationTurnText.symbol(for: "Take a left onto Ninghai East Road") == "arrow.turn.up.left")
        #expect(NavigationTurnText.symbol(for: "Turn right onto Fuzhou Road") == "arrow.turn.up.right")
        #expect(NavigationTurnText.symbol(for: "右方向に曲がって、青山通りに入ります") == "arrow.turn.up.right")
        for symbol in ["arrow.turn.up.right", "arrow.turn.up.left", "arrow.up"] {
            #expect(UIImage(systemName: symbol) != nil)
        }
    }

    @Test(arguments: ["沿路线继续", "通过路口进入左安路", "Continue on Left Bank Road", "Turn right or left at the fork", "At the roundabout, take the second exit"])
    func ambiguousTurnHasANonDirectionalSymbol(instruction: String) {
        let symbol = NavigationTurnText.symbol(for: instruction)
        #expect(symbol == "info.circle")
        #expect(UIImage(systemName: symbol) != nil)
    }

    @Test func overviewPaddingUsesUniformFortyPoints() {
        let padding = NavigationOverview.padding(obscuredTop: 180, obscuredBottom: 140)
        #expect(padding == NavigationOverview.Padding(top: 220, leading: 40, bottom: 180, trailing: 40))
        #expect(NavigationOverview.margin == 40)
        #expect(NavigationOverview.sideMargin == 40)
    }
}

/// 导航右侧三颗按钮的尺子：可见间距 20 是硬的，两档都不压缩；面板上沿没上屏时按带安全区的收起高兜底。
struct NavigationButtonColumnLayoutTests {
    /// 模拟器：402×874，底部安全区 34。
    private let mapHeight: CGFloat = 874
    private let bottomSafeArea: CGFloat = 34

    private var collapsedTop: CGFloat { mapHeight - (NavigationPanelLayout.collapsedHeight + bottomSafeArea) }
    private var expandedTop: CGFloat { mapHeight - (NavigationPanelLayout.expandedHeight + bottomSafeArea) }

    /// 最下一颗按钮的下边缘。
    private func buttonBottom(panelTop: CGFloat?, mapHeight: CGFloat = 874) -> CGFloat {
        mapHeight - NavigationButtonColumnLayout.bottomInset(
            panelTop: panelTop, mapHeight: mapHeight, bottomSafeArea: bottomSafeArea
        )
    }

    @Test func columnIsThreeButtonsTwelveApart() {
        #expect(NavigationButtonColumnLayout.size == CGFloat(44))
        #expect(NavigationButtonColumnLayout.trailing == CGFloat(20))
        #expect(NavigationButtonColumnLayout.gap == CGFloat(20))
        #expect(NavigationButtonColumnLayout.spacing == CGFloat(12))
        #expect(NavigationButtonColumnLayout.columnHeight == CGFloat(156))
    }

    @Test func collapsedGapIsTwenty() {
        #expect(buttonBottom(panelTop: collapsedTop) == collapsedTop - 20)
    }

    @Test func expandedGapIsTwenty() {
        #expect(buttonBottom(panelTop: expandedTop) == expandedTop - 20)
    }

    @Test func gapIsNeverCompressedWhileDragging() {
        // 从展开档一路拖到收起档，每一帧都正好 20。
        for top in stride(from: CGFloat(500), through: CGFloat(760), by: 2) {
            #expect(buttonBottom(panelTop: top) == top - 20)
        }
    }

    @Test func visibleHeightIsTheHeightOnScreen() {
        // 交给系统的是内容高，屏幕上是它加底部安全区：92 → 126、214 → 248。
        #expect(NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea
        ) == CGFloat(126))
        #expect(NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.expandedHeight, bottomSafeArea: bottomSafeArea
        ) == CGFloat(248))
    }

    @Test func obscuredBottomIsTheVisibleDetentHeightAndNeverReadsTheMovingPanel() {
        // 地图全屏贴到屏幕底（mapTop 0、地图高 874、屏高 874）：收起 126、展开 248，和面板在不在滑无关。
        func obscured(_ detent: CGFloat) -> CGFloat {
            NavigationPanelLayout.obscuredBottom(
                detentHeight: detent, bottomSafeArea: bottomSafeArea,
                screenHeight: 874, mapTop: 0, mapHeight: mapHeight
            )
        }
        #expect(obscured(NavigationPanelLayout.collapsedHeight) == 126)
        #expect(obscured(NavigationPanelLayout.expandedHeight) == 248)
    }

    @Test func obscuredBottomAccountsForAMapThatStopsShortOfTheScreenBottom() {
        // 地图底边比屏幕底高 20：面板只有 126 - 20 = 106 压在地图上。
        let value = NavigationPanelLayout.obscuredBottom(
            detentHeight: NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea,
            screenHeight: 874, mapTop: 0, mapHeight: 854
        )
        #expect(value == 106)
    }

    @Test func obscuredBottomFallsBackToTheVisibleHeightBeforeTheMapIsMeasured() {
        let value = NavigationPanelLayout.obscuredBottom(
            detentHeight: NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea,
            screenHeight: 874, mapTop: 0, mapHeight: 0
        )
        #expect(value == 126)
    }

    @Test func obscuredBottomIsClampedToTheMap() {
        let value = NavigationPanelLayout.obscuredBottom(
            detentHeight: 900, bottomSafeArea: bottomSafeArea,
            screenHeight: 874, mapTop: 0, mapHeight: 300
        )
        #expect(value == 300)
    }

    @Test func unknownPanelTopUsesTheVisibleCollapsedHeightWithSafeArea() {
        // 兜底按屏幕上的收起高（126），不是内容高（92），第一帧不闪。
        let visible = NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea
        )
        #expect(buttonBottom(panelTop: nil) == mapHeight - visible - NavigationButtonColumnLayout.gap)
    }

    @Test func tinyMapStillLeavesTheGap() {
        // 小屏或宽版：地图只有 240 高，面板上沿就在 66，按钮不越过底边。
        let top: CGFloat = 66
        let bottom = buttonBottom(panelTop: top, mapHeight: 240)
        #expect(bottom == top - 20)
    }

    @Test func zeroMapHeightFallsBackWithoutDividingByIt() {
        let inset = NavigationButtonColumnLayout.bottomInset(
            panelTop: nil, mapHeight: 0, bottomSafeArea: bottomSafeArea
        )
        let visible = NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea
        )
        #expect(inset == visible + NavigationButtonColumnLayout.gap)
    }

    @Test func panelTopTooLowKeepsTheButtonsOnScreen() {
        // 面板上沿被量到地图底以下（切页第一帧）：不返回负数把按钮挤出屏幕。
        #expect(buttonBottom(panelTop: 900) == mapHeight - NavigationButtonColumnLayout.gap)
    }
}

struct NavigationPanelDetentTests {
    @Test func expandedSelectionSurvivesChangingHeights() {
        let initial = NavigationPanelDetents(collapsedHeight: NavigationPanelLayout.collapsedHeight, expandedHeight: 216)
        let selection = initial.selection(for: .height(216), keeping: .collapsed)
        #expect(selection == .expanded)

        // 两档封顶到相同高度时，系统只看到一个高度，原档位仍保留。
        let capped = NavigationPanelDetents(collapsedHeight: 200, expandedHeight: 200)
        let unchanged = capped.selection(for: .height(200), keeping: selection)
        #expect(unchanged == .expanded)

        let measured = NavigationPanelDetents(collapsedHeight: 216, expandedHeight: 359)
        #expect(measured.height(for: unchanged) == 359)
        #expect(measured.selection(for: .height(216), keeping: unchanged) == .collapsed)
    }
}

/// 设计 §3.1：超大字号下面板自长，两档取基准与内容高的较大者，按屏高四成半封顶。
@MainActor
@Suite("面板自长与封顶")
struct NavigationPanelGrowthTests {
    /// 内容自然高 = 内边距 + 读数 +（展开时）按钮区。
    @Test func naturalHeightAddsPaddingsAndActions() {
        #expect(NavigationPanelLayout.naturalHeight(isExpanded: false, readingsHeight: 196, actionsHeight: 0)
                == NavigationPanelLayout.topPadding + 196 + NavigationPanelLayout.bottomPadding)
        #expect(NavigationPanelLayout.naturalHeight(isExpanded: true, readingsHeight: 196, actionsHeight: 182)
                == NavigationPanelLayout.topPadding + 196 + NavigationPanelLayout.bottomPadding
                    + NavigationPanelLayout.itemSpacing + 182)
    }

    /// 还没量到读数就用基准值：别让档位先缩一下再长。
    @Test func unknownReadingsFallBackToBaseline() {
        #expect(NavigationPanelLayout.naturalHeight(isExpanded: false, readingsHeight: 0, actionsHeight: 0)
                == NavigationPanelLayout.collapsedHeight)
        #expect(NavigationPanelLayout.naturalHeight(isExpanded: true, readingsHeight: 0, actionsHeight: 0)
                == NavigationPanelLayout.expandedHeight)
    }

    /// 内容矮过基准：还是基准，三列读数不能挤在一条缝里。
    @Test func baselineWinsWhenContentIsShorter() {
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: false, readingsHeight: 40, actionsHeight: 0, screenHeight: 874
        ) == NavigationPanelLayout.collapsedHeight)
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 40, actionsHeight: 40, screenHeight: 874
        ) == NavigationPanelLayout.expandedHeight)
    }

    /// 内容高过基准：档位跟着内容长。AX5 读数 196 时收起按内容长，展开按 393 封顶。
    @Test func contentWinsOverBaseline() {
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: false, readingsHeight: 196, actionsHeight: 0, screenHeight: 874
        ) == NavigationPanelLayout.topPadding + 196 + NavigationPanelLayout.bottomPadding)
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 196, actionsHeight: 182, screenHeight: 874
        ) == 393)
    }

    /// 封顶是按屏高四成半，量的是屏幕上看得见的高度：874 高就是 393（内容 359 加 34 安全区）。
    @Test func capIsFortyFivePercentOfScreen() {
        #expect(NavigationPanelLayout.maxHeight(screenHeight: 874, bottomSafeArea: 34) == 874 * 0.45 - 34)
        // 没有安全区的设备（如 iPad 全屏）就不要减。
        #expect(NavigationPanelLayout.maxHeight(screenHeight: 874) == 874 * 0.45)
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 600, actionsHeight: 300,
            screenHeight: 874, bottomSafeArea: 34
        ) == 359)
    }

    /// 转向卡在场时让位：面板顶到卡片下沿往上 12 点就不长了，宁可读数区滚。
    @Test func cardLowersTheCap() {
        #expect(NavigationPanelLayout.maxHeight(screenHeight: 874, bottomSafeArea: 34, cardBottom: 500)
                == 874 - 500 - NavigationPanelLayout.cardClearance - 34)
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 600, actionsHeight: 300,
            screenHeight: 874, bottomSafeArea: 34, cardBottom: 500
        ) == 328)
        // 卡片靠上时不影响四成半那条。
        #expect(NavigationPanelLayout.maxHeight(screenHeight: 874, bottomSafeArea: 34, cardBottom: 170)
                == 874 * 0.45 - 34)
    }

    /// 上限不会低过收起档的基准：屏幕再矮也留得下三列读数。
    @Test func capNeverGoesBelowTheBaseline() {
        #expect(NavigationPanelLayout.maxHeight(screenHeight: 200, bottomSafeArea: 34, cardBottom: 190)
                == NavigationPanelLayout.collapsedHeight)
    }

    /// 展开档在带 34pt 底部安全区的设备上扣除安全区，使「结束」按钮距浮动玻璃底边精确为 20pt（总可见高 214pt）。
    @Test func expandedDetentSubtractsBottomSafeAreaToKeepTwentyPointBottomInset() {
        let detent = NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 54, actionsHeight: 110,
            screenHeight: 874, bottomSafeArea: 34
        )
        #expect(detent == 180)
        #expect(NavigationPanelLayout.visibleHeight(detent, bottomSafeArea: 34) == 214)
    }

    /// 屏高还量不到（第一帧）就不封顶，按内容来。
    @Test func unknownScreenHeightDoesNotCap() {
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 196, actionsHeight: 182, screenHeight: 0
        ) == NavigationPanelLayout.topPadding + 196 + NavigationPanelLayout.bottomPadding
            + NavigationPanelLayout.itemSpacing + 182)
    }

    /// 跟手展开进度与按钮纯渐显透明度：收起与底部死区内完全透明，拖动中线性渐显，接近展开时完全清晰。
    @Test func expandProgressAndActionsOpacityTrackPanelTop() {
        #expect(NavigationPanelLayout.expandProgress(panelTop: 774, collapsedTop: 774, expandedTop: 624) == 0)
        #expect(NavigationPanelLayout.expandProgress(panelTop: 699, collapsedTop: 774, expandedTop: 624) == 0.5)
        #expect(NavigationPanelLayout.expandProgress(panelTop: 624, collapsedTop: 774, expandedTop: 624) == 1)
        // 越界回弹时钳制在 0...1。
        #expect(NavigationPanelLayout.expandProgress(panelTop: 800, collapsedTop: 774, expandedTop: 624) == 0)
        #expect(NavigationPanelLayout.expandProgress(panelTop: 590, collapsedTop: 774, expandedTop: 624) == 1)

        #expect(NavigationPanelLayout.actionsOpacity(forProgress: 0) == 0)
        #expect(NavigationPanelLayout.actionsOpacity(forProgress: 0.12) == 0)
        #expect(NavigationPanelLayout.actionsOpacity(forProgress: 0.485) > 0.49)
        #expect(NavigationPanelLayout.actionsOpacity(forProgress: 0.485) < 0.51)
        #expect(NavigationPanelLayout.actionsOpacity(forProgress: 0.85) == 1)
        #expect(NavigationPanelLayout.actionsOpacity(forProgress: 1) == 1)
    }

    /// 封顶之后读数区滚多高：档位扣掉内边距和按钮区。
    @Test func readingsScrollHeightLeavesRoomForTheActions() {
        #expect(NavigationPanelLayout.readingsScrollHeight(detent: 359, isExpanded: true, actionsHeight: 182)
                == 359 - NavigationPanelLayout.topPadding - NavigationPanelLayout.bottomPadding
                    - NavigationPanelLayout.itemSpacing - 182)
        #expect(NavigationPanelLayout.readingsScrollHeight(detent: 219, isExpanded: false, actionsHeight: 0)
                == 219 - NavigationPanelLayout.topPadding - NavigationPanelLayout.bottomPadding)
        // 扣穿了就是 0，不给负高度。
        #expect(NavigationPanelLayout.readingsScrollHeight(detent: 120, isExpanded: true, actionsHeight: 182) == 0)
    }
}

/// 读屏保留距离和当前完整指令。
struct NavigationCardCopyTests {
    // MARK: - 删「然后」行之后

    @Test("读屏保留距离和当前指令，无后续步骤")
    func cardAccessibilityHasNoUpcomingStep() {
        #expect(NavigationCardCopy.accessibilityText(distance: 78, action: "右转") == "78 米，右转")
        #expect(NavigationCardCopy.accessibilityText(distance: 1200, action: "左转，进入南京东路") == "1.2 公里，左转，进入南京东路")
        // 没有任何一步指令含「然后」。
        for text in [
            NavigationCardCopy.accessibilityText(distance: 78, action: "右转"),
            NavigationCardCopy.accessibilityText(distance: nil, action: "请返回原路线"),
            NavigationCardCopy.accessibilityText(distance: 5, action: "已到达目的地")
        ] {
            #expect(!text.contains("然后"))
        }
    }

    @Test("读屏保留当前指令中的路名")
    func cardAccessibilityKeepsTheFullInstruction() {
        let text = NavigationCardCopy.accessibilityText(distance: 20, action: "右转进入福州路")
        #expect(text == "20 米，右转进入福州路")
    }

    @Test("没有距离时只念动作，不留前导逗号")
    func cardAccessibilityWithoutDistance() {
        #expect(NavigationCardCopy.accessibilityText(distance: nil, action: "请返回原路线") == "请返回原路线")
        #expect(NavigationCardCopy.accessibilityText(distance: 0, action: "右转") == "0 米，右转")
    }

    @Test func endpointDotKeepsItsOuterDiameterWhenTheBorderIsAdded() {
        // 描边算在外径里：加了白描边，点不该变大。
        #expect(EndpointDotStyle.diameter == 6)
        #expect(EndpointDotStyle.destinationBorder * 2 < EndpointDotStyle.diameter)
        // 只有终点带外阴影，白路面上才不糊。
        #expect(EndpointDotStyle.destinationHasShadow)
        #expect(EndpointDotStyle.shadowOffsetY > 0)
        // 阴影半径跟着 6pt 的点一起缩，免得被自己的光晕糊掉。
        #expect(EndpointDotStyle.shadowRadius == 1.5)
        #expect(EndpointDotStyle.shadowOpacity == 0.12)
    }
}

struct NavigationRouteSplitTests {
    private let coords = [
        Coordinate(latitude: 31.0, longitude: 121.0),
        Coordinate(latitude: 31.0, longitude: 121.1),
        Coordinate(latitude: 31.1, longitude: 121.1),
    ]

    @Test func nilProgressKeepsEntireRouteRemaining() {
        let split = NavigationGeometry.split(coordinates: coords, at: nil)
        #expect(split.passed.isEmpty)
        #expect(split.remaining == coords)
    }

    @Test func midSegmentSplitJoinsPassedAndRemainingAtProjectedPoint() {
        let mid = Coordinate(latitude: 31.0, longitude: 121.05)
        let progress = NavigationRouteProgress(segmentIndex: 0, segmentFraction: 0.5, splitCoordinate: mid)
        let split = NavigationGeometry.split(coordinates: coords, at: progress)
        #expect(split.passed == [coords[0], mid])
        #expect(split.remaining == [mid, coords[1], coords[2]])
    }

    @Test func vertexSplitDoesNotDuplicateSharedVertex() {
        let progress = NavigationRouteProgress(segmentIndex: 0, segmentFraction: 1.0, splitCoordinate: coords[1])
        let split = NavigationGeometry.split(coordinates: coords, at: progress)
        #expect(split.passed == [coords[0], coords[1]])
        #expect(split.remaining == [coords[1], coords[2]])
    }

    @Test func endOfRouteLeavesRemainingEmpty() {
        let progress = NavigationRouteProgress(segmentIndex: 1, segmentFraction: 1.0, splitCoordinate: coords[2])
        let split = NavigationGeometry.split(coordinates: coords, at: progress)
        #expect(split.passed == coords)
        #expect(split.remaining.isEmpty)
    }

    @Test func progressComparisonIsMonotonic() {
        let a = NavigationRouteProgress(segmentIndex: 0, segmentFraction: 0.4, splitCoordinate: coords[0])
        let b = NavigationRouteProgress(segmentIndex: 0, segmentFraction: 0.8, splitCoordinate: coords[0])
        let c = NavigationRouteProgress(segmentIndex: 1, segmentFraction: 0.1, splitCoordinate: coords[1])
        #expect(b.isAheadOf(a))
        #expect(c.isAheadOf(b))
        #expect(!a.isAheadOf(b))
    }

    @Test func routeWidthScalesSmoothlyFromNavigationToOverviewWithTwoPointBorder() {
        let nav = NavigationRouteWidth.metrics(visibleWidthMeters: 140, overviewWidthMeters: 1_400)
        #expect(nav.fill == 12)
        #expect(nav.border == 16)
        #expect(nav.passed == 10)

        let mid = NavigationRouteWidth.metrics(visibleWidthMeters: 442.7, overviewWidthMeters: 1_400)
        #expect(abs(mid.fill - 9) < 0.05)
        #expect(abs(mid.border - (mid.fill + 4)) < 0.001)

        let overview = NavigationRouteWidth.metrics(visibleWidthMeters: 1_400, overviewWidthMeters: 1_400)
        #expect(overview.fill == 6)
        #expect(overview.border == 10)
        #expect(overview.passed == 5)
    }
}
