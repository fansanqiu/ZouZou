import CoreLocation
import Foundation
import MapKit
import Testing
@testable import ZouZou

/// 期望文案直接照产品规格写死，不从实现的常量抄。
private let unavailableLocationNotice = LocationNotice(
    entryLabel: "定位服务已关闭",
    title: "使用当前应用需打开定位服务。",
    detail: "打开定位服务后，你将获得导航、行程规划",
    cancelLabel: "保持定位关闭",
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

    @Test func cyclingWithoutARouteKeepsTheDestinationAndCanTryAnother() async {
        let routes = StubRouteProvider(direct: .failure(AppError.noRoute))
        let model = makeHomeModel(routes: routes)
        model.choose(destination)
        await model.floorTask?.value
        model.confirmSettings()
        await model.planning?.value
        model.returnToSettingsPreservingError()

        #expect(model.page == .settings)
        #expect(model.errorMessage == "这段路线暂无可用骑行路线")
        #expect(model.selectedPlace == destination)
        #expect(model.activity == .cycling)

        model.backToHome()
        await model.floorTask?.value
        let next = Place(id: "next", name: "另一处终点", subtitle: "", coordinate: .init(latitude: 0, longitude: 0.02))
        routes.direct = .success(route(row: 0, meters: 5_000))
        model.choose(next)
        await model.floorTask?.value
        model.confirmSettings()
        await model.planning?.value

        #expect(model.errorMessage == nil)
        #expect(model.navigationContext?.activity == .cycling)
        #expect(model.navigationContext?.destination == next)
    }

    @Test(arguments: [PlannerPage.failed, .settings])
    func switchingSportAfterCyclingFailureClearsTheOldMessageAndKeepsTheDestination(from page: PlannerPage) async {
        let routes = StubRouteProvider(direct: .failure(AppError.noRoute))
        let model = makeHomeModel(routes: routes)
        model.choose(destination)
        model.confirmSettings()
        await model.planning?.value
        if page == .settings { model.returnToSettingsPreservingError() }
        #expect(model.page == page)
        #expect(model.errorMessage == "这段路线暂无可用骑行路线")
        #expect(!model.canRetryFromSettings)

        model.chooseActivity(.walking)
        #expect(model.page == .settings)
        #expect(model.errorMessage == nil)
        #expect(model.selectedPlace == destination)
        await model.floorTask?.value
        model.confirmSettings()
        await model.planning?.value
        #expect(model.errorMessage == "当前条件下没有可用路线。")
    }

    @Test func aLoopThatCannotCloseShowsTheLoopFailureInSettings() async {
        let loopOrigin = origin
        let routes = MapKitRouteService { start, end, mode in
            let snappedEnd = end == loopOrigin ? Coordinate(latitude: 0.0002, longitude: 0) : end
            return .init(returnedMode: mode, distance: 1_500, eta: 400, points: [start, snappedEnd], steps: [])
        }
        let model = makeHomeModel(routes: routes)
        let loop = Place.loopRecord(at: origin)
        model.choose(loop)
        model.confirmSettings()
        await model.planning?.value
        model.returnToSettingsPreservingError()

        #expect(model.page == .settings)
        #expect(model.errorMessage == "这附近不好绕圈。")
        #expect(model.selectedPlace == loop)
        #expect(!model.canRetryFromSettings)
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

    @Test func locationUpdatesRequireSystemAuthorization() {
        #expect(!LocationService.shouldUpdate(authorization: .denied))
        #expect(!LocationService.shouldUpdate(authorization: .notDetermined))
        #expect(LocationService.shouldUpdate(authorization: .authorizedWhenInUse))
        #expect(LocationService.shouldUpdate(authorization: .authorizedAlways))
    }

    @Test(arguments: [
        (LocationState.notDetermined, nil as String?),
        (.denied, "定位服务已关闭"),
        (.restricted, "定位服务已关闭"),
        (.servicesOff, "定位服务已关闭"),
        (.approximate(Coordinate(latitude: 0, longitude: 0)), "定位服务已关闭"),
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

    @Test(arguments: [(241, 240), (180, 180), (105, 105), (5, 10), (72, 72), (73, 73)])
    func rememberedDurationIsClampedWithoutRounding(stored: Int, expected: Int) {
        let preferences = isolatedPreferences()
        preferences.set(stored, forKey: "duration")
        #expect(makeBareModel(preferences: preferences).durationMinutes == expected)
    }

    @Test func durationOutsideRangeCannotBeChosen() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.chooseDuration(9)
        model.chooseDuration(241)
        #expect(model.durationMinutes == 30)
        model.chooseDuration(240)
        #expect(model.durationMinutes == 240)
    }

    @Test(arguments: [(0, 10), (360, 10), (1_390, 24), (1_440, 24), (1_836, 31), (48_000, 800)] as [(Double, Int)])
    func floorRoundsDirectDurationUpToWholeMinute(seconds: Double, expected: Int) {
        #expect(TargetDuration.floor(directSeconds: seconds) == expected)
    }

    @Test func floorIgnoresFloatingPointNoiseAboveWholeMinute() {
        #expect(TargetDuration.floor(directSeconds: 1_440.000_000_1) == 24)
    }

    @Test(arguments: [(45, "45 分钟"), (60, "1 小时"), (95, "1 小时 35 分"), (120, "2 小时"), (480, "8 小时"), (720, "12 小时")] as [(Int, String)])
    func durationLabelSwitchesToHoursFromSixtyMinutes(minutes: Int, expected: String) {
        #expect(TargetDuration.label(minutes) == expected)
    }

    @Test func durationArcRulerMagnetWeakensWithDragSpeed() {
        let slow = DurationArcRuler.magnetizedValue(30.2, velocity: 0)
        let medium = DurationArcRuler.magnetizedValue(30.2, velocity: 6)
        #expect(30 < slow && slow < medium)
        #expect(medium < 30.2)
        #expect(DurationArcRuler.magnetizedValue(30.2, velocity: -20) == 30.2)
        #expect(DurationArcRuler.magnetizedValue(30.8, velocity: 0) > 30.8)
    }

    @Test func durationArcRulerMagnetPreservesMinuteSelectionAcrossAnHour() {
        let input = (0...100).map { 59.0 + Double($0) / 100 }
        let shown = input.map { DurationArcRuler.magnetizedValue($0, velocity: 0) }
        #expect(shown.first == 59.0)
        #expect(shown.last == 60.0)
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0.0 < $0.1 })
        #expect(shown.map { $0.rounded() } == input.map { $0.rounded() })
    }

    @Test func durationArcRulerClampsDisplayedValueAtBounds() {
        #expect(DurationArcRuler.displayedValue(125, minimum: 10, maximum: 120) == 120)
        #expect(DurationArcRuler.displayedValue(4, minimum: 10, maximum: 120) == 10)
        #expect(DurationArcRuler.displayedValue(57.4, minimum: 10, maximum: 120) == 57.4)
    }

    @Test func durationRulerOverscrollStretchesExistingSideMoreWithDistance() {
        // 边界刻度（delta == 0）留在指针下，不被越界拖拽带走。
        #expect(DurationRulerTickLayout.xOffset(for: 0, overscroll: 5) == 0)

        // 超过上限（overscroll > 0）：剩余刻度在左侧，越远向外拉得越多。
        let nearBase = DurationRulerTickLayout.xOffset(for: -1)
        let farBase = DurationRulerTickLayout.xOffset(for: -5)
        let near = DurationRulerTickLayout.xOffset(for: -1, overscroll: 5)
        let far = DurationRulerTickLayout.xOffset(for: -5, overscroll: 5)
        #expect(near < nearBase)
        #expect(far < farBase)
        #expect(nearBase - near < farBase - far)

        // 低于下限（overscroll < 0）：右侧对称地向右拉伸。
        #expect(abs(DurationRulerTickLayout.xOffset(for: 5, overscroll: -5) + far) < 1e-9)
        #expect(abs(DurationRulerTickLayout.xOffset(for: 1, overscroll: -5) + near) < 1e-9)

        // 越界越多拉伸越大，并封顶在 rubberLimit。
        let stronger = DurationRulerTickLayout.xOffset(for: -5, overscroll: 10)
        let capped = DurationRulerTickLayout.xOffset(for: -5, overscroll: 30)
        #expect(stronger < far)
        #expect(capped == stronger)
    }

    @Test func durationLinearTickStylePeaksSymmetricallyAtCenter() {
        let center = DurationLinearTickStyle.resolve(minute: 32, delta: 0)
        let near = DurationLinearTickStyle.resolve(minute: 34, delta: 2)
        let farLeft = DurationLinearTickStyle.resolve(minute: 18, delta: -14)
        let farRight = DurationLinearTickStyle.resolve(minute: 46, delta: 14)

        // 中心聚焦最高最亮，向两侧严格对称回落。
        #expect(center.height > near.height)
        #expect(near.height > farRight.height)
        #expect(farLeft == farRight)
        #expect(center.labelOpacity > farRight.labelOpacity)

        // 远离中心时保持 10 分 > 5 分 > 1 分的层级高度与明暗对比。
        let major = DurationLinearTickStyle.resolve(minute: 30, delta: -10)
        let middle = DurationLinearTickStyle.resolve(minute: 35, delta: -10)
        let minor = DurationLinearTickStyle.resolve(minute: 32, delta: -10)
        #expect(major.height > middle.height)
        #expect(middle.height > minor.height)
        #expect(major.opacity > middle.opacity)
        #expect(middle.opacity > minor.opacity)
    }

    @Test(arguments: [
        (10, "10"), (20, "20"), (50, "50"), (60, "1h"),
        (70, "10"), (80, "20"), (110, "50"), (120, "2h"),
        (470, "50"), (480, "8h"),
    ] as [(Int, String)])
    func durationLinearTickLabelCyclesMinutesAndShowsHours(minute: Int, expected: String) {
        #expect(DurationLinearTickStyle.label(for: minute) == expected)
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
        model.picker.mapDidStop(at: origin)
        model.choose(model.pinPlace)
        #expect(model.page == .settings)

        // 不在选点页：镜头移动不算大头针在动。
        model.picker.mapWillMove()
        model.picker.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.7))
        #expect(!model.picker.isPinMoving)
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
        model.picker.mapDidStop(at: destination.coordinate)
        model.choose(model.pinPlace)
        #expect(model.page == .settings)
        #expect(!model.canConfirmSettings)
        model.locationState = .precise(origin)
        await model.floorTask?.value
        #expect(model.canConfirmSettings)
        #expect(model.selectedPlace?.coordinate == destination.coordinate)
    }

    @Test func deniedLocationCanPlanFromManualStartButCannotNavigate() async {
        let routes = StubRouteProvider(direct: .failure(AppError.mapServiceUnavailable))
        let model = makeHomeModel(routes: routes, locationState: .denied)
        #expect(!model.canSetManualOrigin)
        model.picker.mapDidStop(at: origin)
        model.setManualOriginAtPin()
        #expect(model.origin == origin)
        #expect(model.preciseOrigin == nil)
        model.picker.mapDidStop(at: destination.coordinate)
        model.choose(model.pinPlace)
        await model.floorTask?.value
        #expect(model.canConfirmSettings)
        #expect(model.selectedPlace?.coordinate == destination.coordinate)
        model.confirmSettings()
        await model.planning?.value
        #expect(model.page == .failed)
        #expect(model.canRetryCalculation)

        routes.direct = .success(route(row: 0, meters: 1_500))
        model.retry()
        await model.planning?.value
        #expect(routes.lastDirectRequest?.origin == origin)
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
        #expect(model.locationNotice?.entryLabel == "定位服务已关闭")
        model.picker.mapWillMove()
        #expect(model.picker.isPinMoving)
        model.picker.mapDidStop(at: center)
        #expect(!model.picker.isPinMoving)
    }

    @Test func choosingDestinationKeepsSearchQueryAndClearsBatch() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        model.picker.destinationQuery = "星巴克"

        model.choose(Place(id: "other", name: "星巴克", subtitle: "", coordinate: Coordinate(latitude: 0.01, longitude: 0.01)))

        #expect(model.picker.destinationQuery == "星巴克")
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
        let (started, signal) = AsyncStream<CheckedContinuation<Void, Never>>.makeStream()
        let routes = ActivityRouteProvider(
            slow: .running, meters: [.running: 5_000, .cycling: 10_000], slowRequestStarted: signal
        )
        // 进入算路中之后才给定位，让受控请求只来自规划，运动设置预取不会争用它。
        let model = makeModel(provider: routes, durationMinutes: 20, locationState: .precise(nil))
        model.locationState = .precise(origin)
        let stale = model.planning
        var requests = started.makeAsyncIterator()
        let release = await requests.next()

        model.chooseActivity(.cycling)
        await model.planning?.value
        #expect(model.plan?.recommended.distanceMeters == 10_000)

        release?.resume()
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
        model.picker.destinationQuery = "终点"
        await model.planning?.value
        #expect(model.plan != nil)

        model.closeRoutePage()

        #expect(model.page == .home)
        #expect(model.plan == nil)
        #expect(model.selectedPlace == nil)
        #expect(model.picker.destinationQuery == "终点")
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

    @Test func shortestTimeOverEightHoursLocksRuler() async {
        // 跑步 6 分/公里：直达 90 公里 = 540 分钟。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 90_000)))
        let model = makeSettingsModel(routes: routes)
        await model.floorTask?.value
        #expect(model.settingsDuration == 540)
        #expect(!model.canAdjustDuration)
        #expect(model.canConfirmSettings)
        #expect(model.durationRangeText == "直达也要 9 小时，已超过 4 小时")
    }

    @Test func loopUsesTenMinuteFloorWithoutRequest() {
        let routes = StubRouteProvider(direct: .failure(StubError()))
        let model = makeSettingsModel(routes: routes, place: Place.pin(at: Coordinate(latitude: 0.001, longitude: 0)))
        #expect(model.settingsFloor == .ready(10))
        #expect(model.settingsSubtitle == nil)
        #expect(model.canConfirmSettings)
        #expect(routes.directRequestCount == 0)
    }

    @Test func changingActivityUsesPrefetchedShortestTimeWithoutLoading() async {
        // 直达 5 公里：跑步 30 分钟，骑行 12.5 → 13 分钟，散步 60 分钟；进入设置页时已一次性算完。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 10)
        await model.floorTask?.value
        #expect(model.settingsFloor == .ready(30))
        #expect(routes.directRequestCount == Activity.allCases.count)

        model.chooseActivity(.cycling)
        #expect(model.settingsFloor == .ready(13))
        #expect(model.durationRangeText == nil)

        model.chooseActivity(.walking)
        #expect(model.settingsFloor == .ready(60))
        #expect(model.durationRangeText == nil)
        #expect(routes.directRequestCount == Activity.allCases.count)
    }

    @Test func startReusesPrefetchedDirectRoute() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 20)
        await model.floorTask?.value
        #expect(routes.directRequestCount == Activity.allCases.count)

        model.confirmSettings()
        #expect(model.durationMinutes == 31)
        await model.planning?.value

        #expect(routes.directRequestCount == Activity.allCases.count)
        #expect(model.durationFloor == 31)
        #expect(model.plan != nil)
    }

    @Test func startAfterActivityChangeReusesMatchingActivityBasis() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 10)
        await model.floorTask?.value
        // 切换为骑行后直接点开始：应使用骑行对应的预取结果（13 分钟），而非跑步的 30 分钟。
        model.chooseActivity(.cycling)
        model.confirmSettings()
        await model.planning?.value
        #expect(model.durationFloor == 13)
        #expect(routes.directRequestCount == Activity.allCases.count)
    }

    @Test func originDriftOverTwoHundredMetersRefetchesShortestTime() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeSettingsModel(routes: routes, durationMinutes: 20)
        await model.floorTask?.value
        #expect(routes.directRequestCount == Activity.allCases.count)

        // 约 111 米：不重算。
        model.locationState = .precise(Coordinate(latitude: 0.001, longitude: 0))
        await model.floorTask?.value
        #expect(routes.directRequestCount == Activity.allCases.count)

        // 约 333 米：重算，期间保留旧下限、刻度尺仍可拖。
        routes.direct = .success(route(row: 0, meters: 6_000))
        model.locationState = .precise(Coordinate(latitude: 0.003, longitude: 0))
        #expect(model.settingsFloor == .ready(31))
        #expect(model.canAdjustDuration)
        await model.floorTask?.value
        #expect(routes.directRequestCount == Activity.allCases.count * 2)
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
        planTimeout: Duration? = nil
    ) -> PlannerModel {
        PlannerModel(
            planner: RoutePlanner(routing: routes), placeSearch: search,
            preferences: isolatedPreferences(), locationState: locationState,
            planTimeout: planTimeout, pinNameDelay: .zero
        )
    }

    @Test func serviceFailureCanRetryFromSettingsWithAFreshRequest() async {
        let routes = StubRouteProvider(direct: .failure(AppError.mapServiceUnavailable))
        let model = makeHomeModel(routes: routes)
        model.chooseActivity(.cycling)
        model.choose(destination)
        await model.floorTask?.value
        model.confirmSettings()
        await model.planning?.value
        #expect(model.page == .failed)
        #expect(model.isPlanning == false)

        routes.direct = .success(route(row: 0, meters: 4_000))
        model.returnToSettingsPreservingError()
        let retryOrigin = Coordinate(latitude: 0, longitude: 0.0001)
        model.locationState = .precise(retryOrigin)
        await model.floorTask?.value
        #expect(model.page == .settings)
        #expect(model.errorMessage == "暂时无法连接 Apple 地图，请稍后重试。")
        #expect(model.canRetryFromSettings)

        routes.direct = .success(route(row: 0, meters: 8_000))
        model.retry()
        #expect(model.page == .calculating)
        #expect(model.errorMessage == nil)
        await model.planning?.value
        #expect(model.navigationContext?.destination == destination)
        #expect(model.navigationContext?.route.distanceMeters == 8_000)
        #expect(model.navigationContext?.activity == .cycling)
        #expect(model.navigationContext?.origin == retryOrigin)
        #expect(routes.lastDirectRequest?.activity == .cycling)
        #expect(routes.lastDirectRequest?.origin == retryOrigin)
        #expect(routes.lastDirectRequest?.destination == destination.coordinate)
    }

    @Test(arguments: [false, true])
    func retryWithoutPreciseOrManualOriginKeepsTheFailure(inSettings: Bool) async {
        let routes = StubRouteProvider(direct: .failure(AppError.mapServiceUnavailable))
        let model = makeHomeModel(routes: routes)
        model.choose(destination)
        model.confirmSettings()
        await model.planning?.value
        if inSettings { model.returnToSettingsPreservingError() }

        model.locationState = .approximate(origin)
        model.retry()

        #expect(model.page == (inSettings ? .settings : .failed))
        #expect(model.errorMessage == AppError.mapServiceUnavailable.localizedDescription)
        #expect(model.selectedPlace == destination)
        #expect(!model.isPlanning)
        #expect(!model.canRetryFromSettings)
        #expect(!model.canRetryCalculation)
    }

    @Test func retryWithoutASelectedDestinationKeepsTheFailure() async {
        let routes = StubRouteProvider(direct: .failure(AppError.mapServiceUnavailable))
        let model = makeModel(routes: routes)
        await model.planning?.value
        model.selectedPlace = nil

        model.retry()

        #expect(model.page == .failed)
        #expect(model.errorMessage == AppError.mapServiceUnavailable.localizedDescription)
        #expect(!model.isPlanning)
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
        #expect(model.errorMessage(language: .english) == "Route planning took too long. Check your connection and try again.")
        #expect(inFlight.isCancelled)
        #expect(model.isPlanning == false)
        #expect(model.plan == nil)
        #expect(model.planTimeoutTask == nil)
    }

    @Test func formatsPlanningDurationAndDistanceInTheSelectedLanguage() {
        #expect(Formatting.minutes(1, language: .english) == "1 minute")
        #expect(Formatting.minutes(2, language: .english) == "2 minutes")
        #expect(TargetDuration.label(61, language: .english) == "1 hour 1 minute")
        #expect(Formatting.distance(1_260, language: .brazilianPortuguese) == "1,3 km")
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

    @Test func retryWithoutAFailureDoesNothing() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        model.retry()
        #expect(model.page == .home)
        #expect(model.planning == nil)
    }

    @Test func coordinateTextIsFourDecimalsAndSpokenTextTwo() {
        let point = Coordinate(latitude: 31.2304, longitude: 121.4737)
        #expect(Formatting.coordinate(point) == "31.2304, 121.4737")
        #expect(Formatting.spokenCoordinate(point) == "31.23, 121.47")
    }

    // MARK: - R1 首页重做：最近与估算

    @Test func homeRecentsAreAtMostLimitInOrderAndNeverLoopRecords() {
        let model = makeBareModel(preferences: isolatedPreferences())
        func place(_ index: Int) -> Place {
            Place(id: "p\(index)", name: "地点\(index)", subtitle: "\(index)路",
                  coordinate: Coordinate(latitude: Double(index), longitude: 1))
        }
        model.recordRecent(Place.loopRecord(at: Coordinate(latitude: 50, longitude: 50)))
        for index in 1...22 {
            model.recordRecent(place(index))
        }

        #expect(model.recentPlaces.count == RecentPlaces.limit)
        #expect(model.homeRecents.count == RecentPlaces.limit)
        #expect(model.homeRecents.first?.id == "p22")
        #expect(model.homeRecents.last?.id == "p3")
        #expect(model.homeRecents.allSatisfy { !$0.isLoopRecord })
    }

    @Test func homeRecentsAreEmptyWhenOnlyLoopRecordsExist() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.recordRecent(Place.loopRecord(at: Coordinate(latitude: 5, longitude: 5)))
        #expect(model.homeRecents.isEmpty)
    }

    // MARK: - 1.3 首页与搜索：一处入口一个动作

    @Test func recentsSkipPinWithoutSpecificName() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        model.picker.mapDidStop(at: Coordinate(latitude: 1, longitude: 1))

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

    @Test func goHereAfterSearchOpensSettingsForSearchResult() {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())))
        let park = Place(id: "park", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.picker.focus(park)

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
        (.denied, unavailableLocationNotice),
        (.restricted, unavailableLocationNotice),
        (.servicesOff, unavailableLocationNotice),
        (.approximate(nil), unavailableLocationNotice),
        (.precise(nil), nil),
        (.precise(Coordinate(latitude: 31.2, longitude: 121.6)), nil),
    ])
    func locationNoticeComesOnlyFromLocationState(state: LocationState, expected: LocationNotice?) {
        let model = makeHomeModel(routes: StubRouteProvider(direct: .failure(StubError())), locationState: state)
        #expect(model.locationNotice == expected)
        #expect(LocationNotice.settingsButtonTitle == "在“设置”中打开")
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
        (PlannerLocationError.denied, unavailableLocationNotice),
        (.servicesOff, unavailableLocationNotice),
        (.preciseRequired, unavailableLocationNotice),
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
        if let place, place.isPin { model.picker.mapDidStop(at: place.coordinate) }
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
        if let place, place.isPin { model.picker.mapDidStop(at: place.coordinate) }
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
    private(set) var lastDirectRequest: (origin: Coordinate, destination: Coordinate, activity: Activity)?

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
                lastDirectRequest = (origin, destination, activity)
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
    var slowRequestStarted: AsyncStream<CheckedContinuation<Void, Never>>.Continuation?

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        if activity == slow {
            // 不可取消的等待：由测试在新规划完成后释放旧响应。
            await withCheckedContinuation { continuation in
                if let slowRequestStarted {
                    slowRequestStarted.yield(continuation)
                } else {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { continuation.resume() }
                }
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
        #expect(MapKitPlaceService.category(for: .restaurant) == .restaurant)
        #expect(MapKitPlaceService.category(for: .cafe) == .cafe)
        #expect(MapKitPlaceService.category(for: .park) == .park)
        #expect(MapKitPlaceService.category(for: .store) == .shopping)
        #expect(MapKitPlaceService.category(for: .museum) == .culture)
        #expect(MapKitPlaceService.category(for: .fitnessCenter) == .fitness)
        #expect(MapKitPlaceService.category(for: .university) == .school)
        #expect(MapKitPlaceService.category(for: .hospital) == .hospital)
        #expect(MapKitPlaceService.category(for: .hotel) == .hotel)
        #expect(MapKitPlaceService.category(for: .parking) == .parking)
        #expect(MapKitPlaceService.category(for: .atm) == nil)
        #expect(MapKitPlaceService.category(for: nil) == nil)
    }
}
