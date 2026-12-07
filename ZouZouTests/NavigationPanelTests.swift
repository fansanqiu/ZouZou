import Foundation
import Testing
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

    @Test func completionOnlyHappensAtTwoPointFiveSeconds() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.update(at: start.addingTimeInterval(2.49)) == .ignored)
        #expect(machine.isPressing)
        #expect(machine.update(at: start.addingTimeInterval(2.5)) == .completed)
        #expect(machine.isCompleted)
    }

    @Test func releaseAfterCompletionDoesNothing() {
        var machine = HoldToEndMachine()
        let start = time(10, 0)
        _ = machine.press(at: start)
        #expect(machine.update(at: start.addingTimeInterval(2.5)) == .completed)
        #expect(machine.release(at: start.addingTimeInterval(2.6)) == .ignored)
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
        #expect(machine.release(at: start.addingTimeInterval(2.5)) == .completed)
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
        _ = machine.update(at: start.addingTimeInterval(2.5))
        machine.reset()
        #expect(machine.phase == .idle)
        #expect(machine.press(at: start.addingTimeInterval(3)) == .began)
    }
}
