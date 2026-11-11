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

    @Test func directLongerThanMaximumGivesOnlyDirectRouteAtTwoHundredForty() async {
        // 跑步 6 分/公里，直达 50 公里 = 300 分钟，超过最大档：下限取 240，只剩 240 一档，结果为直达。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 50_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)

        await model.planning?.value

        #expect(model.durationFloor == 240)
        #expect(model.durationMinutes == 240)
        #expect(model.durationOptions == [240])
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
        (.denied, "需要定位权限才能规划路线", true),
        (.restricted, "需要定位权限才能规划路线", true),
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

    @Test func firstLaunchDefaultsToCyclingAtEighteenAndRunningAtSixMinutes() {
        let model = makeBareModel(preferences: isolatedPreferences())

        #expect(model.activity == .cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 18))

        model.chooseActivity(.running)

        #expect(model.pace == Pace(activity: .running, value: 6))
    }

    @Test func restoresActivityAndPaceAfterRelaunch() {
        let preferences = isolatedPreferences()
        let first = makeBareModel(preferences: preferences)
        first.chooseActivity(.running)
        first.choosePace(Pace(activity: .running, value: 5.25))

        let relaunched = makeBareModel(preferences: preferences)

        #expect(relaunched.activity == .running)
        #expect(relaunched.pace == Pace(activity: .running, value: 5.25))
    }

    @Test func switchingActivityRestoresThatActivitysLastPace() {
        let model = makeBareModel(preferences: isolatedPreferences())
        model.choosePace(Pace(activity: .cycling, value: 25))
        model.chooseActivity(.running)
        model.choosePace(Pace(activity: .running, value: 7.5))

        model.chooseActivity(.cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 25))

        model.chooseActivity(.running)
        #expect(model.pace == Pace(activity: .running, value: 7.5))
    }

    @Test func fallsBackToInitialDefaultsWhenRememberedValuesAreOutOfOptions() {
        let preferences = isolatedPreferences()
        preferences.set("swimming", forKey: "activity")
        preferences.set(18.5, forKey: "pace.cycling")
        preferences.set(3.0, forKey: "pace.running")

        let model = makeBareModel(preferences: preferences)
        #expect(model.activity == .cycling)
        #expect(model.pace == Pace(activity: .cycling, value: 18))

        model.chooseActivity(.running)
        #expect(model.pace == Pace(activity: .running, value: 6))
    }

    @Test func firstLaunchDefaultsToThirtyMinutesFromTwentyThreeOptions() {
        let model = makeBareModel(preferences: isolatedPreferences())

        #expect(model.durationMinutes == 30)
        #expect(TargetDuration.options == [10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60,
                                           75, 90, 105, 120, 135, 150, 165, 180, 195, 210, 225, 240])
    }

    @Test func restoresChosenDurationAfterRelaunch() {
        let preferences = isolatedPreferences()
        makeBareModel(preferences: preferences).chooseDuration(105)

        let relaunched = makeBareModel(preferences: preferences)

        #expect(relaunched.durationMinutes == 105)
    }

    @Test(arguments: [70, 241, 5])
    func fallsBackToThirtyMinutesWhenRememberedDurationIsOutOfOptions(stored: Int) {
        let preferences = isolatedPreferences()
        preferences.set(stored, forKey: "duration")

        #expect(makeBareModel(preferences: preferences).durationMinutes == 30)
    }

    @Test func durationOutsideOptionsCannotBeChosen() {
        let model = makeBareModel(preferences: isolatedPreferences())

        model.chooseDuration(70)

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
        let near = Place(id: "near", name: "附近", subtitle: "", coordinate: Coordinate(latitude: 0.001, longitude: 0))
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
        let near = Place(id: "near", name: "附近", subtitle: "", coordinate: Coordinate(latitude: 0.0005, longitude: 0))
        let model = makeModel(routes: routes, durationMinutes: 10, place: near)

        await model.planning?.value

        #expect(model.durationFloor == 10)
        #expect(model.durationMinutes == 10)
        #expect(model.durationOptions.first == 10)
        #expect(model.durationAdjustmentNotice == nil)
    }

    @Test func placeBeyondTwoHundredMetersIsNotLoop() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 1_000)), detours: [.success(route(row: 1, meters: 5_000))])
        let far = Place(id: "far", name: "远处", subtitle: "", coordinate: Coordinate(latitude: 0.002, longitude: 0))
        let model = makeModel(routes: routes, place: far)

        await model.planning?.value

        #expect(!model.isLoop)
        #expect(model.selectedPlace?.coordinate == far.coordinate)
    }

    @Test func pickerListShowsReturnToStartWhenPinIsNearOrigin() async {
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

        #expect(model.nearbyPlaces.map(\.name) == ["回到起点（绕圈）", "便利店"])
        #expect(model.nearbyPlaces.first?.coordinate == origin)
    }

    /// 回归：起点在附近列表加载后移动到大头针处（定位持续更新），第一项随之变为"回到起点（绕圈）"；
    /// 起点停在旧坐标时第一项保持反向地理编码名。
    @Test func returnToStartFollowsOriginUpdatesAfterNearbyLoaded() async {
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
        #expect(model.nearbyPlaces.first?.name == "回到起点（绕圈）")
    }

    @Test func pickerRowsDescribeDistanceFromOriginExceptReturnToStart() async {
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
        #expect(model.isReturnToStart(loop))
        #expect(model.distanceDescription(to: loop) == nil)
        #expect(!model.isReturnToStart(far))
        #expect(model.distanceDescription(to: far) == "距你 1.2 公里")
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
        #expect(model.page == .route)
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

        // 改为 7.5 分/公里：37.5 分钟。
        model.choosePace(Pace(activity: .running, value: 7.5))
        #expect(model.plan == nil)
        #expect(model.isPlanning)
        await model.planning?.value
        #expect(model.plan?.recommended.durationSeconds.rounded() == 2_250)

        // 改为骑行 18 公里/小时：5 公里 1000 秒。
        model.chooseActivity(.cycling)
        await model.planning?.value
        #expect(model.plan?.recommended.durationSeconds.rounded() == 1_000)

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

    @Test func closingRoutePageReturnsToPickerAndKeepsDestination() async {
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_000)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        model.destinationQuery = "终点"
        await model.planning?.value
        #expect(model.plan != nil)

        model.closeRoutePage()

        #expect(model.page == .picker)
        #expect(model.plan == nil)
        #expect(model.selectedPlace == destination)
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
        #expect(model.durationAdjustmentNotice == "已调整为至少 35 分钟")
        #expect(model.preferences.integer(forKey: "duration") == 20)
        #expect(model.errorMessage == nil)
        #expect(model.plan != nil)
        #expect(model.navigationContext?.targetDurationSeconds == 2_100.0)
    }

    @Test func wheelListsOnlyOptionsAtOrAboveFloorAndManualChoiceWritesBack() async {
        // 直达 5.1 公里 = 30.6 分钟，下限 35。
        let routes = StubRouteProvider(direct: .success(route(row: 0, meters: 5_100)))
        let model = makeModel(routes: routes, durationMinutes: 20)
        await model.planning?.value
        #expect(model.durationOptions.first == 35)
        #expect(model.durationOptions.last == 240)

        // 低于下限的档位不可选，记忆值不变。
        model.chooseDuration(30)
        #expect(model.durationMinutes == 35)
        #expect(model.preferences.integer(forKey: "duration") == 20)

        // 手动拨到下限档位：写回偏好存储，提示消失。
        model.chooseDuration(35)
        #expect(model.preferences.integer(forKey: "duration") == 35)
        #expect(model.durationAdjustmentNotice == nil)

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

        // 7.5 分/公里 = 37.5 分钟，下限 40。
        model.choosePace(Pace(activity: .running, value: 7.5))
        await model.planning?.value
        #expect(model.durationFloor == 40)
        #expect(model.durationMinutes == 40)
        #expect(model.durationAdjustmentNotice == "已调整为至少 40 分钟")
        #expect(model.navigationContext?.targetDurationSeconds == 2_400.0)

        // 骑行 18 公里/小时 = 16.7 分钟，下限 20，等于记忆值：不再提示。
        model.chooseActivity(.cycling)
        await model.planning?.value
        #expect(model.durationFloor == 20)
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
