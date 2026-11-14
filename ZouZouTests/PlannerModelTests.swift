import Foundation
import MapKit
import Testing
@testable import ZouZou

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

        #expect(model.page == .picker)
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
        await model.planning?.value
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

        #expect(model.page == .route)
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

    @Test func searchUsesModelsOwnOrigin() async {
        let search = RecordingPlaceSearch()
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: search,
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        model.destinationQuery = "公园"

        await model.search()

        #expect(search.lastNear == origin)
    }

    @Test(arguments: [
        (LocationState.notDetermined, nil as String?, false),
        (.denied, "打开定位后才能规划路线", true),
        (.restricted, "打开定位后才能规划路线", true),
        (.approximate(Coordinate(latitude: 0, longitude: 0)), "需要开启精确位置", true),
    ])
    func cannotPlanWithoutPreciseLocation(state: LocationState, prompt: String?, offersSettings: Bool) async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20, locationState: state)

        #expect(model.page == .picker)
        #expect(model.locationPrompt == prompt)
        #expect(model.offersLocationSettings == offersSettings)
        await model.planning?.value
        #expect(model.plan == nil)
    }

    @Test func routePagePlansOnceCurrentLocationArrives() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20, locationState: .precise(nil))
        #expect(model.page == .route)
        #expect(model.locationPrompt == nil)
        #expect(model.offersLocationSettings == false)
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
        #expect(relaunched.pace == Pace(activity: .running, value: 5))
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
        #expect(model.pace == Pace(activity: .cycling, value: 20))

        model.chooseActivity(.running)
        #expect(model.pace == Pace(activity: .running, value: 6))
    }

    @Test func firstLaunchDefaultsToThirtyMinutesFromSeventeenOptions() {
        let model = makeBareModel(preferences: isolatedPreferences())

        #expect(model.durationMinutes == 30)
        #expect(TargetDuration.options == Array(stride(from: 10, through: 90, by: 5)))
        #expect(model.durationOptions.count == 17)
    }

    @Test func restoresChosenDurationAfterRelaunch() {
        let preferences = isolatedPreferences()
        makeBareModel(preferences: preferences).chooseDuration(85)

        let relaunched = makeBareModel(preferences: preferences)

        #expect(relaunched.durationMinutes == 85)
    }

    @Test(arguments: [(241, 90), (105, 90), (5, 10), (72, 70), (73, 75)])
    func rememberedDurationIsSanitizedToOptions(stored: Int, expected: Int) {
        let preferences = isolatedPreferences()
        preferences.set(stored, forKey: "duration")

        #expect(makeBareModel(preferences: preferences).durationMinutes == expected)
    }

    @Test func durationOutsideOptionsCannotBeChosen() {
        let model = makeBareModel(preferences: isolatedPreferences())

        model.chooseDuration(72)
        model.chooseDuration(120)

        #expect(model.durationMinutes == 30)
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
        #expect(model.durationOptions.first == 10)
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

    @Test func placeBeyondTwoHundredMetersIsNotLoop() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)), detours: [.success(route(row: 1, meters: 5_000))])
        let far = Place(id: "far", name: "远处", subtitle: "", coordinate: Coordinate(latitude: 0.002, longitude: 0))
        let model = makeModel(routes: routes, place: far)

        await model.planning?.value

        #expect(!model.isLoop)
        #expect(model.selectedPlace?.coordinate == far.coordinate)
    }

    @Test func pickerListNamesPinLoopWhenNearOrigin() async {
        let center = Coordinate(latitude: 0.001, longitude: 0)
        let pin = Place.pin(at: center, name: "科苑路")
        let shop = Place(id: "shop", name: "便利店", subtitle: "", coordinate: Coordinate(latitude: 0.0012, longitude: 0))
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([pin, shop])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )

        await model.loadNearby(around: center)

        #expect(model.nearbyPlaces.map(\.name) == ["大头针这里", "便利店"])
        #expect(model.nearbyPlaces.first?.coordinate == center)
        #expect(model.isLoopCandidate(shop))
    }

    /// 回归：起点在附近列表加载后移动到大头针处（定位持续更新），第一项随之变为"回到起点（绕圈）"；
    /// 起点停在旧坐标时第一项保持反向地理编码名。
    @Test func pinLoopNameFollowsOriginUpdatesAfterNearbyLoaded() async {
        let center = Coordinate(latitude: 0.01, longitude: 0)
        let pin = Place.pin(at: center, name: "Pudong")
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([pin])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )

        await model.loadNearby(around: center)
        #expect(model.nearbyPlaces.first?.name == "Pudong")

        model.locationState = .precise(Coordinate(latitude: 0.01, longitude: 0.0001))
        #expect(model.nearbyPlaces.first?.name == "大头针这里")
    }

    @Test func pickerRowsDescribeDistanceFromOrigin() async {
        let center = Coordinate(latitude: 0.001, longitude: 0)
        let far = Place(id: "far", name: "地铁站", subtitle: "", coordinate: Coordinate(latitude: 0.0108, longitude: 0), category: .subway)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([Place.pin(at: center, name: "科苑路"), far])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )

        await model.loadNearby(around: center)

        let loop = model.nearbyPlaces[0]
        #expect(model.isLoopCandidate(loop))
        #expect(model.distanceDescription(to: loop) == "离你 111 米")
        #expect(model.placeDetail(loop) == "骑一圈回到这里")
        #expect(!model.isLoopCandidate(far))
        #expect(model.distanceDescription(to: far) == "离你 1.2 公里")
        #expect(model.nearbyPlaces[1].category == .subway)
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

    @Test func pinIsLocatingFromMapMoveUntilNearbyLoaded() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([Place.pin(at: center, name: "科苑路")])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        await model.loadNearby(around: center)
        #expect(!model.isLocatingPin)

        // 移动后停在新位置：直到新的附近地点加载完成前都在定位。
        model.mapWillMove()
        #expect(model.isLocatingPin)
        let moved = Coordinate(latitude: 31.201, longitude: 121.6)
        model.mapDidStop(at: moved)
        #expect(model.isLocatingPin)
        await model.loadNearby(around: moved)
        #expect(!model.isLocatingPin)

        // 移动后停回原处：不会再请求附近地点，立即结束定位。
        model.mapWillMove()
        model.mapDidStop(at: moved)
        #expect(!model.isLocatingPin)
    }

    /// 导航/小结期间地图在动（不在选点页）：回到选点页后不能卡在「正在定位…」。
    @Test func mapMovesOffPickerDoNotLeaveLocatingStuck() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([Place.pin(at: center, name: "科苑路")])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        await model.loadNearby(around: center)
        model.choose(model.nearbyPlaces[0])
        #expect(model.page == .settings)

        // 不在选点页：镜头移动不算大头针在动。
        model.mapWillMove()
        model.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.7))
        #expect(!model.isPinMoving)

        // 在路线页时开始移动、没停下就回到选点页（小结点「完成」）：关闭时清掉。
        model.closeRoutePage()
        model.mapWillMove()
        model.closeRoutePage()
        #expect(!model.isLocatingPin)
        #expect(model.nearbyPlaces.count >= 1)
    }

    /// 地图停在新位置、附近地点请求却一直没来：最多 1 秒后结束「正在定位…」。
    @Test func locatingSettlesWhenNoNearbyRequestFollows() async throws {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        model.mapWillMove()
        model.mapDidStop(at: Coordinate(latitude: 31.25, longitude: 121.65))
        #expect(model.isLocatingPin)
        try await Task.sleep(for: .milliseconds(1_300))
        #expect(!model.isLocatingPin)
    }

    /// 日志行格式：供 `xcrun simctl location start` 回放。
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

    /// 没同意地图服务：附近只有一项「大头针这里」绕圈，不显示距离、不显示"正在定位…"；
    /// 同意并拿到位置后换回正常的附近列表。
    // MARK: - 等待位置（isAwaitingOrigin）

    /// 点了「大头针这里」时还没有位置：终点坐标保留占位，isAwaitingOrigin = true，好不可点。
    @Test func choosingPreConsentPinBeforeOriginSetsAwaitingOrigin() {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(nil)
        )
        model.isMapServiceAllowed = false
        let pin = model.nearbyPlaces[0]
        #expect(pin.isPreConsentPin)
        // 精确定位已授权但还没拿到坐标：可以选，但终点要等位置。
        #expect(model.canChooseDestination)
        model.choose(pin)

        #expect(model.page == .settings)
        #expect(model.isAwaitingOrigin)
        #expect(!model.canConfirmSettings)
        #expect(model.settingsSubtitle == "正在找你的位置…")
    }

    /// 位置到达后自动修正终点坐标，不再等待。
    @Test func originArrivalFixesAwaitingPinCoordinate() {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(nil)
        )
        model.isMapServiceAllowed = false
        model.choose(model.nearbyPlaces[0])   // isAwaitingOrigin = true
        #expect(model.isAwaitingOrigin)

        let userLocation = Coordinate(latitude: 31.2, longitude: 121.6)
        model.locationState = .precise(userLocation)

        #expect(!model.isAwaitingOrigin)
        #expect(model.canConfirmSettings)
        #expect(model.selectedPlace?.coordinate == userLocation)
        #expect(model.settingsSubtitle == "家门口绕圈")
    }

    /// 距离计算绝不用占位坐标（0,0），等待时 settingsSubtitle 只显示「正在找你的位置…」。
    @Test func awaitingOriginNeverShowsSpuriousDistance() {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: .precise(nil)
        )
        model.isMapServiceAllowed = false
        model.choose(model.nearbyPlaces[0])
        #expect(model.isAwaitingOrigin)
        #expect(model.destinationDistance == nil)
        #expect(!model.settingsSubtitle.contains("公里"))
    }

    @Test func preConsentNearbyShowsSinglePinLoopRow() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let shop = Place(id: "shop", name: "便利店", subtitle: "", coordinate: Coordinate(latitude: 31.201, longitude: 121.6))
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([Place.pin(at: center, name: "科苑路"), shop])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )
        model.isMapServiceAllowed = false

        #expect(model.nearbyPlaces.count == 1)
        let only = model.nearbyPlaces[0]
        #expect(only.name == "大头针这里")
        #expect(only.isPreConsentPin)
        #expect(model.placeDetail(only) == "从这里出发跑一圈")
        #expect(!model.placeDetail(only).contains("离你"))
        #expect(!model.showsNearbySkeleton)
        #expect(!model.isNearbyEmpty)

        model.mapWillMove()
        #expect(!model.isLocatingPin)
        model.mapDidStop(at: center)
        #expect(!model.isLocatingPin)

        model.isMapServiceAllowed = true
        await model.loadNearby(around: center)
        #expect(model.nearbyPlaces.map(\.name) == ["科苑路", "便利店"])
        #expect(!(model.nearbyPlaces.first?.isPreConsentPin ?? true))
    }

    /// 定位被拒：只出"打开定位后才能规划路线"提示，不显示"正在定位…"。
    @Test func deniedLocationNeverShowsLocatingPin() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([Place.pin(at: center, name: "科苑路")])),
            preferences: isolatedPreferences(),
            locationState: .denied
        )
        #expect(model.locationPrompt == "打开定位后才能规划路线")
        model.mapWillMove()
        #expect(!model.isLocatingPin)
        model.mapDidStop(at: center)
        #expect(!model.isLocatingPin)
    }

    // MARK: - 选点页

    @Test func nearbyListShowsPinPlaceFirstThenNearbyPlaces() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let pin = Place.pin(at: center, name: "科苑路")
        let shop = Place(id: "shop", name: "便利店", subtitle: "", coordinate: Coordinate(latitude: 31.2005, longitude: 121.6))
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .success([pin, shop])),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )

        await model.loadNearby(around: center)

        #expect(model.nearbyPlaces.map(\.name) == ["科苑路", "便利店"])
        #expect(model.isLoadingNearby == false)
    }

    @Test func nearbyFailureKeepsOnlyPinnedLocation() async {
        let center = Coordinate(latitude: 31.2, longitude: 121.6)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: StubNearbySearch(result: .failure(StubError())),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )

        await model.loadNearby(around: center)

        #expect(model.nearbyPlaces.count == 1)
        #expect(model.nearbyPlaces.first?.name == "地图上的位置")
        #expect(model.nearbyPlaces.first?.coordinate == center)
        #expect(model.errorMessage == nil)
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

        #expect(model.page == .route)
        #expect(model.plan?.recommended.distanceMeters == 5_000)
        #expect(model.isPlanning == false)
    }

    @Test func changingParametersOnRoutePageReplans() async {
        // 跑步 6 分/公里：5 公里直达 30 分钟，期望 20 分钟只有直达。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.plan?.recommended.durationSeconds.rounded() == 1_800)

        // 改为 7 分/公里：35 分钟。
        model.choosePace(Pace(activity: .running, value: 7))
        #expect(model.plan == nil)
        #expect(model.isPlanning)
        await model.planning?.value
        #expect(model.plan?.recommended.durationSeconds.rounded() == 2_100)

        // 改为骑行 24 公里/小时：5 公里 750 秒。
        model.chooseActivity(.cycling)
        await model.planning?.value
        #expect(model.plan?.recommended.durationSeconds.rounded() == 750)

        model.chooseDuration(45)
        #expect(model.plan == nil)
        await model.planning?.value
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

        #expect(model.page == .picker)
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
        #expect(model.page == .picker)
    }

    /// 下滑关闭运动设置：回到未选中的选点页，搜索词保留。
    @Test func closingRoutePageReturnsToUnselectedPickerAndKeepsQuery() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        model.destinationQuery = "终点"
        await model.planning?.value
        #expect(model.plan != nil)

        model.closeRoutePage()

        #expect(model.page == .picker)
        #expect(model.plan == nil)
        #expect(model.selectedPlace == nil)
        #expect(model.destinationQuery == "终点")
    }

    @Test(arguments: [LocationState.approximate(nil), .denied, .restricted])
    func placesAreNotChoosableWithoutPreciseLocation(state: LocationState) {
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            preferences: isolatedPreferences(),
            locationState: state
        )

        #expect(model.canChooseDestination == false)
        #expect(model.locationPrompt != nil)
        #expect(model.offersLocationSettings)

        model.choose(destination)

        #expect(model.page == .picker)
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
        #expect(model.offersLocationSettings == false)
    }

    @Test func staleNearbyRequestDoesNotOverwriteNewerList() async {
        let old = Coordinate(latitude: 31.2, longitude: 121.6)
        let new = Coordinate(latitude: 31.3, longitude: 121.7)
        let model = PlannerModel(
            planner: RoutePlanner(routing: StubRouteProvider(direct: .failure(StubError()))),
            placeSearch: StubPlaceSearch(),
            nearbySearch: DelayedNearbySearch(slowCoordinate: old),
            preferences: isolatedPreferences(),
            locationState: .precise(origin)
        )

        let stale = Task { await model.loadNearby(around: old) }
        await Task.yield()
        await model.loadNearby(around: new)
        #expect(model.nearbyPlaces.first?.coordinate == new)
        #expect(model.isLoadingNearby == false)

        await stale.value
        #expect(model.nearbyPlaces.first?.coordinate == new)
        #expect(model.isLoadingNearby == false)
    }

    // MARK: - 时长下限

    @Test func raisesRememberedDurationToFloorWithoutWritingBack() async {
        // 跑步 6 分/公里：直达 5.1 公里 = 30.6 分钟，向上取整到 35 分钟档。记忆值 20。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeModel(routes: routes, durationMinutes: 20)

        await model.planning?.value

        #expect(model.durationFloor == 35)
        #expect(model.durationMinutes == 35)
        #expect(model.durationAdjustmentNotice == "你设的 20 分钟走不到这里，已按直达时长调整为 35 分钟。")
        #expect(model.preferences.integer(forKey: "duration") == 20)
        #expect(model.errorMessage == nil)
        #expect(model.plan != nil)
        #expect(model.navigationContext?.targetDurationSeconds == 2_100.0)
    }

    @Test func wheelListsAllOptionsAndManualChoiceWritesBack() async {
        // 直达 5.1 公里 = 30.6 分钟，下限 35。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.durationOptions.first == 10)
        #expect(model.durationOptions.last == 90)
        #expect(model.durationMinutes == 35)
        #expect(model.preferences.integer(forKey: "duration") == 20)

        model.chooseDuration(50)
        await model.planning?.value
        #expect(model.durationMinutes == 50)
        #expect(model.preferences.integer(forKey: "duration") == 50)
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
        await model.planning?.value
        #expect(model.durationFloor == 35)
        #expect(model.durationMinutes == 35)
        #expect(model.durationAdjustmentNotice == "你设的 20 分钟走不到这里，已按直达时长调整为 35 分钟。")
        #expect(model.navigationContext?.targetDurationSeconds == 2_100.0)

        // 骑行 24 公里/小时 = 12.5 分钟，下限 15，低于记忆值：不再提示。
        model.chooseActivity(.cycling)
        await model.planning?.value
        #expect(model.durationFloor == 15)
        #expect(model.durationMinutes == 20)
        #expect(model.durationAdjustmentNotice == nil)
        #expect(model.preferences.integer(forKey: "duration") == 20)
    }

    // MARK: - Helpers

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
            locationState: locationState ?? .precise(origin)
        )
        model.chooseActivity(.running)
        model.choosePace(Pace(activity: .running, value: 6))
        model.chooseDuration(durationMinutes)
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
private final class StubRouteProvider: RouteProvider, @unchecked Sendable {
    private let lock = NSLock()
    var direct: Result<RawRoute, Error>
    private var detours: [Result<RawRoute, Error>]
    private(set) var detourRequestCount = 0

    init(direct: Result<RawRoute, Error>, detours: [Result<RawRoute, Error>] = []) {
        self.direct = direct
        self.detours = detours
    }

    func queueDetours(_ results: [Result<RawRoute, Error>]) {
        lock.withLock { detours.append(contentsOf: results) }
    }

    func route(from origin: Coordinate, to destination: Coordinate, via waypoints: [Coordinate], activity: Activity) async throws -> RawRoute {
        let result: Result<RawRoute, Error> = lock.withLock {
            guard !waypoints.isEmpty else { return direct }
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

private struct StubPlaceSearch: PlaceSearching {
    var places: [Place] = []

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        places
    }
}

private final class RecordingPlaceSearch: PlaceSearching, @unchecked Sendable {
    private let lock = NSLock()
    private var near: Coordinate?
    var lastNear: Coordinate? { lock.withLock { near } }

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        lock.withLock { near = coordinate }
        return []
    }
}

/// 对指定坐标的请求延迟返回，用来模拟晚到的过期结果；每次返回以该坐标为唯一一项。
private struct DelayedNearbySearch: NearbyPlaceSearching {
    let slowCoordinate: Coordinate

    func places(near coordinate: Coordinate) async throws -> [Place] {
        if coordinate == slowCoordinate { try await Task.sleep(for: .milliseconds(600)) }
        return [Place.pin(at: coordinate)]
    }
}

private struct StubNearbySearch: NearbyPlaceSearching {
    let result: Result<[Place], Error>

    func places(near coordinate: Coordinate) async throws -> [Place] {
        try result.get()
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

    @Test func leavesCoordinatesOutsideChinaUnchanged() {
        let tokyo = Coordinate(latitude: 35.6812, longitude: 139.7671)
        #expect(ChinaCoordinates.toGCJ(tokyo) == tokyo)
        #expect(ChinaCoordinates.toWGS(tokyo) == tokyo)
    }
}

/// MapKit 适配器的纯函数：大头针命名、附近列表整理和搜索结果类别。
struct MapKitPlaceServiceTests {
    private let center = Coordinate(latitude: 31.2035, longitude: 121.5880)

    @Test func pinUsesStreetNameFromReverseGeocoding() {
        let geocoded = MapKitPlaceService.GeocodedName(name: "Niudun Road", singleLineAddress: "Niudun Road, Pudong, Shanghai", cityName: "Shanghai")
        #expect(MapKitPlaceService.pinName(geocoded: geocoded, nearby: [], at: center) == "Niudun Road")
    }

    @Test func pinBorrowsNearestPlaceWhenGeocodingOnlyGivesDistrict() {
        // 模拟器实测：31.2035,121.5880 反向地理编码只得到 name=Pudong、地址=Shanghai。
        let geocoded = MapKitPlaceService.GeocodedName(name: "Pudong", singleLineAddress: "Shanghai", cityName: "Shanghai")
        let near = Place(id: "a", name: "食堂", subtitle: "", coordinate: Coordinate(latitude: 31.2038, longitude: 121.5880))
        let farther = Place(id: "b", name: "中学", subtitle: "", coordinate: Coordinate(latitude: 31.2039, longitude: 121.5880))
        #expect(MapKitPlaceService.pinName(geocoded: geocoded, nearby: [farther, near], at: center) == "食堂附近")
    }

    @Test func pinFallsBackToUnnamedWhenNothingSpecificIsClose() {
        let geocoded = MapKitPlaceService.GeocodedName(name: "Pudong", singleLineAddress: "Shanghai", cityName: "Shanghai")
        let far = Place(id: "a", name: "食堂", subtitle: "", coordinate: Coordinate(latitude: 31.2045, longitude: 121.5880))
        #expect(MapKitPlaceService.pinName(geocoded: geocoded, nearby: [far], at: center) == "地图上的位置")
        #expect(MapKitPlaceService.pinName(geocoded: nil, nearby: [], at: center) == "地图上的位置")
    }

    @Test func nearbyListSortsDeduplicatesAndDropsFarPlaces() {
        let a = Place(id: "a1", name: "A", subtitle: "", coordinate: Coordinate(latitude: 31.2040, longitude: 121.5880), category: .office)
        let aAgain = Place(id: "a2", name: "A", subtitle: "", coordinate: Coordinate(latitude: 31.2041, longitude: 121.5880), category: .restaurant)
        let b = Place(id: "b", name: "B", subtitle: "", coordinate: Coordinate(latitude: 31.2036, longitude: 121.5880), category: .subway)
        let tooFar = Place(id: "c", name: "C", subtitle: "", coordinate: Coordinate(latitude: 31.2100, longitude: 121.5880))
        let list = MapKitPlaceService.nearbyList([aAgain, tooFar, a, b], around: center)
        #expect(list.map(\.id) == ["b", "a1"])
        #expect(list.map(\.category) == [.subway, .office])
    }

    @Test func searchResultCategoryComesFromPointOfInterestCategory() {
        #expect(MapKitPlaceService.category(for: .publicTransport) == .subway)
        #expect(MapKitPlaceService.category(for: .cafe) == .restaurant)
        #expect(MapKitPlaceService.category(for: .park) == nil)
        #expect(MapKitPlaceService.category(for: nil) == nil)
    }
}
