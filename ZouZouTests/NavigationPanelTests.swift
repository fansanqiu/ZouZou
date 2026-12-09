import Foundation
import Testing
import UIKit
@testable import ZouZou

/// #56 导航底部面板：三列读数、收起/展开、长按结束状态机。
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

    // MARK: - 收起 / 展开

    @Test func tappingHandleTogglesPanel() {
        var state = NavigationPanelState.collapsed
        #expect(!state.isExpanded)
        state.toggle()
        #expect(state == .expanded)
        state.toggle()
        #expect(state == .collapsed)
    }

    @Test func draggingUpExpandsAndDownCollapses() {
        #expect(NavigationPanelState.afterDrag(
            from: .collapsed, translation: -60
        ) == .expanded)
        #expect(NavigationPanelState.afterDrag(
            from: .expanded, translation: 60
        ) == .collapsed)
    }

    @Test func draggingPastTheEndKeepsTheCurrentState() {
        #expect(NavigationPanelState.afterDrag(
            from: .collapsed, translation: 60
        ) == .collapsed)
        #expect(NavigationPanelState.afterDrag(
            from: .expanded, translation: -60
        ) == .expanded)
    }

    @Test func smallDragKeepsTheCurrentState() {
        #expect(NavigationPanelState.afterDrag(
            from: .collapsed, translation: -10
        ) == .collapsed)
        #expect(NavigationPanelState.afterDrag(
            from: .expanded, translation: 10
        ) == .expanded)
    }

    @Test func predictedEndTranslationDecidesFlickDirection() {
        // 手指只挪了 5pt，但甩得够快：按预测终点展开。
        #expect(NavigationPanelState.afterDrag(
            from: .collapsed, translation: -5, predictedEnd: -120
        ) == .expanded)
        #expect(NavigationPanelState.afterDrag(
            from: .expanded, translation: 5, predictedEnd: 120
        ) == .collapsed)
    }

    // MARK: - 长按结束

    @Test func pressingStartsTheFill() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        #expect(machine.press(at: start) == .began)
        #expect(machine.isPressing)
    }

    @Test func completionOnlyHappensAtOneSecond() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.update(at: start.addingTimeInterval(0.99)) == .ignored)
        #expect(machine.isPressing)
        #expect(machine.update(at: start.addingTimeInterval(1)) == .completed)
        #expect(machine.isCompleted)
    }

    @Test func releaseAfterCompletionDoesNothing() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.update(at: start.addingTimeInterval(1)) == .completed)
        #expect(machine.release(at: start.addingTimeInterval(1.1)) == .ignored)
        #expect(machine.isCompleted)
    }

    @Test func quickTapAsksForTheHintWithoutEnding() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.release(at: start.addingTimeInterval(0.29)) == .tap)
        #expect(machine.phase == .idle)
    }

    @Test func holdingPastTapThresholdThenReleasingCancels() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.release(at: start.addingTimeInterval(0.31)) == .cancelled)
        #expect(machine.phase == .idle)
    }

    @Test func releasingAtTheHoldDurationStillCompletes() {
        // 松手回调和长按回调的先后顺序不固定；到点松手也算完成。
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.release(at: start.addingTimeInterval(1)) == .completed)
        #expect(machine.isCompleted)
    }

    @Test func pressingAgainWhileHoldingIsIgnored() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.press(at: start.addingTimeInterval(1)) == .ignored)
    }

    @Test func resetReturnsToIdle() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        _ = machine.update(at: start.addingTimeInterval(1))
        machine.reset()
        #expect(machine.phase == .idle)
        #expect(machine.press(at: start.addingTimeInterval(3)) == .began)
    }

    // MARK: - 定位按钮：跟随 / 总览

    @Test func locateButtonTogglesBetweenFollowAndOverview() {
        var camera = NavigationCameraMachine()
        #expect(camera.mode == .following)
        camera.tapLocate()
        #expect(camera.mode == .overview)
        camera.tapLocate()
        #expect(camera.mode == .following)
    }

    @Test func draggingLeavesFollowAndReturnsAfterFiveIdleSeconds() {
        var camera = NavigationCameraMachine()
        let start = time(10, 0)
        camera.beginGesture()
        #expect(camera.mode == .manual)
        camera.endGesture(at: start)
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(4.9))
        #expect(camera.mode == .manual)
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(5))
        #expect(camera.mode == .following)
    }

    @Test func touchingAgainRestartsTheFiveSecondWait() {
        var camera = NavigationCameraMachine()
        let start = time(10, 0)
        camera.beginGesture()
        camera.endGesture(at: start)
        camera.beginGesture()
        // 手指还在地图上：到点也不回跟随。
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(9))
        #expect(camera.mode == .manual)
        camera.endGesture(at: start.addingTimeInterval(10))
        // 从第二次松手重新数：14 秒（距第二次松手 4 秒）仍是手动。
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(14))
        #expect(camera.mode == .manual)
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(15))
        #expect(camera.mode == .following)
    }

    @Test func idleCheckDoesNothingOutsideManualMode() {
        var camera = NavigationCameraMachine()
        let start = time(10, 0)
        camera.returnToFollowIfIdle(at: start)
        #expect(camera.mode == .following)
        camera.tapLocate()
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(60))
        #expect(camera.mode == .overview)
    }

    @Test func draggingTheOverviewAlsoReturnsToFollowLater() {
        var camera = NavigationCameraMachine()
        let start = time(10, 0)
        camera.tapLocate()
        camera.beginGesture()
        camera.endGesture(at: start)
        camera.returnToFollowIfIdle(at: start.addingTimeInterval(5))
        #expect(camera.mode == .following)
    }

    @Test func locateButtonAfterDraggingFollowsRightAway() {
        var camera = NavigationCameraMachine()
        camera.beginGesture()
        camera.endGesture(at: time(10, 0))
        camera.tapLocate()
        #expect(camera.mode == .following)
    }

    @Test func followAndOverviewShowDifferentIcons() {
        #expect(NavigationCameraMachine.Mode.following.locateSymbol
                == "point.topleft.down.to.point.bottomright.curvepath")
        #expect(NavigationCameraMachine.Mode.overview.locateSymbol == "location.north.fill")
        #expect(NavigationCameraMachine.Mode.manual.locateSymbol == "location.north.fill")
        #expect(NavigationCameraMachine.Mode.following.locateLabel == "全路段总览")
        #expect(NavigationCameraMachine.Mode.overview.locateLabel == "回到跟随")
        #expect(NavigationCameraMachine.Mode.manual.locateLabel == "回到跟随")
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

    @Test func turnSymbolFollowsTheDirection() {
        #expect(NavigationTurnText.symbol(for: "右转进入福州路") == "arrow.turn.up.right")
        #expect(NavigationTurnText.symbol(for: "左转") == "arrow.turn.up.left")
        #expect(NavigationTurnText.symbol(for: "沿路线继续") == "arrow.up")
        #expect(NavigationTurnText.symbol(for: "Take a left onto Ninghai East Road")
                == "arrow.turn.up.left")
        #expect(NavigationTurnText.symbol(for: "Turn right onto Fuzhou Road")
                == "arrow.turn.up.right")
        #expect(NavigationTurnText.symbol(for: "Continue along the route") == "arrow.up")
        // 每个分支返回的都必须是真能画出来的符号。
        for instruction in ["右转进入福州路", "左转", "沿路线继续",
                            "Take a left onto Ninghai East Road", "Turn right onto Fuzhou Road"] {
            #expect(UIImage(systemName: NavigationTurnText.symbol(for: instruction)) != nil)
        }
    }

    @Test func overviewPaddingClearsTheCardAndThePanel() {
        let padding = NavigationOverview.padding(obscuredTop: 180, obscuredBottom: 140)
        #expect(padding == NavigationOverview.Padding(top: 210, leading: 32, bottom: 179, trailing: 32))
    }

    @Test func overviewBottomAlsoClearsTheDestinationDot() {
        // 12-09 实测：东西向路线偷不到紧的时候，圆点底离面板顶 174；南北向长路线按高凑满时只剩 21。
        // 底边距补上圆点半径，圆点底到面板顶才回到设计下限 30。
        let padding = NavigationOverview.padding(obscuredTop: 0, obscuredBottom: 700)
        #expect(padding.bottom - 700 - NavigationOverview.endDotRadius == NavigationOverview.margin)
        #expect(NavigationOverview.endDotRadius == 9)
        #expect(NavigationOverview.margin == 30)
        // 绝对数也钉住：遮挡高度 + 39，不跟常量一起漂。
        #expect(padding.bottom == 739)
    }

    @Test func northSouthRouteKeepsThirtyPointsUnderTheDestinationDot() {
        // 合成一条纯南北向的长路线：纬度跨 0.20°、经度只跨 0.002°，
        // 拟合时高度是紧的那个方向，终点贴到内边距下沿。
        let start = Coordinate(latitude: 31.00, longitude: 121.470)
        let end = Coordinate(latitude: 31.20, longitude: 121.472)
        let box = NavigationOverview.remainingBox(route: [start, end], passedShapeIndex: 0, current: nil)!
        let latSpan = box.maxLatitude - box.minLatitude
        let lonSpan = box.maxLongitude - box.minLongitude
        #expect(latSpan > lonSpan * 50)

        // 高度方向贴边时，圆点底到面板顶就是设计下限 30，跟遮挡高度/瓦片无关。
        for obscuredBottom in [700.0, 520.0, 300.0] {
            #expect(NavigationOverview.destinationGap(obscuredBottom: obscuredBottom) == 30)
        }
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
        // 交给系统的是内容高，屏幕上是它加底部安全区：140 → 174、250 → 284。
        #expect(NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.collapsedHeight, bottomSafeArea: bottomSafeArea
        ) == CGFloat(174))
        #expect(NavigationPanelLayout.visibleHeight(
            NavigationPanelLayout.expandedHeight, bottomSafeArea: bottomSafeArea
        ) == CGFloat(284))
    }

    @Test func obscuredBottomIsTheVisibleDetentHeightAndNeverReadsTheMovingPanel() {
        // 地图全屏贴到屏幕底（mapTop 0、地图高 874、屏高 874）：收起 174、展开 284，和面板在不在滑无关。
        func obscured(_ detent: CGFloat) -> CGFloat {
            NavigationPanelLayout.obscuredBottom(
                detentHeight: detent, bottomSafeArea: bottomSafeArea,
                screenHeight: 874, mapTop: 0, mapHeight: mapHeight
            )
        }
        #expect(obscured(NavigationPanelLayout.collapsedHeight) == 174)
        #expect(obscured(NavigationPanelLayout.expandedHeight) == 284)
    }

    @Test func obscuredBottomAccountsForAMapThatStopsShortOfTheScreenBottom() {
        // 地图底边比屏幕底高 20：面板只有 174 - 20 = 154 压在地图上。
        let value = NavigationPanelLayout.obscuredBottom(
            detentHeight: 140, bottomSafeArea: bottomSafeArea,
            screenHeight: 874, mapTop: 0, mapHeight: 854
        )
        #expect(value == 154)
    }

    @Test func obscuredBottomFallsBackToTheVisibleHeightBeforeTheMapIsMeasured() {
        let value = NavigationPanelLayout.obscuredBottom(
            detentHeight: 140, bottomSafeArea: bottomSafeArea,
            screenHeight: 874, mapTop: 0, mapHeight: 0
        )
        #expect(value == 174)
    }

    @Test func obscuredBottomIsClampedToTheMap() {
        let value = NavigationPanelLayout.obscuredBottom(
            detentHeight: 900, bottomSafeArea: bottomSafeArea,
            screenHeight: 874, mapTop: 0, mapHeight: 300
        )
        #expect(value == 300)
    }

    @Test func unknownPanelTopUsesTheVisibleCollapsedHeightWithSafeArea() {
        // 兜底按屏幕上的收起高（174），不是内容高（140），否则第一帧低 34 点、闪一下被面板盖住的按钮。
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

    /// 内容高过基准：档位跟着内容长。AX5 真机量到收起 219、展开 412 按 393 封顶。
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

    /// 屏高还量不到（第一帧）就不封顶，按内容来。
    @Test func unknownScreenHeightDoesNotCap() {
        #expect(NavigationPanelLayout.detentHeight(
            isExpanded: true, readingsHeight: 196, actionsHeight: 182, screenHeight: 0
        ) == 412)
    }

    /// 封顶之后读数区滚多高：档位扣掉内边距和按钮区（393 档、182 按钮区 → 177）。
    @Test func readingsScrollHeightLeavesRoomForTheActions() {
        #expect(NavigationPanelLayout.readingsScrollHeight(detent: 359, isExpanded: true, actionsHeight: 182)
                == 359 - NavigationPanelLayout.topPadding - NavigationPanelLayout.bottomPadding
                    - NavigationPanelLayout.itemSpacing - 182)
        #expect(NavigationPanelLayout.readingsScrollHeight(detent: 219, isExpanded: false, actionsHeight: 0) == 197)
        // 扣穿了就是 0，不给负高度。
        #expect(NavigationPanelLayout.readingsScrollHeight(detent: 120, isExpanded: true, actionsHeight: 182) == 0)
    }
}

@Suite("跟随缩放区间")
struct NavigationFollowZoomTests {
    @Test("区间下限小于上限，且都是正数")
    func rangeIsOrdered() {
        #expect(NavigationFollowZoom.minDistance > 0)
        #expect(NavigationFollowZoom.minDistance < NavigationFollowZoom.maxDistance)
    }

    @Test("原来想要的 400 米落在区间里，且在中间一档")
    func targetIsInsideRange() {
        let target = NavigationFollowZoom.targetDistance
        #expect(NavigationFollowZoom.contains(distance: target))
        #expect(abs(target - 1700) < 1)
        // 距离两端都至少留 10% 的余地，不贴边。
        let span = NavigationFollowZoom.maxDistance - NavigationFollowZoom.minDistance
        #expect(target - NavigationFollowZoom.minDistance > span * 0.1)
        #expect(NavigationFollowZoom.maxDistance - target > span * 0.1)
    }

    @Test("日志里苹果自己跟随的距离 1690 米在区间内，不会被夹动")
    func nativeFollowDistanceIsKept() {
        #expect(NavigationFollowZoom.contains(distance: 1690))
    }

    @Test("日志里 6635 米那个远距离在区间外，会被夹回来；总览那种 15000 米同理")
    func farDistancesAreClamped() {
        #expect(!NavigationFollowZoom.contains(distance: 6635))
        #expect(!NavigationFollowZoom.contains(distance: 15049))
    }

    @Test("区间换成可见宽度：约 285–475 米，比原来 200–650 的容差窄但不更宽")
    func visibleWidthRange() {
        let range = NavigationFollowZoom.visibleWidthRange
        #expect(range.lowerBound >= 200)
        #expect(range.upperBound <= 650)
        #expect(abs(range.lowerBound - 282) < 5)
        #expect(abs(range.upperBound - 471) < 5)
    }
}

/// 转向卡删掉「然后」那行之后的读屏文本：屏幕上和念白里都只剩距离与动作。
struct NavigationCardCopyTests {
    // MARK: - 删「然后」行之后

    @Test("屏幕上没有路名和「然后」，念白里也只念距离和动作")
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

    @Test("路名不再进念白：拆出来的路名不出现在读屏里")
    func cardAccessibilityDropsTheRoadName() {
        let turn = NavigationTurnText(instruction: "右转进入福州路")
        #expect(turn.road == "福州路")
        let text = NavigationCardCopy.accessibilityText(distance: 20, action: turn.action)
        #expect(text == "20 米，右转")
        #expect(!text.contains("福州路"))
    }

    @Test("没有距离时只念动作，不留前导逗号")
    func cardAccessibilityWithoutDistance() {
        #expect(NavigationCardCopy.accessibilityText(distance: nil, action: "请返回原路线") == "请返回原路线")
        #expect(NavigationCardCopy.accessibilityText(distance: 0, action: "右转") == "0 米，右转")
    }

    @Test func endpointDotKeepsItsOuterDiameterWhenTheBorderIsAdded() {
        // 描边算在外径里：加了白描边，点不该变大。
        #expect(EndpointDotStyle.diameter == 18)
        #expect(EndpointDotStyle.originBorder * 2 < EndpointDotStyle.diameter)
        #expect(EndpointDotStyle.destinationBorder * 2 < EndpointDotStyle.diameter)
        // 终点白描边更细，起点更粗；只有终点带外阴影，白路面上才不糊。
        #expect(EndpointDotStyle.destinationBorder < EndpointDotStyle.originBorder)
        #expect(EndpointDotStyle.destinationHasShadow)
        #expect(!EndpointDotStyle.originHasShadow)
        #expect(EndpointDotStyle.shadowOffsetY > 0)
        // 阴影半径要大到图上量得出来：0.5 与 1.5 差不到 1 个像素，等于没加。
        #expect(EndpointDotStyle.shadowRadius == 2.5)
        #expect(EndpointDotStyle.shadowOpacity == 0.12)
    }
}
