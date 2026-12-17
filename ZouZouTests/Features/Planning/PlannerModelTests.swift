import CoreLocation
import Foundation
import MapKit
import SwiftUI
import Testing
import UIKit
@testable import ZouZou

/// 期望文案直接照产品规格写死，不从实现的常量抄。
private let deniedLocationNotice = LocationNotice(
    entryLabel: "未开启定位",
    title: "未开启定位",
    detail: "仍可把地图上的点设为起点继续规划；实时导航需要定位。",
    cancelLabel: "这次先不开启",
    settingsDestination: .app
)

private let servicesOffLocationNotice = LocationNotice(
    entryLabel: "定位服务已关闭",
    title: "定位服务已关闭",
    detail: "在「设置 › 隐私与安全性 › 定位服务」打开它。仍可把地图上的点设为起点继续规划；实时导航需要定位。",
    cancelLabel: "先不开定位服务",
    settingsDestination: .app
)

private let approximateLocationNotice = LocationNotice(
    entryLabel: "只开启了大致位置",
    title: "只开启了大致位置",
    detail: "在「设置 › 隐私与安全性 › 定位服务 › 走走」打开「精确位置」。仍可把地图上的点设为起点继续规划；实时导航需要精确位置。",
    cancelLabel: "先不开精确位置",
    settingsDestination: .app
)

/// 接缝 1：规划页面状态。注入路线提供者替身、地点搜索替身、独立偏好存储和定位状态，像用户一样操作。
@MainActor
struct PlannerModelTests {
    private let origin = Coordinate(latitude: 0, longitude: 0)
    private let destination = Place(
        id: "dest",
        name: "终点",
        subtitle: "",
        coordinate: Coordinate(latitude: 0, longitude: 0.01)
    )

    @Test func directLongerThanMaximumGivesOnlyDirectRouteUncapped() async {
        // 跑步 6 分/公里，直达 50 公里 = 300 分钟，超过 90 分钟上限：下限不封顶，按 300 分钟只给直达。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 50_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)

        await model.planning?.value

        #expect(model.durationFloor == 300)
        #expect(model.durationMinutes == 300)
        #expect(model.isDurationAdjusted)
        #expect(routes.detourRequestCount == 0)
        #expect(model.plan?.routes.count == 1)
        #expect(model.plan?.recommended.distanceMeters == 50_000)
        #expect(model.plan?.match == .direct)
        #expect(model.errorMessage == nil)
    }

    @Test func keepsSuccessfulDetoursWhenOneWaypointRequestFails() async {
        // 直达 1 公里 = 6 分钟，期望 30 分钟，需要绕行。
        let routes = StubRouteProvider(
            direct: .success(route(row: 0, meters: 1_000)),
            detours: [.success(route(row: 1, meters: 5_000)), .failure(StubError()), .success(route(row: 2, meters: 5_200))]
        )
        let model = makeModel(routes: routes)

        await model.planning?.value

        let distances = Set(model.plan?.routes.map(\.distanceMeters) ?? [])
        #expect(distances.isSuperset(of: [5_000, 5_200]))
        #expect(model.plan?.recommended.distanceMeters == 5_000)
        #expect(model.plan?.match == .matched)
        #expect(model.errorMessage == nil)
    }

    @Test func showsErrorAndKeepsInputsWhenDirectRequestFails() async {
        let routes = StubRouteProvider(direct: .failure(StubError()))
        let model = makeModel(routes: routes)

        await model.planning?.value

        #expect(model.plan == nil)
        #expect(model.errorMessage == "替身路线服务失败")
        #expect(model.activity == .running)
        #expect(model.pace == Pace(activity: .running, value: 6))
        #expect(model.durationMinutes == 30)
        #expect(model.selectedPlace == destination)
        #expect(model.isPlanning == false)
    }

    @Test func closingRoutePageAfterFailureDoesNotCarryErrorToPicker() async {
        let routes = StubRouteProvider(direct: .failure(StubError()))
        let model = makeModel(routes: routes)
        await model.planning?.value
        #expect(model.errorMessage != nil)

        model.closeRoutePage()

        #expect(model.page == .home)
        #expect(model.errorMessage == nil)
        #expect(model.isLoopUnavailable == false)
    }

    @Test func changingBatchExcludesRoutesFromPreviousBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)), detours: [.success(route(row: 1, meters: 5_000))])
        let model = makeModel(routes: routes)
        await model.planning?.value
        #expect(model.plan?.recommended.coordinates == route(row: 1, meters: 5_000).coordinates)

        // 同一条最佳路线再次返回，另一条稍差；换一批时应推荐稍差的那条。
        routes.queueDetours([.success(route(row: 1, meters: 5_000)), .success(route(row: 9, meters: 5_500))])
        model.changeBatch()
        await model.planning?.value

        #expect(model.plan?.recommended.coordinates == route(row: 9, meters: 5_500).coordinates)
    }

    @Test func changingBatchStopsExcludingOldestSignatureAfterTenNewer() async {
        // 第一批签名：最佳路线 + 直达 = 2。之后每次换一批，直达被排除，只新增两条绕行签名。
        let best = route(row: 1, meters: 5_000)
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)), detours: [.success(best)])
        let model = makeModel(routes: routes)
        await model.planning?.value

        // 4 次换一批后共 10 条签名，最佳路线仍被排除。
        for batch in 0..<4 {
            routes.queueDetours([.success(route(row: 10 + batch * 2, meters: 5_100)), .success(route(row: 11 + batch * 2, meters: 5_100))])
            model.changeBatch()
            await model.planning?.value
        }
        // 第 5 次：最佳路线仍被排除，批次只有新路线，签名增至 11 条，最早的最佳路线滚出窗口。
        routes.queueDetours([.success(best), .success(route(row: 30, meters: 5_500))])
        model.changeBatch()
        await model.planning?.value
        #expect(model.plan?.recommended.coordinates == route(row: 30, meters: 5_500).coordinates)

        // 第 6 次：最佳路线不再被排除，重新成为推荐。
        routes.queueDetours([.success(best), .success(route(row: 31, meters: 5_500))])
        model.changeBatch()
        await model.planning?.value
        #expect(model.plan?.recommended.coordinates == best.coordinates)
    }

    @Test func retryAfterFailureDoesNotExcludePreviousBatchSignatures() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)), detours: [.success(route(row: 1, meters: 5_000))])
        let model = makeModel(routes: routes)
        await model.planning?.value
        #expect(model.plan?.recommended.coordinates == route(row: 1, meters: 5_000).coordinates)

        // 改期望总耗时后规划失败：批次清空，显示错误。
        routes.direct = .failure(StubError())
        model.chooseDuration(45)
        await replan(model)
        #expect(model.plan == nil)
        #expect(model.errorMessage != nil)

        // 重试：相同参数的普通规划，上一批的路线不被避开，仍可成为推荐。
        routes.direct = .success(route(row: 0, meters: 1_000))
        routes.queueDetours([.success(route(row: 1, meters: 7_500)), .success(route(row: 9, meters: 8_000))])
        model.retry()
        await model.planning?.value

        #expect(model.errorMessage == nil)
        #expect(model.durationMinutes == 45)
        #expect(model.plan?.recommended.coordinates == route(row: 1, meters: 7_500).coordinates)
    }

    @Test func changingDestinationClearsBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.plan != nil)

        model.choose(Place(id: "other", name: "另一个终点", subtitle: "", coordinate: Coordinate(latitude: 0.01, longitude: 0.01)))

        #expect(model.plan == nil)
    }

    @Test func stoppingNavigationKeepsBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        let routeIDs = model.plan?.routes.map(\.id)
        let navigation = NavigationController(usesSystemServices: false)
        navigation.start(context: model.navigationContext!, currentLocation: origin)
        #expect(navigation.state == .navigating)

        navigation.stop()

        #expect(model.page == .home)
        #expect(model.plan?.routes.map(\.id) == routeIDs)
        #expect(model.navigationContext != nil)
    }

    @Test(arguments: [
        (LocationState.notDetermined, "等待定位授权"),
        (.precise(nil), "正在获取当前位置"),
        (.precise(Coordinate(latitude: 0, longitude: 0)), "当前位置"),
    ])
    func originRowDescribesLocationProgress(state: LocationState, text: String) {
        let model = makeModel(routes: StubRouteProvider(direct: .failure(StubError())), locationState: state)
        #expect(model.originStatus == text)
    }

    /// 右上关闭或下拉退出搜索：清空关键词与结果，停在选点页。
    @Test func exitingSearchClearsQueryAndResultsAndStaysOnPicker() async {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: RecordingPlaceSearch(places: [destination]),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        model.destinationQuery = "公园"
        await model.search()
        #expect(model.searchResults.map(\.id) == [destination.id])

        model.exitSearch()

        #expect(model.destinationQuery.isEmpty)
        #expect(model.searchResults.isEmpty)
        #expect(!model.isSearching)
        #expect(model.page == .home)
        #expect(model.selectedPlace == nil)
    }

    /// 退出搜索时还在路上的那次搜索，回来后不能把结果填回去。
    @Test func searchStillInFlightWhenExitingDoesNotRefillResults() async {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: RecordingPlaceSearch(places: [destination]),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        model.destinationQuery = "公园"
        let pending = Task { await model.search() }
        await Task.yield()

        model.exitSearch()
        await pending.value

        #expect(model.searchResults.isEmpty)
        #expect(!model.isSearching)
    }

    @Test func searchRebiasesWhenManualOriginChangesOrIsCleared() async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = PlannerModel(planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
                                 placeSearch: search, preferences: isolatedPreferences(), locationState: .denied)
        model.destinationQuery = "公园"
        model.mapDidStop(at: origin)
        model.setManualOriginAtPin()
        model.mapDidStop(at: destination.coordinate)
        await model.search()
        #expect(search.lastNear == origin)
        model.setManualOriginAtPin()
        await model.search()
        #expect(search.lastNear == destination.coordinate)
        model.locationState = .precise(origin)
        model.clearManualOrigin()
        await model.search()
        #expect(search.lastNear == origin)
        #expect(search.queries.count == 3)
    }

    @Test func locationUpdatesRequireSystemAuthorization() {
        #expect(!LocationService.shouldUpdate(authorization: .denied))
        #expect(!LocationService.shouldUpdate(authorization: .notDetermined))
        #expect(LocationService.shouldUpdate(authorization: .authorizedWhenInUse))
        #expect(LocationService.shouldUpdate(authorization: .authorizedAlways))
    }

    @Test(arguments: [
        (LocationState.notDetermined, nil as String?),
        (.denied, "未开启定位"),
        (.restricted, "未开启定位"),
        (.servicesOff, "定位服务已关闭"),
        (.approximate(Coordinate(latitude: 0, longitude: 0)), "只开启了大致位置"),
    ])
    func cannotPlanWithoutPreciseLocation(state: LocationState, entryLabel: String?) async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20, locationState: state)

        #expect(model.page == .home)
        #expect(model.locationNotice?.entryLabel == entryLabel)
        await model.planning?.value
        #expect(model.plan == nil)
    }

    @Test func routePagePlansOnceCurrentLocationArrives() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20, locationState: .precise(nil))
        #expect(model.page == .calculating)
        #expect(model.locationNotice == nil)
        await model.planning?.value
        #expect(model.plan == nil)
        #expect(model.errorMessage == nil)

        model.locationState = .precise(origin)
        await model.planning?.value

        #expect(model.plan != nil)
    }

    @Test func locationStateChangeClearsBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value

        // 精确位置下坐标更新不算状态变化，批次保留。
        model.locationState = .precise(Coordinate(latitude: 0.0001, longitude: 0))
        #expect(model.plan != nil)

        model.locationState = .approximate(origin)
        #expect(model.plan == nil)
    }

    // MARK: - 默认值与记忆

    @Test func firstLaunchDefaultsToCyclingAtTwentyFourAndRunningAtSixMinutes() {
        let model = makeBareModel(preferences: isolatedPreferences())

        #expect(model.activity == .cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 24))

        model.chooseActivity(.running)

        #expect(model.pace == Pace(activity: .running, value: 6))
    }

    @Test func restoresActivityAndPaceAfterRelaunch() {
        let preferences = isolatedPreferences()
        let first = makeBareModel(preferences: preferences)
        first.chooseActivity(.running)
        first.choosePace(Pace(activity: .running, value: 5))

        let relaunched = makeBareModel(preferences: preferences)

        #expect(relaunched.activity == .running)
        // 配速不再跨启动记忆：始终是该运动的默认配速。
        #expect(relaunched.pace == Pace(activity: .running, value: 6))
    }

    @Test func choosingPaceSnapsToNearestPreset() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.chooseActivity(.running)
        model.choosePace(Pace(activity: .running, value: 5.25))
        #expect(model.pace == Pace(activity: .running, value: 5))
    }

    /// 切换运动方式：配速回到该方式的日常档（跑步 6:00、骑行 24），不沿用上次选的档。
    @Test func switchingActivityResetsPaceToDailyPreset() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.choosePace(Pace(activity: .cycling, value: 30))
        model.chooseActivity(.running)
        #expect(model.pace == Pace(activity: .running, value: 6))
        model.choosePace(Pace(activity: .running, value: 7))

        model.chooseActivity(.cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 24))

        // 点当前方式不改配速。
        model.choosePace(Pace(activity: .cycling, value: 30))
        model.chooseActivity(.cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 30))
    }

    @Test func rememberedPaceOutsidePresetsSnapsToNearest() {
        let preferences = isolatedPreferences()
        preferences.set("swimming", forKey: "activity")
        preferences.set(18.5, forKey: "pace.cycling")
        preferences.set(3.0, forKey: "pace.running")

        let model = makeBareModel(preferences: preferences)
        #expect(model.activity == .cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 24))

        model.chooseActivity(.running)
        #expect(model.pace == Pace(activity: .running, value: 6))
    }

    @Test func firstLaunchDefaultsToThirtyMinutes() {
        #expect(makeBareModel(preferences: isolatedPreferences()).durationMinutes == 30)
    }

    @Test func restoresExactChosenDurationAfterRelaunch() {
        let preferences = isolatedPreferences()
        makeBareModel(preferences: preferences).chooseDuration(37)
        #expect(makeBareModel(preferences: preferences).durationMinutes == 37)
    }

    @Test(arguments: [(721, 720), (241, 241), (105, 105), (5, 10), (72, 72), (73, 73)])
    func rememberedDurationIsClampedWithoutRounding(stored: Int, expected: Int) {
        let preferences = isolatedPreferences()
        preferences.set(stored, forKey: "duration")
        #expect(makeBareModel(preferences: preferences).durationMinutes == expected)
    }

    @Test func durationOutsideRangeCannotBeChosen() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.chooseDuration(9)
        model.chooseDuration(721)
        #expect(model.durationMinutes == 30)
        model.chooseDuration(720)
        #expect(model.durationMinutes == 720)
    }

    @Test(arguments: [(0, 10), (360, 10), (1_390, 24), (1_440, 24), (1_836, 31), (48_000, 800)] as [(Double, Int)])
    func floorRoundsDirectDurationUpToWholeMinute(seconds: Double, expected: Int) {
        #expect(TargetDuration.floor(directSeconds: seconds) == expected)
    }

    @Test func floorIgnoresFloatingPointNoiseAboveWholeMinute() {
        #expect(TargetDuration.floor(directSeconds: 1_440.000_000_1) == 24)
    }

    @Test(arguments: [(45, "45 分钟"), (60, "1 小时"), (95, "1 小时 35 分"), (120, "2 小时"), (720, "12 小时")] as [(Int, String)])
    func durationLabelSwitchesToHoursFromSixtyMinutes(minutes: Int, expected: String) {
        #expect(TargetDuration.label(minutes) == expected)
    }

    @Test(arguments: [
        (10, "0小时10分钟"),
        (30, "0小时30分钟"),
        (59, "0小时59分钟"),
        (60, "1小时00分钟"),
        (65, "1小时05分钟"),
        (599, "9小时59分钟"),
        (600, "10小时00分钟"),
        (720, "12小时00分钟")
    ] as [(Int, String)])
    func durationOdometerFormatsFixedHourAndTwoDigitMinutes(minutes: Int, expected: String) {
        #expect(DurationOdometer.formatted(minutes) == expected)
    }

    @Test func durationOdometerHoldsHigherDigitsStillUntilCarryZone() {
        // 非进位区间：十位与小时位完全静止，避免无谓晃动；仅个位随小数推进。
        let midTen = DurationOdometer(minutes: 34.6)
        #expect(midTen.hourTensExpansion == 0)
        #expect(midTen.hourOnes == 0)
        #expect(midTen.minuteTens == 3)
        #expect(abs(midTen.minuteOnes - 34.6) < 1e-9)

        // 59 → 60 跨整点进位：小时个位、分钟十位（5→0）、分钟个位（9→0）同步推进且在 60.0 处连续衔接。
        let carryingHour = DurationOdometer(minutes: 59.5)
        #expect(abs(carryingHour.hourOnes - 0.5) < 1e-9)
        #expect(abs(carryingHour.minuteTens - 5.5) < 1e-9)
        #expect(abs(carryingHour.minuteOnes - 59.5) < 1e-9)

        let exactHour = DurationOdometer(minutes: 60.0)
        #expect(exactHour.hourOnes == 1)
        #expect(DurationOdometer.digit(for: Int(exactHour.minuteTens), radix: 6) == 0)
        #expect(DurationOdometer.digit(for: Int(exactHour.minuteOnes), radix: 10) == 0)

        // 599 → 600 跨 10 小时：小时十位槽位在最后 1 分钟内平滑从 0 展开到 1。
        #expect(DurationOdometer(minutes: 599.0).hourTensExpansion == 0)
        #expect(abs(DurationOdometer(minutes: 599.5).hourTensExpansion - 0.5) < 1e-9)
        #expect(DurationOdometer(minutes: 600.0).hourTensExpansion == 1)
        #expect(DurationOdometer(minutes: 720.0).hourTensExpansion == 1)
    }

    @Test func durationOdometerTrailStaysCrispAtSlowSpeedAndSaturatesAtHighSpeed() {
        #expect(DurationOdometer.trailRadius(for: 0) == 0)
        #expect(DurationOdometer.trailRadius(for: 3.0) == 0)
        let medium = DurationOdometer.trailRadius(for: 20)
        let fast = DurationOdometer.trailRadius(for: 120)
        #expect(medium > 0)
        #expect(fast > medium)
        #expect(fast <= 10.0)
    }

    @Test func durationArcTickStylePeaksAtCenterAndHighlightsSelectedSide() {
        let centerRest = DurationArcTickStyle.resolve(minute: 32, delta: 0, waveEnergy: 0, reduceMotion: false)
        let centerActive = DurationArcTickStyle.resolve(minute: 32, delta: 0, waveEnergy: 1, reduceMotion: false)
        let near = DurationArcTickStyle.resolve(minute: 34, delta: 2, waveEnergy: 0, reduceMotion: false)
        let farSelected = DurationArcTickStyle.resolve(minute: 18, delta: -14, waveEnergy: 0, reduceMotion: false)
        let farUnselected = DurationArcTickStyle.resolve(minute: 46, delta: 14, waveEnergy: 0, reduceMotion: false)

        // 波峰在中心指针最高，按住/滑动时进一步隆起，向两侧平滑回落。
        #expect(centerActive.outerLift > centerRest.outerLift)
        #expect(centerRest.outerLift > near.outerLift)
        #expect(near.outerLift > farUnselected.outerLift)
        // 同级刻度下，指针左侧（已选区间）比右侧（未选区间）更清晰明亮。
        #expect(farSelected.opacity > farUnselected.opacity)
    }

    @Test func durationOdometerViewMaintainsConstantLayoutSizeAcrossZeroToNineHours() {
        let font = Font.system(size: 52, weight: .bold).monospacedDigit()
        let samples: [Double] = [10, 30, 59, 59.5, 60, 65, 95, 599]
        let sizes = samples.map { minutes -> CGSize in
            let host = UIHostingController(rootView: DurationOdometerView(targetMinutes: minutes, numberFont: font))
            return host.sizeThatFits(in: CGSize(width: 400, height: 120))
        }
        let baseline = sizes[0]
        for size in sizes.dropFirst() {
            #expect(abs(size.width - baseline.width) < 0.01)
            #expect(abs(size.height - baseline.height) < 0.01)
        }

        let tenHoursHost = UIHostingController(rootView: DurationOdometerView(targetMinutes: 600, numberFont: font))
        let tenHoursSize = tenHoursHost.sizeThatFits(in: CGSize(width: 400, height: 120))
        #expect(tenHoursSize.width > baseline.width)
        #expect(abs(tenHoursSize.height - baseline.height) < 0.01)
    }

    @Test func changingDurationClearsBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.plan != nil)

        model.chooseDuration(20)
        #expect(model.plan != nil)

        model.chooseDuration(45)
        #expect(model.plan == nil)
    }

    // MARK: - 绕圈

    @Test func choosingPlaceNearOriginPlansLoopSnappedToOrigin() async {
        // 直达请求会失败：绕圈不应发直达请求。
        let routes = StubRouteProvider(
            direct: .failure(StubError()),
            detours: [.success(route(row: 1, meters: 5_000)), .success(route(row: 2, meters: 5_100)), .success(route(row: 3, meters: 4_900))]
        )
        let near = Place.pin(at: Coordinate(latitude: 0.001, longitude: 0))
        let model = makeModel(routes: routes, durationMinutes: 30, place: near)

        await model.planning?.value

        #expect(model.isLoop)
        #expect(model.selectedPlace?.coordinate == origin)
        #expect(model.durationFloor == 10)
        #expect(model.durationMinutes == 30)
        #expect(routes.detourRequestCount == 3)
        #expect(model.plan?.match == .matched)
        #expect(model.navigationContext?.destination.coordinate == origin)
        #expect(model.errorMessage == nil)
    }

    @Test func loopDurationFloorIsTenMinutes() async {
        let routes = StubRouteProvider(direct: .failure(StubError()), detours: [.success(route(row: 1, meters: 1_700))])
        let near = Place.pin(at: Coordinate(latitude: 0.0005, longitude: 0))
        let model = makeModel(routes: routes, durationMinutes: 10, place: near)

        await model.planning?.value

        #expect(model.durationFloor == 10)
        #expect(model.durationMinutes == 10)
        #expect(model.durationAdjustmentNotice == nil)
    }

    /// 只有「大头针这里」算绕圈：离你 24 米的具体地点也按「去某地」规划。
    @Test func namedPlaceNearOriginIsPointToPoint() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 120)), detours: [.success(route(row: 1, meters: 5_000))])
        let shop = Place(id: "shop", name: "便利店", subtitle: "", coordinate: Coordinate(latitude: 0.0002, longitude: 0))
        let model = makeModel(routes: routes, place: shop)

        await model.planning?.value

        #expect(!model.isLoop)
        #expect(!model.isLoopCandidate(shop) || !shop.canBeLoop)
        #expect(model.selectedPlace?.coordinate == shop.coordinate)
        #expect(model.placeDetail(shop).hasPrefix("离你"))
    }

    @Test func pickerRowsHaveNoDistanceWithoutOrigin() {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(nil)
        )
        #expect(model.distanceDescription(to: destination) == nil)
    }

    @Test func mapMovesOffPickerDoNotLeaveLocatingStuck() async {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        model.mapDidStop(at: origin)
        model.choose(model.pinPlace)
        #expect(model.page == .settings)

        // 不在选点页：镜头移动不算大头针在动。
        model.mapWillMove()
        model.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.7))
        #expect(!model.isPinMoving)
    }

    // MARK: - 运动设置页的终点针

    @Test func settingsPageMarksDestinationWithPin() {
        let model = PlannerModel(placeSearch: StubPlaceSearch(), preferences: isolatedPreferences(),
                                 locationState: .precise(origin))
        #expect(model.destinationPinCoordinate == nil)

        model.choose(destination)

        #expect(model.page == .settings)
        #expect(model.destinationPinCoordinate == destination.coordinate)
    }

    @Test func destinationPinLeavesWithSettingsPage() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        model.choose(destination)

        model.backToHome()
        #expect(model.page == .home)
        #expect(model.destinationPinCoordinate == nil)

        model.choose(destination)
        model.confirmSettings()
        #expect(model.page == .calculating)
        #expect(model.destinationPinCoordinate == nil)
        model.cancelCalculation()
    }

    @Test func destinationPinWaitsForLoopOrigin() {
        // 最近使用里的绕圈记录在位置到达前没有可信坐标：不放针，与终点圆点一致。
        let model = PlannerModel(placeSearch: StubPlaceSearch(), preferences: isolatedPreferences(),
                                 locationState: .precise(nil))
        let loop = Place.loopRecord(at: destination.coordinate)
        model.choose(loop)
        #expect(model.page == .settings)
        #expect(model.destinationPinCoordinate == nil)

        model.locationState = .precise(origin)
        #expect(model.destinationPinCoordinate == origin)
    }

    @Test func navigationLogLinesAreReplayable() {
        #expect(NavigationLog.routeLines([
            Coordinate(latitude: 31.2, longitude: 121.4),
            Coordinate(latitude: 31.2001234, longitude: 121.4005678)
        ]) == ["ZZROUTE 1/1 31.200000,121.400000 31.200123,121.400568"])

        // 60 个点：25 + 25 + 10，三行，按顺序覆盖所有点，每行远小于 1 KB。
        let many = (0..<60).map { Coordinate(latitude: 31 + Double($0) * 0.001, longitude: 121.123456) }
        let lines = NavigationLog.routeLines(many)
        #expect(lines.count == 3)
        #expect(lines.map { $0.split(separator: " ")[1] } == ["1/3", "2/3", "3/3"])
        #expect(lines.map { $0.split(separator: " ").count - 2 } == [25, 25, 10])
        #expect(lines[1].split(separator: " ")[2] == "31.025000,121.123456")
        #expect(lines.allSatisfy { $0.utf8.count < 1_000 })
        let replayed = lines.flatMap { $0.split(separator: " ").dropFirst(2) }
        #expect(replayed.count == 60)
        #expect(replayed.last == "31.059000,121.123456")
        #expect(NavigationLog.updateLine(travelled: 12.4, remaining: 1_336, far: false, state: .navigating)
            == "ZZNAV travelled=12 remaining=1336 far=false state=navigating")
    }

    // MARK: - 等待位置（isAwaitingOrigin）

    @Test func pinPreservesDroppedDestinationWhileWaitingForPreciseOrigin() async {
        let model = PlannerModel(planner: RoutePlanner(routing: StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)))),
                                 placeSearch: StubPlaceSearch(), preferences: isolatedPreferences(),
                                 locationState: .precise(nil))
        model.mapDidStop(at: destination.coordinate)
        model.choose(model.pinPlace)
        #expect(model.page == .settings)
        #expect(!model.canConfirmSettings)
        model.locationState = .precise(origin)
        await model.floorTask?.value
        #expect(model.canConfirmSettings)
        #expect(model.selectedPlace?.coordinate == destination.coordinate)
    }

    @Test func deniedLocationCanPlanFromManualStartButCannotNavigate() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_500)))
        let model = makeHomeModel(routes: routes, locationState: .denied)
        #expect(!model.canSetManualOrigin)
        model.mapDidStop(at: origin)
        model.setManualOriginAtPin()
        #expect(model.origin == origin)
        #expect(model.preciseOrigin == nil)
        model.mapDidStop(at: destination.coordinate)
        model.choose(model.pinPlace)
        await model.floorTask?.value
        #expect(model.canConfirmSettings)
        #expect(model.selectedPlace?.coordinate == destination.coordinate)
        model.confirmSettings()
        await model.planning?.value
        // 能算出路线但不能直接出发：同一张卡片说明原因，不进导航。
        #expect(model.page == .failed)
        #expect(model.errorMessage == "实时导航需要精确位置")
        #expect(model.departureCount == 0)
    }

    /// 定时往返已删除：旧版存下的模式与出发记录启动时按原始字符串识别，模式回到去某地，出发记录丢掉，其余偏好不动。
    @Test func storedTimedTripPreferencesMigrateToDestinationAtLaunch() throws {
        let preferences = isolatedPreferences()
        preferences.set("running", forKey: "activity")
        preferences.set(45, forKey: "duration")
        preferences.set("timedTrip", forKey: "plannerMode")
        let json = try #require(String(
            data: JSONEncoder().encode(LastDeparture(mode: .loop, activity: .running, minutes: 42, paceValue: 6, place: nil)),
            encoding: .utf8
        ))
        #expect(json.contains("\"loop\""))
        preferences.set(Data(json.replacingOccurrences(of: "\"loop\"", with: "\"timedTrip\"").utf8), forKey: "mapKitLastDeparture")

        let model = makeBareModel(preferences: preferences)

        #expect(model.mode == .destination)
        #expect(model.lastDeparture == nil)
        #expect(preferences.object(forKey: "plannerMode") == nil)
        #expect(preferences.object(forKey: "mapKitLastDeparture") == nil)
        #expect(model.activity == .running)
        #expect(preferences.object(forKey: "duration") as? Int == 45)
    }

    @Test func legacyCoordinateRecordsAreNotReusedButLoopShortcutAndSettingsSurvive() throws {
        let preferences = isolatedPreferences()
        preferences.set("running", forKey: "activity")
        preferences.set(true, forKey: "amapServiceConsent")
        preferences.set(try JSONEncoder().encode([destination, Place.loopRecord(at: destination.coordinate)]), forKey: "recentPlaces")
        preferences.set(try JSONEncoder().encode(LastDeparture(mode: .loop, activity: .running, minutes: 42, paceValue: 6, place: destination)), forKey: "lastDeparture")
        let model = PlannerModel(preferences: preferences)
        #expect(model.lastDeparture?.minutes == 42)
        #expect(model.lastDeparture?.place == nil)
        #expect(model.recentPlaces.count == 1)
        #expect(model.recentPlaces.first?.isLoopRecord == true)
        #expect(model.recentPlaces.first?.coordinate != destination.coordinate)
        #expect(preferences.object(forKey: "lastDeparture") == nil)
        #expect(preferences.object(forKey: "recentPlaces") == nil)
        #expect(preferences.string(forKey: "activity") == "running")
    }

    @Test func deniedLocationStillTracksPinMovement() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .denied
        )
        #expect(model.locationNotice?.entryLabel == "未开启定位")
        model.mapWillMove()
        #expect(model.isLocatingPin)
        model.mapDidStop(at: center)
        #expect(!model.isLocatingPin)
    }

    @Test func choosingDestinationKeepsSearchQueryAndClearsBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        model.destinationQuery = "星巴克"

        model.choose(Place(id: "other", name: "星巴克", subtitle: "", coordinate: Coordinate(latitude: 0.01, longitude: 0.01)))

        #expect(model.destinationQuery == "星巴克")
        #expect(model.selectedPlace?.id == "other")
        #expect(model.plan == nil)
        #expect(model.page == .settings)
    }

    @Test func choosingDestinationPlansWithoutPressingAnything() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)

        await model.planning?.value

        #expect(model.page == .home)
        #expect(model.plan?.recommended.distanceMeters == 5_000)
        #expect(model.isPlanning == false)
    }

    @Test func changingParametersWhileCalculatingReplans() async {
        // 跑步 6 分/公里：5 公里直达 30 分钟，期望 20 分钟只有直达。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        #expect(model.page == .calculating)

        // 算路中改为 7 分/公里：旧规划作废，重新算 35 分钟。
        model.choosePace(Pace(activity: .running, value: 7))
        #expect(model.plan == nil)
        #expect(model.isPlanning)
        await model.planning?.value
        #expect(model.plan?.recommended.durationSeconds.rounded() == 2_100)

        // 改为骑行 24 公里/小时：5 公里 750 秒。
        model.chooseActivity(.cycling)
        await replan(model)
        #expect(model.plan?.recommended.durationSeconds.rounded() == 750)

        model.chooseDuration(45)
        #expect(model.plan == nil)
        await replan(model)
        #expect(model.plan != nil)
        #expect(model.errorMessage == nil)
    }

    @Test func slowStaleResultIsDiscardedWhenNewerPlanFinishesFirst() async {
        // 跑步请求慢且不理会取消，骑行请求立即返回。
        let routes = ActivityRouteProvider(slow: .running, meters: [.running: 5_000, .cycling: 10_000])
        let model = makeModel(provider: routes, durationMinutes: 20)
        let stale = model.planning

        model.chooseActivity(.cycling)
        await model.planning?.value
        #expect(model.plan?.recommended.distanceMeters == 10_000)

        await stale?.value
        #expect(model.plan?.recommended.distanceMeters == 10_000)
        #expect(model.isPlanning == false)
    }

    @Test func closingRoutePageCancelsPlanning() async {
        let routes = ActivityRouteProvider(slow: .running, meters: [.running: 5_000])
        let model = makeModel(provider: routes, durationMinutes: 20)
        let pending = model.planning
        #expect(model.isPlanning)

        model.closeRoutePage()
        await pending?.value

        #expect(model.page == .home)
        #expect(model.plan == nil)
        #expect(model.isPlanning == false)
    }

    @Test func departureRequiresBeingNearRouteStart() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        let candidate = try! #require(model.plan?.recommended)
        #expect(model.departureUnavailableReason(for: candidate) == nil)
        #expect(model.navigationContext(for: candidate)?.route == candidate)

        // 向北约 330 米。
        model.locationState = .precise(Coordinate(latitude: 0.003, longitude: 0))
        #expect(model.departureUnavailableReason(for: candidate) == "离路线起点超过 200 米")
    }

    @Test func startsOnPickerPage() {
        let model = makeBareModel(preferences: isolatedPreferences())
        #expect(model.page == .home)
    }

    /// 下滑关闭运动设置：回到未选中的选点页，搜索词保留。
    @Test func closingRoutePageReturnsToUnselectedPickerAndKeepsQuery() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        model.destinationQuery = "终点"
        await model.planning?.value
        #expect(model.plan != nil)

        model.closeRoutePage()

        #expect(model.page == .home)
        #expect(model.plan == nil)
        #expect(model.selectedPlace == nil)
        #expect(model.destinationQuery == "终点")
    }

    @Test(arguments: [LocationState.approximate(nil), .denied, .restricted, .servicesOff])
    func placesAreNotChoosableWithoutPreciseLocation(state: LocationState) {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: state
        )

        #expect(model.canChooseDestination == false)
        #expect(model.locationNotice != nil)

        model.choose(destination)

        #expect(model.page == .home)
        #expect(model.selectedPlace == nil)
    }

    @Test func placesAreChoosableWithPreciseLocation() {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        #expect(model.canChooseDestination)
        #expect(model.locationNotice == nil)
    }

    // MARK: - 时长下限

    @Test func raisesRememberedDurationToFloorWithoutWritingBack() async {
        // 跑步 6 分/公里：直达 5.1 公里 = 30.6 分钟，向上取整到 31 分钟。记忆值 20。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeModel(routes: routes, durationMinutes: 20)

        await model.planning?.value

        #expect(model.durationFloor == 31)
        #expect(model.durationMinutes == 31)
        #expect(model.durationAdjustmentNotice == "你设的 20 分钟走不到这里，已按直达时长调整为 31 分钟。")
        #expect(model.store.duration == 20)
        #expect(model.errorMessage == nil)
        #expect(model.plan != nil)
        #expect(model.navigationContext?.targetDurationSeconds == 1_860.0)
    }

    @Test func manualDurationChoiceWritesBackWithoutChangingRoutingFloor() async {
        // 直达 5.1 公里 = 30.6 分钟，下限 31。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.durationMinutes == 31)
        #expect(model.store.duration == 20)

        model.chooseDuration(50)
        await replan(model)
        #expect(model.durationMinutes == 50)
        #expect(model.store.duration == 50)
        #expect(model.navigationContext?.targetDurationSeconds == 3_000.0)
    }

    @Test func noNoticeWhenRememberedDurationIsAboveFloor() async {
        // 直达 1 公里 = 6 分钟，下限 10；记忆值 30 保持不变。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)))
        let model = makeModel(routes: routes, durationMinutes: 30)
        await model.planning?.value

        #expect(model.durationFloor == 10)
        #expect(model.durationMinutes == 30)
        #expect(model.durationAdjustmentNotice == nil)
    }

    @Test func changingPaceOrActivityRecomputesFloor() async {
        // 直达 5 公里。跑步 6 分/公里 = 30 分钟，下限 30；记忆值 20。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.durationFloor == 30)
        #expect(model.durationMinutes == 30)

        // 7 分/公里 = 35 分钟，下限 35。
        model.choosePace(Pace(activity: .running, value: 7))
        await replan(model)
        #expect(model.durationFloor == 35)
        #expect(model.durationMinutes == 35)
        #expect(model.durationAdjustmentNotice == "你设的 20 分钟走不到这里，已按直达时长调整为 35 分钟。")
        #expect(model.navigationContext?.targetDurationSeconds == 2_100.0)

        // 骑行 24 公里/小时 = 12.5 分钟，下限 13，低于记忆值：不再提示。
        model.chooseActivity(.cycling)
        await replan(model)
        #expect(model.durationFloor == 13)
        #expect(model.durationMinutes == 20)
        #expect(model.durationAdjustmentNotice == nil)
        #expect(model.store.duration == 20)
    }

    // MARK: - 运动设置页的最短时间

    @Test func settingsFetchesShortestTimeWithoutRewritingRememberedDuration() async {
        // 跑步 6 分/公里：直达 5.1 公里 = 30.6 分钟 → 最短 31 分钟；记忆值 20。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 20)
        #expect(model.settingsFloor == .loading)
        #expect(!model.canConfirmSettings)
        #expect(!model.canAdjustDuration)
        #expect(model.durationRangeText == "正在算最短时间…")

        await model.floorTask?.value

        #expect(model.settingsFloor == .ready(31))
        #expect(model.settingsDuration == 31)
        #expect(model.canConfirmSettings)
        #expect(model.canAdjustDuration)
        #expect(model.durationRangeText == nil)
        #expect(model.settingsSubtitle == nil)
        #expect(model.rememberedDuration == 20)
        #expect(model.store.duration == 20)
    }

    @Test func settingsKeepsRememberedDurationAboveShortestTime() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 45)
        await model.floorTask?.value
        #expect(model.settingsFloor == .ready(10))
        #expect(model.settingsDuration == 45)
    }

    @Test func failedShortestTimeFallsBackToTenMinutesAndAllowsStart() async {
        let routes = StubRouteProvider(direct: .failure(StubError()))
        let model = makeSettingsModel(routes: routes, durationMinutes: 20)
        await model.floorTask?.value
        #expect(model.settingsFloor == .unavailable)
        #expect(model.settingsMinimum == 10)
        #expect(model.settingsDuration == 20)
        #expect(model.canConfirmSettings)
        #expect(model.canAdjustDuration)
    }

    @Test func shortestTimeOverTwelveHoursLocksRuler() async {
        // 跑步 6 分/公里：直达 130 公里 = 780 分钟。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 130_000)))
        let model = makeSettingsModel(routes: routes)
        await model.floorTask?.value
        #expect(model.settingsDuration == 780)
        #expect(!model.canAdjustDuration)
        #expect(model.canConfirmSettings)
        #expect(model.durationRangeText == "直达也要 13 小时，已超过 12 小时")
    }

    @Test func loopUsesTenMinuteFloorWithoutRequest() {
        let routes = StubRouteProvider(direct: .failure(StubError()))
        let model = makeSettingsModel(routes: routes, place: Place.pin(at: Coordinate(latitude: 0.001, longitude: 0)))
        #expect(model.settingsFloor == .ready(10))
        #expect(model.settingsSubtitle == "家门口绕圈")
        #expect(model.canConfirmSettings)
        #expect(routes.directRequestCount == 0)
    }

    @Test func changingActivityRefetchesShortestTime() async {
        // 直达 5 公里：跑步 30 分钟，骑行 12.5 → 13 分钟。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 10)
        await model.floorTask?.value
        #expect(model.settingsFloor == .ready(30))

        model.chooseActivity(.cycling)
        #expect(model.settingsFloor == .loading)
        await model.floorTask?.value
        #expect(model.settingsFloor == .ready(13))
        #expect(routes.directRequestCount == 2)
    }

    @Test func startReusesPrefetchedDirectRoute() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 20)
        await model.floorTask?.value
        #expect(routes.directRequestCount == 1)

        model.confirmSettings()
        #expect(model.durationMinutes == 31)
        await model.planning?.value

        #expect(routes.directRequestCount == 1)
        #expect(model.durationFloor == 31)
        #expect(model.plan != nil)
    }

    @Test func startAfterActivityChangeDoesNotReuseStaleRoute() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 10)
        await model.floorTask?.value
        // 切换后新请求还没回来就点开始（模型层允许）：规划自己重新请求。
        model.chooseActivity(.cycling)
        model.confirmSettings()
        await model.planning?.value
        // 复用旧结果会得到跑步的 30 分钟。
        #expect(model.durationFloor == 13)
    }

    @Test func originDriftOverTwoHundredMetersRefetchesShortestTime() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 20)
        await model.floorTask?.value
        #expect(routes.directRequestCount == 1)

        // 约 111 米：不重算。
        model.locationState = .precise(Coordinate(latitude: 0.001, longitude: 0))
        await model.floorTask?.value
        #expect(routes.directRequestCount == 1)

        // 约 333 米：重算，期间保留旧下限、刻度尺仍可拖。
        routes.direct = .success(route(row: 0, meters: 6_000))
        model.locationState = .precise(Coordinate(latitude: 0.003, longitude: 0))
        #expect(model.settingsFloor == .ready(31))
        #expect(model.canAdjustDuration)
        await model.floorTask?.value
        #expect(routes.directRequestCount == 2)
        #expect(model.settingsFloor == .ready(36))
    }

    @Test func leavingSettingsCancelsShortestTime() async {
        let model = makeSettingsModel(provider: HangingRouteProvider())
        #expect(model.settingsFloor == .loading)
        model.backToHome()
        await model.floorTask?.value
        #expect(model.settingsFloor == .unavailable)
    }

    // MARK: - R1 首页重做：页面状态

    private func makeHomeModel(
        routes: any RouteProvider,
        locationState: LocationState = .precise(Coordinate(latitude: 0, longitude: 0)),
        search: any PlaceSearching = StubPlaceSearch(),
        planTimeout: Duration? = nil,
        pinNameTimeout: Duration = .seconds(5)
    ) -> PlannerModel {
        PlannerModel(
            planner: RoutePlanner(routing: routes), placeSearch: search,
            preferences: isolatedPreferences(), locationState: locationState,
            planTimeout: planTimeout, pinNameDelay: .zero, pinNameTimeout: pinNameTimeout
        )
    }

    @Test func pageWalksHomeSettingsCalculatingFailedAndRetryBackToCalculating() async {
        let routes = StubRouteProvider(direct: .failure(StubError()))
        let model = makeHomeModel(routes: routes)
        #expect(model.page == .home)

        model.choose(destination)
        #expect(model.page == .settings)

        model.confirmSettings()
        #expect(model.page == .calculating)
        #expect(model.isPlanning)

        await model.planning?.value
        #expect(model.page == .failed)
        #expect(model.errorMessage == "替身路线服务失败")
        #expect(model.isPlanning == false)

        routes.direct = .success(route(row: 0, meters: 5_000))
        model.retry()
        #expect(model.page == .calculating)
        #expect(model.errorMessage == nil)
        await model.planning?.value
        #expect(model.plan != nil)
    }

    @Test func successKeepsNavigationContextAndLeavesCalculating() async throws {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeHomeModel(routes: routes)
        model.choose(destination)
        model.confirmSettings()
        #expect(model.planTimeoutTask == nil)
        let planning = try #require(model.planning)
        await planning.value

        #expect(model.page == .home)
        #expect(model.errorMessage == nil)
        #expect(model.navigationContext?.destination.id == destination.id)
        #expect(model.navigationContext?.route.distanceMeters == 5_000)
    }

    @Test func cancelCalculationReturnsToSettingsKeepingPlaceSportAndDuration() async {
        let routes = ActivityRouteProvider(slow: .running, meters: [.running: 5_000])
        let model = makeHomeModel(routes: routes)
        model.chooseActivity(.running)
        model.chooseDuration(45)
        model.choose(destination)
        model.confirmSettings()
        let pending = model.planning
        #expect(model.page == .calculating)

        model.cancelCalculation()

        #expect(model.page == .settings)
        #expect(model.selectedPlace == destination)
        #expect(model.activity == .running)
        #expect(model.durationMinutes == 45)
        #expect(model.isPlanning == false)
        #expect(model.errorMessage == nil)
        #expect(pending?.isCancelled == true)
        await pending?.value
        #expect(model.page == .settings)
        #expect(model.plan == nil)
    }

    @Test func cancelAfterTheRouteArrivedButBeforeDepartingReturnsToSettings() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeHomeModel(routes: routes)
        model.choose(destination)
        model.confirmSettings()
        await model.planning?.value
        #expect(model.page == .home)

        model.cancelCalculation()

        #expect(model.page == .settings)
        #expect(model.selectedPlace == destination)
        #expect(model.plan == nil)
    }

    @Test func planTimeoutMovesToFailedAndCancelsInFlightPlan() async throws {
        let model = makeHomeModel(routes: HangingRouteProvider(), planTimeout: .milliseconds(40))
        model.choose(destination)
        model.confirmSettings()
        let inFlight = try #require(model.planning)
        let timeout = try #require(model.planTimeoutTask)
        #expect(model.page == .calculating)

        await timeout.value

        #expect(model.page == .failed)
        #expect(model.errorMessage == AppError.planTimedOut.localizedDescription)
        #expect(inFlight.isCancelled)
        #expect(model.isPlanning == false)
        #expect(model.plan == nil)
        #expect(model.planTimeoutTask == nil)
    }

    @Test func backToHomeKeepsChosenPlaceAndDuration() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        model.chooseDuration(50)
        model.choose(destination)
        model.backToHome()
        #expect(model.page == .home)
        #expect(model.selectedPlace == destination)
        #expect(model.durationMinutes == 50)
    }

    @Test func retryOnlyWorksFromFailed() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        model.retry()
        #expect(model.page == .home)
        #expect(model.planning == nil)
    }

    // MARK: - R1 首页重做：大头针下的地址

    @Test func pinAddressResolvesToTheReverseGeocodedName() async {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  search: StubPinSearch(.success("人民路 1 号")))
        #expect(model.pinAddress == .resolving)
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        model.mapDidStop(at: center)
        #expect(model.pinAddress == .resolving)

        await model.updatePinName()

        #expect(model.pinAddress == .resolved("人民路 1 号"))
        #expect(model.pinPlace.name == "人民路 1 号")
    }

    @Test func pinAddressFallsBackToCoordinateWhenGeocodingFails() async {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  search: StubPinSearch(.failure(StubError())))
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        model.mapDidStop(at: center)

        await model.updatePinName()

        #expect(model.pinAddress == .failed(center))
    }

    @Test func pinAddressKeepsShownTextWhileDraggingAndChangesWhenMapSettles() async {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  search: StubPinSearch(.success("甲路")))
        model.mapDidStop(at: Coordinate(latitude: 31.2, longitude: 121.4))
        await model.updatePinName()
        #expect(model.pinAddress == .resolved("甲路"))

        model.mapWillMove()
        #expect(model.pinAddress == .resolved("甲路"))

        model.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.5))
        #expect(model.pinAddress == .resolving)
    }

    @Test func pinNameRequestFailureAlertsOncePerPickerVisit() async {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  search: StubPinSearch(.failure(StubError())))
        model.mapDidStop(at: Coordinate(latitude: 31.2, longitude: 121.4))
        await model.updatePinName()
        #expect(model.errorMessage != nil)

        model.errorMessage = nil  // 用户点了「好」
        model.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.5))
        await model.updatePinName()
        #expect(model.pinAddress == .failed(Coordinate(latitude: 31.3, longitude: 121.5)))
        #expect(model.errorMessage == nil)
    }

    @Test func pinNameTimeoutCountsAsRequestFailure() async {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  search: StubHangingPinSearch(), pinNameTimeout: .zero)
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        model.mapDidStop(at: center)

        await model.updatePinName()

        #expect(model.pinAddress == .failed(center))
        #expect(model.errorMessage != nil)
    }

    @Test func coordinateTextIsFourDecimalsAndSpokenTextTwo() {
        let point = Coordinate(latitude: 31.2304, longitude: 121.4737)
        #expect(Formatting.coordinate(point) == "31.2304, 121.4737")
        #expect(Formatting.spokenCoordinate(point) == "31.23, 121.47")
    }

    // MARK: - R1 首页重做：最近与估算

    @Test func homeRecentsAreAtMostThreeInOrderAndNeverLoopRecords() {
        let model = makeBareModel(preferences: isolatedPreferences())
        func place(_ id: String, _ lat: Double) -> Place {
            Place(id: id, name: id, subtitle: "\(id)路", coordinate: Coordinate(latitude: lat, longitude: 1))
        }
        model.recordRecent(place("a", 1))
        model.recordRecent(place("b", 2))
        model.recordRecent(Place.loopRecord(at: Coordinate(latitude: 5, longitude: 5)))
        model.recordRecent(place("c", 3))
        model.recordRecent(place("d", 4))

        #expect(model.homeRecents.map(\.id) == ["d", "c", "b"])
        #expect(model.homeRecents.allSatisfy { !$0.isLoopRecord })
        #expect(model.recentPlaces.count == 5)
    }

    @Test func homeRecentsAreEmptyWhenOnlyLoopRecordsExist() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.recordRecent(Place.loopRecord(at: Coordinate(latitude: 5, longitude: 5)))
        #expect(model.homeRecents.isEmpty)
    }

    // MARK: - 1.3 首页与搜索：一处入口一个动作

    @Test func recentsSkipPinWithoutSpecificName() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        model.mapDidStop(at: Coordinate(latitude: 1, longitude: 1))

        model.recordRecent(model.pinPlace)
        #expect(model.recentPlaces.isEmpty)

        model.recordRecent(Place.pin(at: Coordinate(latitude: 1, longitude: 1), name: "人民路 1 号"))
        #expect(model.recentPlaces.map(\.name) == ["人民路 1 号"])
    }

    @Test func recentDetailIsTheAddressAndMissingWhenEmpty() {
        let withAddress = Place(id: "a", name: "人民公园", subtitle: "南京西路 231 号", coordinate: Coordinate(latitude: 1, longitude: 1))
        let crampedAddress = Place(id: "b", name: "人民公园", subtitle: "   ", coordinate: Coordinate(latitude: 1, longitude: 1))
        let noAddress = Place(id: "c", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 1, longitude: 1))
        #expect(withAddress.recentDetail == "南京西路 231 号")
        #expect(crampedAddress.recentDetail == nil)
        #expect(noAddress.recentDetail == nil)
    }

    @Test func homeRecentsHideStoredEntriesWithoutSpecificName() {
        let preferences = isolatedPreferences()
        RecentPlaces.save([
            Place(id: "recent-1.0,1.0", name: Place.unnamedPinName, subtitle: "", coordinate: Coordinate(latitude: 1, longitude: 1)),
            Place(id: "park", name: "人民公园", subtitle: "南京西路", coordinate: Coordinate(latitude: 2, longitude: 1)),
        ], to: preferences)

        let model = makeBareModel(preferences: preferences)

        #expect(model.homeRecents.map(\.id) == ["park"])
    }

    @Test func choosingSearchResultMovesPinAndStaysOnPicker() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        let park = Place(id: "park", name: "人民公园", subtitle: "南京西路", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.mapDidStop(at: origin)
        model.destinationQuery = "公园"
        model.searchResults = [park]

        model.focus(park)

        #expect(model.page == .home)
        #expect(model.selectedPlace == nil)
        #expect(model.pinPlace == park)
        #expect(model.pinAddress == .resolved("人民公园"))
        #expect(model.destinationQuery.isEmpty)
        #expect(model.searchResults.isEmpty)
    }

    @Test func pinKeepsSearchResultWhenMapSettlesOnIt() async {
        // 反向地理编码给不出名字：若被它覆盖，地址行会退成坐标。
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        let park = Place(id: "park", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.mapDidStop(at: origin)
        model.focus(park)

        model.mapWillMove()
        // 地图坐标往返换算后落点有亚米级误差。
        model.mapDidStop(at: Coordinate(latitude: 0.020_005, longitude: 0.01))
        await model.updatePinName()

        #expect(model.pinPlace == park)
        #expect(model.pinAddress == .resolved("人民公园"))
        #expect(model.canChoosePin)
    }

    @Test func draggingAwayFromSearchResultGoesBackToPlainPin() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        let park = Place(id: "park", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.focus(park)

        model.mapWillMove()
        let elsewhere = Coordinate(latitude: 0.03, longitude: 0.01)
        model.mapDidStop(at: elsewhere)

        #expect(model.pinPlace.isPin)
        #expect(model.pinPlace.coordinate == elsewhere)
        #expect(model.pinAddress == .resolving)
    }

    @Test func goHereAfterSearchOpensSettingsForSearchResult() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        let park = Place(id: "park", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.focus(park)

        model.choose(model.pinPlace)

        #expect(model.page == .settings)
        #expect(model.selectedPlace == park)
    }

    @Test func estimatedDistanceUsesTheDefaultPaceOfTheSport() {
        #expect(abs(PlannerModel.estimatedDistanceMeters(activity: .walking, minutes: 60) - 5_000) < 0.001)
        #expect(abs(PlannerModel.estimatedDistanceMeters(activity: .running, minutes: 30) - 5_000) < 0.001)
        #expect(abs(PlannerModel.estimatedDistanceMeters(activity: .cycling, minutes: 30) - 12_000) < 0.001)
        let model = makeBareModel(preferences: isolatedPreferences())
        #expect(abs(model.estimatedDistanceMeters - 12_000) < 0.001)
        model.chooseActivity(.walking)
        model.chooseDuration(60)
        #expect(abs(model.estimatedDistanceMeters - 5_000) < 0.001)
    }

    @Test func storedPaceNeverLeaksIntoTheEstimate() {
        let preferences = isolatedPreferences()
        preferences.set(30.0, forKey: "pace.cycling")
        let model = makeBareModel(preferences: preferences)
        #expect(model.pace == Pace.initial(for: .cycling))
        model.chooseActivity(.running)
        #expect(model.pace == Pace.initial(for: .running))
    }

    // MARK: - R1 首页重做：定位入口

    @Test(arguments: [
        (LocationState.notDetermined, nil as LocationNotice?),
        (.denied, deniedLocationNotice),
        (.restricted, deniedLocationNotice),
        (.servicesOff, servicesOffLocationNotice),
        (.approximate(nil), approximateLocationNotice),
        (.precise(nil), nil),
        (.precise(Coordinate(latitude: 31.2, longitude: 121.6)), nil),
    ])
    func locationNoticeComesOnlyFromLocationState(state: LocationState, expected: LocationNotice?) {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())), locationState: state)
        #expect(model.locationNotice == expected)
    }

    @Test func locatingCurrentLocationIsPlainTextAndOffersNoEntry() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  locationState: .precise(nil))
        #expect(model.isLocatingCurrentLocation)
        #expect(model.locationNotice == nil)

        model.locationState = .precise(origin)
        #expect(!model.isLocatingCurrentLocation)
        #expect(model.locationNotice == nil)
    }

    @Test func permissionStateChangesRemoveTheEntryWithoutManualDismissal() {
        // 从设置页授权返回：状态变化后入口自动消失。
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())),
                                  locationState: .denied)
        #expect(model.locationNotice != nil)
        model.locationState = .precise(origin)
        #expect(model.locationNotice == nil)
    }

    @Test func firstLaunchShowsNoLocationEntryAndModelAsksForNothing() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())), locationState: .notDetermined)
        #expect(model.locationNotice == nil)
        #expect(!model.isLocatingCurrentLocation)
    }

    // MARK: - 统一的定位未开启提示

    @Test(arguments: [
        (PlannerLocationError.denied, deniedLocationNotice),
        (.servicesOff, servicesOffLocationNotice),
        (.preciseRequired, approximateLocationNotice),
    ])
    func locationBlockedFailuresOnlyTurnPermissionProblemsIntoTheLocationNotice(
        error: PlannerLocationError, expected: LocationNotice
    ) {
        #expect(error.notice == expected)
    }

    @Test(arguments: [
        (LocationState.notDetermined, nil as PlannerLocationError?),
        (.denied, PlannerLocationError.denied),
        (.restricted, .denied),
        (.servicesOff, .servicesOff),
        (.approximate(nil), .preciseRequired),
        (.precise(nil), nil),
    ])
    func choosingWithoutAStartShowsTheBlockingReason(state: LocationState, expected: PlannerLocationError?) {
        #expect(PlannerLocationError(blocked: state) == expected)
    }

    @Test func locationServiceDoesNotRequestAuthorizationUntilAsked() {
        let manager = SpyLocationManager(status: .notDetermined)
        let service = LocationService(manager: manager)

        #expect(manager.authorizationRequests == 0)

        service.requestAuthorizationIfNeeded()
        #expect(manager.authorizationRequests == 1)
    }

    @Test(arguments: [CLAuthorizationStatus.denied, .restricted, .authorizedWhenInUse])
    func locationServiceAsksOnlyWhenNotDetermined(status: CLAuthorizationStatus) {
        let manager = SpyLocationManager(status: status)
        let service = LocationService(manager: manager)
        service.requestAuthorizationIfNeeded()
        #expect(manager.authorizationRequests == 0)
    }

    /// 系统定位服务关闭时，即使授权结果是被拒或受限，状态也报「服务关闭」。
    @Test(arguments: [CLAuthorizationStatus.notDetermined, .denied, .restricted])
    func disabledSystemLocationServicesOverrideAuthorization(status: CLAuthorizationStatus) async {
        let manager = SpyLocationManager(status: status)
        let services = LocationServicesSwitch(false)
        let service = LocationService(manager: manager, locationServicesEnabled: { services.isEnabled })

        await waitForLocationState(service, .servicesOff)
    }

    /// 系统定位服务重新打开后，状态回到实际授权结果。
    @Test func reenablingSystemLocationServicesReturnsToAuthorization() async {
        let manager = SpyLocationManager(status: .denied)
        let services = LocationServicesSwitch(false)
        let service = LocationService(manager: manager, locationServicesEnabled: { services.isEnabled })
        await waitForLocationState(service, .servicesOff)

        services.isEnabled = true
        service.refreshLocationServicesEnabled()
        await waitForLocationState(service, .denied)
    }

    // MARK: - Helpers

    /// 等定位状态落定。给 CLLocationManager 设 delegate 后，系统会异步回调一次授权变化，
    /// 那次回调会取消并替换正在等的那次查询；只 await 一次会提前返回，读到还没更新的值。
    private func waitForLocationState(_ service: LocationService, _ expected: LocationState) async {
        for _ in 0..<200 {
            await service.locationServicesTask?.value
            if service.state == expected { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("定位状态没有在 1 秒内变成 \(expected)")
    }

    /// 回到运动设置再点一次「开始」，等规划结束（首页没有路线页，参数变化后靠重新开始来重算）。
    private func replan(_ model: PlannerModel) async {
        model.choose(model.selectedPlace ?? destination)
        model.confirmSettings()
        await model.planning?.value
    }

    private func isolatedPreferences() -> UserDefaults {
        UserDefaults(suiteName: "PlannerModelTests.\(UUID().uuidString)")!
    }

    /// 只注入偏好存储，不做任何选择，用于观察默认值与记忆。
    private func makeBareModel(preferences: UserDefaults) -> PlannerModel {
        PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: preferences
        )
    }


    /// 停在运动设置页，不点「开始」。
    private func makeSettingsModel(
        routes: StubRouteProvider,
        durationMinutes: Int = 30,
        place: Place? = nil
    ) -> PlannerModel {
        makeSettingsModel(provider: routes, durationMinutes: durationMinutes, place: place)
    }

    private func makeSettingsModel(
        provider routes: any RouteProvider,
        durationMinutes: Int = 30,
        place: Place? = nil
    ) -> PlannerModel {
        let model = PlannerModel(
            planner: RoutePlanner(routing: routes),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(origin),
            planTimeout: nil
        )
        model.chooseActivity(.running)
        model.chooseDuration(durationMinutes)
        if let place, place.isPin { model.mapDidStop(at: place.coordinate) }
        model.choose(place ?? destination)
        return model
    }

    private func makeModel(
        routes: StubRouteProvider,
        durationMinutes: Int = 30,
        place: Place? = nil,
        locationState: LocationState? = nil
    ) -> PlannerModel {
        makeModel(provider: routes, durationMinutes: durationMinutes, place: place, locationState: locationState)
    }

    private func makeModel(
        provider routes: any RouteProvider,
        durationMinutes: Int = 30,
        place: Place? = nil,
        locationState: LocationState? = nil
    ) -> PlannerModel {
        let suite = "PlannerModelTests.\(UUID().uuidString)"
        let model = PlannerModel(
            planner: RoutePlanner(routing: routes),
            placeSearch: StubPlaceSearch(),
            preferences: UserDefaults(suiteName: suite)!,
            locationState: locationState ?? .precise(origin),
            // 假算路不与真实时间竞速，超时行为由专门的用例验证。
            planTimeout: nil
        )
        model.chooseActivity(.running)
        model.choosePace(Pace(activity: .running, value: 6))
        model.chooseDuration(durationMinutes)
        if let place, place.isPin { model.mapDidStop(at: place.coordinate) }
        model.choose(place ?? destination)
        model.confirmSettings()
        return model
    }

    /// 每行一条互不重合的路线几何：纬度按行区分，经度均匀递增。
    private func route(row: Int, meters: Double) -> RawRoute {
        RawRoute(
            distanceMeters: meters,
            coordinates: (0..<10).map { Coordinate(latitude: Double(row) * 0.01, longitude: Double($0) * 0.001) },
            navigationSteps: []
        )
    }
}

private struct StubError: LocalizedError {
    var errorDescription: String? { "替身路线服务失败" }
}

/// 用"是否带中间点"区分直达请求和绕行请求。绕行请求按到达顺序依次取预设结果，用完后报错。
/// RouteRefreshTests 也用它驱动真实的 RoutePlanner。
final class StubRouteProvider: RouteProvider, @unchecked Sendable {
    private let lock = NSLock()
    var direct: Result<RawRoute, Error>
    private var detours: [Result<RawRoute, Error>]
    private(set) var detourRequestCount = 0
    private(set) var directRequestCount = 0

    init(direct: Result<RawRoute, Error>, detours: [Result<RawRoute, Error>] = []) {
        self.direct = direct
        self.detours = detours
    }

    func queueDetours(_ results: [Result<RawRoute, Error>]) {
        lock.withLock { detours.append(contentsOf: results) }
    }

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        let result: Result<RawRoute, Error> = lock.withLock {
            guard !waypoints.isEmpty else {
                directRequestCount += 1
                return direct
            }
            detourRequestCount += 1
            return detours.isEmpty ? .failure(StubError()) : detours.removeFirst()
        }
        return try result.get()
    }
}

/// 按运动方式返回固定长度的直达路线；指定的运动方式会延迟返回且不理会取消，用来模拟晚到的过期结果。
private struct ActivityRouteProvider: RouteProvider {
    let slow: Activity
    let meters: [Activity: Double]

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        if activity == slow {
            // 不可取消的等待：即使任务被取消，结果仍会晚到。
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { continuation.resume() }
            }
        }
        let distance = meters[activity] ?? 1_000
        return RawRoute(
            distanceMeters: distance,
            coordinates: (0..<10).map { Coordinate(latitude: 0, longitude: Double($0) * 0.001) },
            navigationSteps: []
        )
    }
}

/// 永远不返回的路线提供者：只在任务被取消时抛出，用来验证超时会取消进行中的规划。
private struct HangingRouteProvider: RouteProvider {
    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        try await Task.sleep(for: .seconds(60))
        throw StubError()
    }
}

/// 大头针反向地理编码的替身。
private struct StubPinSearch: PlaceSearching {
    let result: Result<String, Error>
    init(_ result: Result<String, Error>) { self.result = result }
    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] { [] }
    func namePin(at coordinate: Coordinate) async throws -> String { try result.get() }
}

/// 反向地理编码一直不返回：验证超时也算请求失败。
private struct StubHangingPinSearch: PlaceSearching {
    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] { [] }
    func namePin(at coordinate: Coordinate) async throws -> String {
        try await Task.sleep(for: .seconds(60))
        return Place.unnamedPinName
    }
}

/// 只数「请求授权」次数的定位管理器替身。
private final class SpyLocationManager: CLLocationManager {
    private let status: CLAuthorizationStatus
    private(set) var authorizationRequests = 0

    init(status: CLAuthorizationStatus) {
        self.status = status
        super.init()
    }

    override var authorizationStatus: CLAuthorizationStatus { status }
    override func requestWhenInUseAuthorization() { authorizationRequests += 1 }
    override func startUpdatingLocation() {}
    override func stopUpdatingLocation() {}
}

/// 可在测试线程和后台查询线程之间安全翻转的系统定位服务开关。
private final class LocationServicesSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled: Bool

    init(_ enabled: Bool) { self.enabled = enabled }

    var isEnabled: Bool {
        get { lock.withLock { enabled } }
        set { lock.withLock { enabled = newValue } }
    }
}

private struct StubPlaceSearch: PlaceSearching {
    var places: [Place] = []

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        places
    }
}

private final class RecordingPlaceSearch: PlaceSearching, @unchecked Sendable {
    private let lock = NSLock()
    private let places: [Place]
    private var recordedQueries: [String] = []
    private var near: Coordinate?
    var queries: [String] { lock.withLock { recordedQueries } }
    var lastNear: Coordinate? { lock.withLock { near } }

    init(places: [Place]) { self.places = places }

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        lock.withLock {
            recordedQueries.append(query)
            near = coordinate
        }
        return places
    }
}

/// MapKit 适配器内的 WGS-84 与 GCJ-02 互转。
struct ChinaCoordinatesTests {
    @Test func convertsShanghaiPointToGCJ() {
        // 东方明珠：WGS 31.2397,121.4998 对应 GCJ 约 31.237686,121.504233（调研实测）。
        let gcj = ChinaCoordinates.toGCJ(Coordinate(latitude: 31.2397, longitude: 121.4998))
        #expect(gcj.distance(to: Coordinate(latitude: 31.237686, longitude: 121.504233)) < 5)
    }

    @Test func roundTripsWithinOneMeter() {
        let wgs = Coordinate(latitude: 31.2035, longitude: 121.5880)
        let back = ChinaCoordinates.toWGS(ChinaCoordinates.toGCJ(wgs))
        #expect(back.distance(to: wgs) < 1)
    }

    @Test(arguments: [
        Coordinate(latitude: 35.6812, longitude: 139.7671), // Tokyo
        Coordinate(latitude: 25.0330, longitude: 121.5654), // Taipei
        Coordinate(latitude: 22.6273, longitude: 120.3014), // Kaohsiung
        Coordinate(latitude: 37.5665, longitude: 126.9780), // Seoul
        Coordinate(latitude: 33.4996, longitude: 126.5312), // Jeju
        Coordinate(latitude: 35.1796, longitude: 129.0756), // Busan
        Coordinate(latitude: 39.0392, longitude: 125.7625), // Pyongyang
        Coordinate(latitude: 42.3656, longitude: 130.4649), // Rason
    ]) func leavesKnownExcludedPointsUnchanged(point: Coordinate) {
        #expect(ChinaCoordinates.toGCJ(point) == point)
        #expect(ChinaCoordinates.toWGS(point) == point)
    }
}

/// MapKit 适配器的纯函数：大头针命名和搜索结果类别。
struct MapKitPlaceServiceTests {
    private let center = Coordinate(latitude: 31.2035, longitude: 121.5880)

    @Test func pinUsesStreetNameFromReverseGeocoding() {
        let geocoded = MapKitPlaceService.GeocodedName(name: "Niudun Road", singleLineAddress: "Niudun Road, Pudong, Shanghai", cityName: "Shanghai")
        #expect(MapKitPlaceService.pinName(geocoded: geocoded) == "Niudun Road")
    }

    @Test func pinKeepsPointOfInterestNameEvenWhenAddressDoesNotContainIt() {
        // POI/地标名（如「外滩」）地址里不含它，不应被丢（Colo 规格三）。
        let geocoded = MapKitPlaceService.GeocodedName(name: "外滩", singleLineAddress: "中山东一路, 上海市", cityName: "上海市")
        #expect(MapKitPlaceService.pinName(geocoded: geocoded) == "外滩")
    }

    @Test func pinFallsBackToUnnamedWhenNothingSpecificIsClose() {
        // 纯城市名（name == cityName）或没有单行地址时退回占位名。
        let cityOnly = MapKitPlaceService.GeocodedName(name: "Shanghai", singleLineAddress: "Shanghai, China", cityName: "Shanghai")
        #expect(MapKitPlaceService.pinName(geocoded: cityOnly) == "无名小路")
        let noAddress = MapKitPlaceService.GeocodedName(name: "Pudong", singleLineAddress: nil, cityName: "Shanghai")
        #expect(MapKitPlaceService.pinName(geocoded: noAddress) == "无名小路")
        #expect(MapKitPlaceService.pinName(geocoded: nil) == "无名小路")
    }

    @Test func pinIsStreetLevelUsesNameWhenItDiffersFromCity() {
        // 区县名比城市名更具体，可用；纯城市名退回。
        let district = MapKitPlaceService.GeocodedName(name: "浦东新区", singleLineAddress: "浦东新区, 上海市", cityName: "上海市")
        #expect(MapKitPlaceService.pinName(geocoded: district) == "浦东新区")
    }

    @Test func searchResultCategoryComesFromPointOfInterestCategory() {
        #expect(MapKitPlaceService.category(for: .publicTransport) == .subway)
        #expect(MapKitPlaceService.category(for: .cafe) == .restaurant)
        #expect(MapKitPlaceService.category(for: .park) == nil)
        #expect(MapKitPlaceService.category(for: nil) == nil)
    }
}

struct PinCardCopyTests {
    private let center = Coordinate(latitude: 31.2, longitude: 121.5)

    @Test func movingShowsLocatingAndIsNotTappable() {
        let content = PinCardCopy.content(isPinMoving: true, address: .resolved("人民公园"))
        #expect(content.title == "定位中…")
        #expect(!content.isTappable)
    }

    @Test func resolvingShowsLocatingAndIsNotTappable() {
        let content = PinCardCopy.content(isPinMoving: false, address: .resolving)
        #expect(content.title == "定位中…")
        #expect(!content.isTappable)
    }

    @Test func resolvedShowsTheNameAndStaysTappable() {
        let content = PinCardCopy.content(isPinMoving: false, address: .resolved("人民公园"))
        #expect(content.title == "人民公园")
        #expect(content.isTappable)
    }

    @Test func failedShowsUnnamedAndStaysTappable() {
        let content = PinCardCopy.content(isPinMoving: false, address: .failed(center))
        #expect(content.title == Place.unnamedPinName)
        #expect(content.isTappable)
    }
}
