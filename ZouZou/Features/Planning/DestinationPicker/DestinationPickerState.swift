import Foundation
import Observation

/// 大头针下面那一行地址的三种状态。
enum PinAddress: Equatable {
    /// 地图停下后正在反向地理编码。
    case resolving
    case resolved(String)
    /// 查不到名称：显示占位名。
    case failed(Coordinate)
}

@MainActor
@Observable
final class DestinationPickerState {
    var isActive = true {
        didSet {
            guard oldValue != isActive, !isActive else { return }
            invalidateSearch()
            pinGeneration += 1
            isPinMoving = false
            didAlertAboutPinNameFailure = false
            errorMessage = nil
        }
    }

    var destinationQuery = "" {
        didSet {
            guard oldValue != destinationQuery else { return }
            invalidateSearch()
            searchResults = []
        }
    }
    private var trimmedQuery: String { destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasSearchQuery: Bool { !trimmedQuery.isEmpty }
    private(set) var searchResults: [Place] = []
    private(set) var isSearching = false
    /// 即使移动和停稳发生在同一次视图更新内，停稳后也会重新搜索。
    private(set) var pinSearchRevision = 0

    private(set) var lastMapCenter: Coordinate?
    private(set) var isPinMoving = false
    private(set) var pinAddress: PinAddress = .resolving
    private var pinName = Place.unnamedPinName
    /// 大头针停在搜索结果上时保留具体地点，地图拖走后恢复普通大头针。
    private var focusedPlace: Place?
    /// 坐标往返换算有亚米级误差。
    private static let focusTolerance: Double = 5
    private var didAlertAboutPinNameFailure = false
    var errorMessage: String?

    @ObservationIgnored private var searchGeneration = 0
    @ObservationIgnored private var searchUsesPin = false
    @ObservationIgnored private var pinGeneration = 0
    private let placeSearch: any PlaceSearching
    private let pinNameDelay: Duration
    private let pinNameTimeout: Duration
    private struct PinNameTimeout: Error {}

    init(placeSearch: any PlaceSearching, pinNameDelay: Duration, pinNameTimeout: Duration) {
        self.placeSearch = placeSearch
        self.pinNameDelay = pinNameDelay
        self.pinNameTimeout = pinNameTimeout
    }

    func exitSearch() {
        destinationQuery = ""
    }

    /// 手动起点变更或精确位置的可用性变化时立即作废旧响应。
    func originDidChange() { invalidateSearch() }

    private func invalidateSearch() {
        searchGeneration += 1
        searchUsesPin = false
        isSearching = false
    }

    private func pinSearchBiasDidChange() {
        pinSearchRevision += 1
        guard searchUsesPin else { return }
        invalidateSearch()
        searchResults = []
    }

    func search(near origin: Coordinate?) async {
        guard isActive, !Task.isCancelled, hasSearchQuery, origin != nil || !isPinMoving else { return }
        searchGeneration += 1
        searchUsesPin = origin == nil
        let generation = searchGeneration
        let query = trimmedQuery
        let bias = origin ?? lastMapCenter
        searchResults = []
        isSearching = true
        defer { if generation == searchGeneration { isSearching = false } }
        func isCurrent() -> Bool { !Task.isCancelled && generation == searchGeneration }
        do {
            try await Task.sleep(for: .milliseconds(350))
            guard isCurrent() else { return }
            let results = try await placeSearch.search(query, near: bias)
            guard isCurrent() else { return }
            searchResults = results
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            errorMessage = error.localizedDescription
        }
    }

    var canAimAtDestination: Bool { !isPinMoving && lastMapCenter != nil }

    func pinPlace(near origin: Coordinate?) -> Place {
        if let focusedPlace { return focusedPlace }
        return Place.pin(at: lastMapCenter ?? origin ?? Coordinate(latitude: 0, longitude: 0), name: pinName)
    }

    /// 点搜索结果后，由视图把地图移到该地点。
    func focus(_ place: Place) {
        guard isActive else { return }
        exitSearch()
        pinGeneration += 1
        focusedPlace = place
        lastMapCenter = place.coordinate
        pinName = place.name
        pinAddress = .resolved(place.name)
        isPinMoving = false
    }

    func mapWillMove() {
        guard isActive else { return }
        if !isPinMoving { pinSearchBiasDidChange() }
        isPinMoving = true
        pinGeneration += 1
    }

    func mapDidStop(at center: Coordinate) {
        guard isActive else { return }
        if isPinMoving || lastMapCenter != center { pinSearchBiasDidChange() }
        if let focusedPlace, center.distance(to: focusedPlace.coordinate) < Self.focusTolerance {
            lastMapCenter = center
            isPinMoving = false
            return
        }
        focusedPlace = nil
        if lastMapCenter != center {
            pinGeneration += 1
            pinName = Place.unnamedPinName
            pinAddress = .resolving
            lastMapCenter = center
        }
        isPinMoving = false
    }

    /// 地图停下后反向地理编码。超时和请求失败共用一次提示，无名地点直接显示占位名。
    func updatePinName() async {
        guard isActive, !Task.isCancelled, !isPinMoving, focusedPlace == nil, let center = lastMapCenter else { return }
        pinGeneration += 1
        let generation = pinGeneration
        func isCurrent() -> Bool { !Task.isCancelled && generation == pinGeneration }
        do {
            try await Task.sleep(for: pinNameDelay)
            guard isCurrent() else { return }
            let service = placeSearch
            let timeout = pinNameTimeout
            let name = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask { try await service.namePin(at: center) }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw PinNameTimeout()
                }
                defer { group.cancelAll() }
                return try await group.next() ?? Place.unnamedPinName
            }
            guard isCurrent() else { return }
            if name == Place.unnamedPinName {
                pinAddress = .failed(center)
            } else {
                pinName = name
                pinAddress = .resolved(name)
            }
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            pinAddress = .failed(center)
            guard !didAlertAboutPinNameFailure else { return }
            didAlertAboutPinNameFailure = true
            errorMessage = "暂时无法获取这个位置的名称，可以直接从这里出发。"
        }
    }
}
