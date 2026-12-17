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

    /// 退出后马上重输同一个词，也不能把上一次的结果填进新搜索。
    @Test func exitingAndReenteringSameQueryDiscardsPendingResults() async {
        let request = PendingPlaceRequest<String, [Place]>()
        let model = makeModel(
            search: DeferredPlaceSearch(searchPlaces: { query, _ in await request.perform(query) })
        )
        model.picker.destinationQuery = "公园"
        let pending = Task { await model.picker.search(near: model.origin) }
        var started = request.started.makeAsyncIterator()
        #expect(await started.next() == "公园")

        model.picker.exitSearch()
        model.picker.destinationQuery = "公园"
        await request.complete(with: [destination])
        await pending.value

        #expect(model.picker.searchResults.isEmpty)
    }

    @Test func preciseOriginChangeDiscardsResultsFromPreviousSearchBias() async {
        let request = PendingPlaceRequest<Coordinate?, [Place]>()
        let model = makeModel(
            search: DeferredPlaceSearch(searchPlaces: { _, bias in await request.perform(bias) })
        )
        model.picker.destinationQuery = "公园"
        let pending = Task { await model.picker.search(near: model.origin) }
        var started = request.started.makeAsyncIterator()
        #expect(await started.next() == .some(origin))

        model.locationState = .precise(destination.coordinate)
        await request.complete(with: [destination])
        await pending.value

        #expect(model.picker.searchResults.isEmpty)
    }

    @Test func searchRebiasesWhenManualOriginChangesOrIsCleared() async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = makeModel(search: search, locationState: .denied)
        model.picker.destinationQuery = "公园"
        model.picker.mapDidStop(at: origin)
        model.setManualOriginAtPin()
        model.picker.mapDidStop(at: destination.coordinate)
        await model.picker.search(near: model.origin)
        #expect(search.lastNear == origin)
        model.setManualOriginAtPin()
        await model.picker.search(near: model.origin)
        #expect(search.lastNear == destination.coordinate)
        model.locationState = .precise(origin)
        model.clearManualOrigin()
        await model.picker.search(near: model.origin)
        #expect(search.lastNear == origin)
    }

    @Test func searchFallsBackToSettledMapCenterWhenOriginIsUnavailable() async {
        let search = RecordingPlaceSearch(places: [destination])
        let model = makeModel(search: search, locationState: .denied)
        model.picker.destinationQuery = "  公园\n"
        model.picker.mapDidStop(at: destination.coordinate)

        await model.picker.search(near: model.origin)

        #expect(search.queries == ["公园"])
        #expect(search.lastNear == destination.coordinate)
        #expect(model.picker.searchResults == [destination])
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

    @Test func movingPinDiscardsPreviousAddressEvenWhenItArrivesLast() async {
        let request = PendingPlaceRequest<Coordinate, String>()
        let firstCenter = origin
        let model = makeModel(search: DeferredPlaceSearch(name: { coordinate in
            if coordinate == firstCenter { return await request.perform(coordinate) }
            return "新路"
        }))
        model.picker.mapDidStop(at: firstCenter)
        let pending = Task { await model.picker.updatePinName() }
        var started = request.started.makeAsyncIterator()
        #expect(await started.next() == firstCenter)

        model.picker.mapWillMove()
        model.picker.mapDidStop(at: destination.coordinate)
        await model.picker.updatePinName()
        #expect(model.picker.pinAddress == .resolved("新路"))

        await request.complete(with: "旧路")
        await pending.value

        #expect(model.picker.pinAddress == .resolved("新路"))
        #expect(model.pinPlace.coordinate == destination.coordinate)
        #expect(model.pinPlace.name == "新路")
    }

    @Test func pinNameRequestFailureAlertsOncePerPickerVisit() async {
        let model = makeModel(search: StubPinSearch(.failure(StubError())))
        model.picker.mapDidStop(at: Coordinate(latitude: 31.2, longitude: 121.4))
        await model.picker.updatePinName()
        #expect(model.picker.errorMessage != nil)

        model.picker.errorMessage = nil  // 用户点了「好」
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

/// 服务收到请求后，由测试决定何时返回，即使调用已被作废。
private actor PendingPlaceRequest<Input: Sendable, Output: Sendable> {
    private let start = AsyncStream<Input>.makeStream()
    nonisolated var started: AsyncStream<Input> { start.stream }
    private var response: CheckedContinuation<Output, Never>?

    func perform(_ input: Input) async -> Output {
        await withCheckedContinuation { continuation in
            response = continuation
            start.continuation.yield(input)
            start.continuation.finish()
        }
    }

    func complete(with output: Output) {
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
}
