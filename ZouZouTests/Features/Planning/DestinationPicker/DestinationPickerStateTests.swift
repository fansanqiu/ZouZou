import Foundation
import Testing
@testable import ZouZou

@MainActor
struct DestinationPickerStateTests {
    private let origin = Coordinate(latitude: 0, longitude: 0)
    private let destination = Place(
        id: "dest", name: "公园", subtitle: "",
        coordinate: Coordinate(latitude: 0, longitude: 0.01)
    )

    private func makeModel(
        search: any PlaceSearching = StubPinSearch(.success(Place.unnamedPinName)),
        locationState: LocationState = .precise(Coordinate(latitude: 0, longitude: 0)),
        pinNameTimeout: Duration = .seconds(5)
    ) -> PlannerModel {
        PlannerModel(
            placeSearch: search,
            preferences: UserDefaults(suiteName: "DestinationPickerStateTests.\(UUID())")!,
            locationState: locationState,
            pinNameDelay: .zero,
            pinNameTimeout: pinNameTimeout
        )
    }

    /// 右上关闭或下拉退出搜索：清空关键词与结果，停在选点页。
    @Test func exitingSearchClearsQueryAndResultsAndStaysOnPicker() async {
        let model = makeModel(
            search: RecordingPlaceSearch(places: [destination])
        )
        model.picker.destinationQuery = "公园"
        await model.picker.search(near: model.origin)
        #expect(model.picker.searchResults.map(\.id) == [destination.id])

        model.picker.exitSearch()

        #expect(model.picker.destinationQuery.isEmpty)
        #expect(model.picker.searchResults.isEmpty)
        #expect(!model.picker.isSearching)
        #expect(model.page == .home)
        #expect(model.selectedPlace == nil)
    }

    @Test func submitsTheOriginalSearchQuery() async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = makeModel(search: search)
        model.picker.destinationQuery = " 東京駅  "

        await model.picker.search(near: model.origin)

        #expect(search.queries == [" 東京駅  "])
        #expect(model.picker.destinationQuery == " 東京駅  ")
    }

    /// 退出后马上重输同一个词，也不能把上一次的结果填进新搜索。
    @Test func exitingAndReenteringSameQueryDiscardsPendingResults() async throws {
        let request = PendingPlaceRequest<String, [Place]>()
        let model = makeModel(
            search: DeferredPlaceSearch(searchPlaces: { query, _ in await request.perform(query) })
        )
        model.picker.destinationQuery = "公园"
        try await withPendingRequest(request, returning: [destination]) {
            await model.picker.search(near: model.origin)
        } whilePending: { query in
            try #require(query == "公园")
            model.picker.exitSearch()
            model.picker.destinationQuery = "公园"
        }

        #expect(model.picker.searchResults.isEmpty)
    }

    @Test(arguments: [false, true])
    func searchKeepsItsOriginSnapshotAndResultsWhileLocationAndMapMove(usesManualOrigin: Bool) async throws {
        let request = PendingPlaceRequest<Coordinate?, [Place]>()
        let model = makeModel(
            search: DeferredPlaceSearch(searchPlaces: { _, bias in await request.perform(bias) }),
            locationState: usesManualOrigin ? .denied : .precise(origin)
        )
        if usesManualOrigin {
            model.picker.mapDidStop(at: origin)
            model.setManualOriginAtPin()
        }
        model.picker.destinationQuery = "公园"
        let initialKey = model.searchKey
        try await withPendingRequest(request, returning: [destination]) {
            await model.picker.search(near: model.origin)
        } whilePending: { bias in
            try #require(bias == origin)
            model.locationState = .precise(destination.coordinate)
            #expect(model.searchKey == initialKey)
            model.picker.mapWillMove()
            #expect(model.searchKey == initialKey)
            model.picker.mapDidStop(at: destination.coordinate)
            #expect(model.searchKey == initialKey)
            #expect(model.picker.isSearching)
        }

        #expect(model.picker.searchResults == [destination])
        model.locationState = .precise(origin)
        #expect(model.searchKey == initialKey)
        #expect(model.picker.searchResults == [destination])
    }

    @Test(arguments: [true, false])
    func changingPinDiscardsPendingFallbackAndSearchUsesNewCenter(startsWithMovement: Bool) async throws {
        let request = PendingPlaceRequest<Coordinate?, [Place]>()
        let firstCenter = origin
        let newResult = destination
        let model = makeModel(search: DeferredPlaceSearch(searchPlaces: { _, bias in
            if bias == firstCenter { return await request.perform(bias) }
            return bias == newResult.coordinate ? [newResult] : []
        }), locationState: .denied)
        model.picker.mapDidStop(at: firstCenter)
        model.picker.destinationQuery = "公园"
        let initialKey = model.searchKey
        try await withPendingRequest(request, returning: [Place.pin(at: firstCenter)]) {
            await model.picker.search(near: model.origin)
        } whilePending: { bias in
            try #require(bias == firstCenter)
            if startsWithMovement {
                model.picker.mapWillMove()
            } else {
                model.picker.mapDidStop(at: newResult.coordinate)
            }
            #expect(model.searchKey != initialKey)
            #expect(!model.picker.isSearching)
        }

        #expect(model.picker.searchResults.isEmpty)
        let keyBeforeSettle = model.searchKey
        model.picker.mapDidStop(at: newResult.coordinate)
        #expect((model.searchKey != keyBeforeSettle) == startsWithMovement)
        await model.picker.search(near: model.origin)
        #expect(model.picker.searchResults == [newResult])
    }

    @Test func searchRebiasesWhenManualOriginChangesOrIsCleared() async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = makeModel(search: search, locationState: .denied)
        model.picker.destinationQuery = "公园"
        model.picker.mapDidStop(at: origin)
        model.setManualOriginAtPin()
        let initialKey = model.searchKey
        model.picker.mapDidStop(at: destination.coordinate)
        #expect(model.searchKey == initialKey)
        await model.picker.search(near: model.origin)
        #expect(search.lastNear == origin)
        model.setManualOriginAtPin()
        let updatedKey = model.searchKey
        #expect(updatedKey != initialKey)
        await model.picker.search(near: model.origin)
        #expect(search.lastNear == destination.coordinate)
        model.locationState = .precise(origin)
        model.clearManualOrigin()
        #expect(model.searchKey != updatedKey)
        await model.picker.search(near: model.origin)
        #expect(search.lastNear == origin)
    }

    @Test func searchFallsBackToSettledMapCenterWhenOriginIsUnavailable() async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = makeModel(search: search, locationState: .denied)
        model.picker.mapDidStop(at: origin)
        model.picker.mapWillMove()
        model.picker.destinationQuery = "  公园\n"
        await model.picker.search(near: model.origin)
        #expect(search.queries.isEmpty)

        model.picker.mapDidStop(at: destination.coordinate)
        await model.picker.search(near: model.origin)

        #expect(search.queries == ["  公园\n"])
        #expect(search.lastNear == destination.coordinate)
        #expect(model.picker.searchResults == [destination])
    }

    @Test(arguments: [LocationState.precise(nil), .servicesOff])
    func defaultViewportAllowsImmediateUnbiasedSearch(locationState: LocationState) async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = makeModel(search: search, locationState: locationState)
        model.picker.mapDidStop(at: nil)
        model.picker.destinationQuery = "東京駅"
        await model.picker.search(near: model.origin)

        #expect(search.queries == ["東京駅"])
        #expect(search.lastNear == nil)
        #expect(model.picker.searchResults == [destination])
        #expect(!model.picker.canAimAtDestination)
        let card = PinCardCopy.content(isPinMoving: model.picker.isPinMoving, address: model.picker.pinAddress)
        #expect(card.title == "拖动地图选点")
        #expect(!card.isTappable)
    }

    @Test(arguments: [false, true])
    func firstLocationKeepsTheBrowsedOrFocusedPlace(focusesPlace: Bool) {
        let model = makeModel(locationState: .precise(nil))
        let picker = model.picker
        if focusesPlace {
            picker.focus(destination)
        } else {
            picker.claimInitialCamera()
            picker.mapWillMove()
        }

        model.locationState = .precise(origin)
        #expect(picker.takeInitialCameraTarget(for: model.locationState) == nil)
        picker.mapDidStop(at: destination.coordinate)

        #expect(model.pinPlace.coordinate == destination.coordinate)
        if focusesPlace { #expect(model.pinPlace == destination) }
    }

    @Test(arguments: [false, true])
    func firstUsableLocationSetsTheViewportAtItsAccuracy(approximate: Bool) throws {
        let model = makeModel(locationState: .precise(nil))
        #expect(model.picker.takeInitialCameraTarget(for: model.locationState) == nil)
        model.locationState = approximate ? .approximate(origin) : .precise(origin)

        let target = try #require(model.picker.takeInitialCameraTarget(for: model.locationState))

        #expect(target.coordinate == origin)
        #expect(approximate ? target.spanMeters >= 10_000 : target.spanMeters == 1_000)
        #expect(model.origin == (approximate ? nil : origin))
        #expect(model.canChooseDestination == !approximate)
        #expect(model.picker.takeInitialCameraTarget(for: .precise(destination.coordinate)) == nil)
    }

    @Test func aNewApproximateFixBiasesSearchWithoutBlockingACrossRegionResult() async {
        let singapore = Coordinate(latitude: 1.29, longitude: 103.85)
        let tokyo = Place(id: "tower", name: "東京タワー", subtitle: "東京", coordinate: Coordinate(latitude: 35.66, longitude: 139.75))
        let search = RecordingPlaceSearch(places: [tokyo])
        let model = makeModel(search: search, locationState: .approximate(nil))
        model.picker.destinationQuery = "  東京 タワー\n"
        let unbiasedKey = model.searchKey
        model.locationState = .approximate(singapore)
        #expect(model.searchKey != unbiasedKey)

        await model.picker.search(near: model.pickerSearchOrigin)

        #expect(search.queries == ["  東京 タワー\n"])
        #expect(search.lastNear == singapore)
        #expect(model.picker.searchResults == [tokyo])
        #expect(model.origin == nil)
        #expect(!model.canChooseDestination)
    }

    // MARK: - 大头针取址

    @Test func pinAddressResolvesToTheReverseGeocodedName() async {
        let model = makeModel(search: StubPinSearch(.success("人民路 1 号")))
        #expect(model.picker.pinAddress == .resolving)
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        model.picker.mapDidStop(at: center)
        #expect(model.picker.pinAddress == .resolving)

        await model.picker.updatePinName()

        #expect(model.picker.pinAddress == .resolved("人民路 1 号"))
        #expect(model.pinPlace.name == "人民路 1 号")
    }

    @Test(arguments: [false, true])
    func unnamedPointOfInterestUsesThePlaceOrFallsBackToThePin(resolvesPlace: Bool) async {
        let model = makeModel(search: StubPinSearch(.success("人民路 1 号")))
        let place = destination
        model.picker.focusUnnamedPointOfInterest(at: place.coordinate) { resolvesPlace ? place : nil }
        model.picker.mapWillMove()
        model.picker.mapDidStop(at: place.coordinate)
        #expect(model.picker.pinAddress == .resolving)

        await model.picker.updatePinName()

        #expect(model.page == .home)
        #expect(model.pinPlace.coordinate == place.coordinate)
        #expect(model.pinPlace.isPin == !resolvesPlace)
        #expect(model.picker.pinAddress == .resolved(resolvesPlace ? place.name : "人民路 1 号"))
    }

    @Test func movingAwayWhileResolvingPointOfInterestDiscardsItsName() async throws {
        let model = makeModel(search: StubPinSearch(.success("新路")))
        let request = PendingPlaceRequest<Coordinate, Place?>()
        let place = destination
        model.picker.focusUnnamedPointOfInterest(at: place.coordinate) { await request.perform(place.coordinate) }

        try await withPendingRequest(request, returning: place) {
            await model.picker.updatePinName()
        } whilePending: { coordinate in
            try #require(coordinate == place.coordinate)
            model.picker.mapWillMove()
            model.picker.mapDidStop(at: origin)
            await model.picker.updatePinName()
        }

        #expect(model.pinPlace.coordinate == origin)
        #expect(model.picker.pinAddress == .resolved("新路"))
    }

    @Test func pinAddressFallsBackToCoordinateWhenGeocodingFails() async {
        let model = makeModel(search: StubPinSearch(.failure(StubError())))
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        model.picker.mapDidStop(at: center)

        await model.picker.updatePinName()

        #expect(model.picker.pinAddress == .failed(center))
    }

    @Test func pinAddressKeepsShownTextWhileDraggingAndChangesWhenMapSettles() async {
        let model = makeModel(search: StubPinSearch(.success("甲路")))
        model.picker.mapDidStop(at: Coordinate(latitude: 31.2, longitude: 121.4))
        await model.picker.updatePinName()
        #expect(model.picker.pinAddress == .resolved("甲路"))

        model.picker.mapWillMove()
        #expect(model.picker.pinAddress == .resolved("甲路"))

        model.picker.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.5))
        #expect(model.picker.pinAddress == .resolving)
    }

    @Test func movingPinDiscardsPreviousAddressEvenWhenItArrivesLast() async throws {
        let request = PendingPlaceRequest<Coordinate, String>()
        let firstCenter = origin
        let model = makeModel(search: DeferredPlaceSearch(name: { coordinate in
            if coordinate == firstCenter { return await request.perform(coordinate) }
            return "新路"
        }))
        model.picker.mapDidStop(at: firstCenter)
        try await withPendingRequest(request, returning: "旧路") {
            await model.picker.updatePinName()
        } whilePending: { coordinate in
            try #require(coordinate == firstCenter)
            model.picker.mapWillMove()
            model.picker.mapDidStop(at: destination.coordinate)
            await model.picker.updatePinName()
            #expect(model.picker.pinAddress == .resolved("新路"))
        }

        #expect(model.picker.pinAddress == .resolved("新路"))
        #expect(model.pinPlace.coordinate == destination.coordinate)
        #expect(model.pinPlace.name == "新路")
    }

    @Test func pinNameRequestFailureAlertsOncePerPickerVisit() async {
        let model = makeModel(search: StubPinSearch(.failure(StubError())))
        model.picker.mapDidStop(at: Coordinate(latitude: 31.2, longitude: 121.4))
        await model.picker.updatePinName()
        #expect(model.picker.errorMessage != nil)

        model.picker.clearError()  // 用户点了「好」
        model.picker.mapDidStop(at: Coordinate(latitude: 31.3, longitude: 121.5))
        await model.picker.updatePinName()
        #expect(model.picker.pinAddress == .failed(Coordinate(latitude: 31.3, longitude: 121.5)))
        #expect(model.picker.errorMessage == nil)
    }

    @Test func pinNameTimeoutCountsAsRequestFailure() async {
        let model = makeModel(search: StubHangingPinSearch(), pinNameTimeout: .zero)
        let center = Coordinate(latitude: 31.2304, longitude: 121.4737)
        model.picker.mapDidStop(at: center)

        await model.picker.updatePinName()

        #expect(model.picker.pinAddress == .failed(center))
        #expect(model.picker.errorMessage != nil)
    }

    @Test func choosingSearchResultMovesPinAndStaysOnPicker() async {
        let park = Place(id: "park", name: "人民公园", subtitle: "南京西路", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        let model = makeModel(search: RecordingPlaceSearch(places: [park]))
        model.picker.mapDidStop(at: origin)
        model.picker.destinationQuery = "公园"
        await model.picker.search(near: model.origin)
        #expect(model.picker.searchResults == [park])

        model.picker.focus(park)

        #expect(model.page == .home)
        #expect(model.selectedPlace == nil)
        #expect(model.pinPlace == park)
        #expect(model.picker.pinAddress == .resolved("人民公园"))
        #expect(model.picker.destinationQuery.isEmpty)
        #expect(model.picker.searchResults.isEmpty)
    }

    @Test func pinKeepsSearchResultWhenMapSettlesOnIt() async {
        // 反向地理编码给不出名字：若被它覆盖，地址行会退成坐标。
        let model = makeModel()
        let park = Place(id: "park", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.picker.mapDidStop(at: origin)
        model.picker.focus(park)

        model.picker.mapWillMove()
        // 地图坐标往返换算后落点有亚米级误差。
        model.picker.mapDidStop(at: Coordinate(latitude: 0.020_005, longitude: 0.01))
        await model.picker.updatePinName()

        #expect(model.pinPlace == park)
        #expect(model.picker.pinAddress == .resolved("人民公园"))
        #expect(model.canChoosePin)
    }

    @Test func draggingAwayFromSearchResultGoesBackToPlainPin() {
        let model = makeModel()
        let park = Place(id: "park", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 0.02, longitude: 0.01))
        model.picker.focus(park)

        model.picker.mapWillMove()
        let elsewhere = Coordinate(latitude: 0.03, longitude: 0.01)
        model.picker.mapDidStop(at: elsewhere)

        #expect(model.pinPlace.isPin)
        #expect(model.pinPlace.coordinate == elsewhere)
        #expect(model.picker.pinAddress == .resolving)
    }
}

private struct StubError: Error {}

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

private struct DeferredPlaceSearch: PlaceSearching {
    var searchPlaces: @Sendable (String, Coordinate?) async -> [Place] = { _, _ in [] }
    var name: @Sendable (Coordinate) async -> String = { _ in Place.unnamedPinName }

    func search(_ query: String, near coordinate: Coordinate?) async throws -> [Place] {
        await searchPlaces(query, coordinate)
    }

    func namePin(at coordinate: Coordinate) async throws -> String { await name(coordinate) }
}

@MainActor
private func withPendingRequest<Input: Sendable, Output: Sendable>(
    _ request: PendingPlaceRequest<Input, Output>,
    returning output: Output,
    perform: @escaping @MainActor () async -> Void,
    whilePending: (Input) async throws -> Void
) async throws {
    let pending = Task {
        await perform()
        request.finishStarting()
    }
    do {
        var started = request.started.makeAsyncIterator()
        let input = try #require(await started.next(), "Expected the service request to start")
        try await whilePending(input)
    } catch {
        await request.complete(with: output)
        await pending.value
        throw error
    }
    await request.complete(with: output)
    await pending.value
}

/// 服务收到请求后，由测试决定何时返回，即使调用已被作废。
private actor PendingPlaceRequest<Input: Sendable, Output: Sendable> {
    private let start = AsyncStream<Input>.makeStream()
    nonisolated var started: AsyncStream<Input> { start.stream }
    private var response: CheckedContinuation<Output, Never>?
    private var completedOutput: Output?

    nonisolated func finishStarting() { start.continuation.finish() }

    func perform(_ input: Input) async -> Output {
        if let completedOutput { return completedOutput }
        return await withCheckedContinuation { continuation in
            response = continuation
            start.continuation.yield(input)
            finishStarting()
        }
    }

    func complete(with output: Output) {
        completedOutput = output
        response?.resume(returning: output)
        response = nil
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

    @Test func changingLanguageTranslatesThePlaceholderAndPreservesResolvedNames() {
        let untitled = PinCardCopy.content(isPinMoving: false, address: .failed(center), language: .english)
        let resolved = PinCardCopy.content(isPinMoving: false, address: .resolved("東京駅"), language: .english)
        #expect(untitled.title == "Unnamed road")
        #expect(resolved.title == "東京駅")
        #expect(untitled.isTappable && resolved.isTappable)
    }
}
