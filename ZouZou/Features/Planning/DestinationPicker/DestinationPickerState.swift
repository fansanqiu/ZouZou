import Foundation
import Observation

/// 大头针下面那一行地址的状态。
enum PinAddress: Equatable {
    case awaitingSelection
    /// 地图停下后正在反向地理编码。
    case resolving
    case resolved(String)
    /// 查不到名称：显示占位名。
    case failed(Coordinate)

    var resolvedName: String? {
        guard case .resolved(let name) = self, !name.isEmpty else { return nil }
        return name
    }
}

struct PickerCameraTarget: Equatable {
    let coordinate: Coordinate
    var spanMeters = 1_000.0
}

@MainActor
@Observable
final class DestinationPickerState {
    var isActive = true {
        didSet {
            guard oldValue != isActive, !isActive else { return }
            claimInitialCamera()
            invalidateSearch()
            pinGeneration += 1
            pointOfInterestLookup = nil
            isPinMoving = false
            didAlertAboutPinNameFailure = false
            clearError()
        }
    }

    var destinationQuery = "" {
        didSet {
            guard oldValue != destinationQuery else { return }
            invalidateSearch()
            searchResults = []
        }
    }
    var hasSearchQuery: Bool { !destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private(set) var searchResults: [Place] = []
    private(set) var isSearching = false
    /// 即使移动和停稳发生在同一次视图更新内，停稳后也会重新搜索。
    private(set) var pinSearchRevision = 0

    private(set) var lastMapCenter: Coordinate?
    @ObservationIgnored private var didClaimInitialCamera = false
    private(set) var isPinMoving = false
    private(set) var pinAddress: PinAddress = .resolving
    private var pinName = Place.unnamedPinName
    private var pinSubtitle = ""
    private var pinCategory: PlaceCategory? = nil
    /// 大头针对准具体地点时保留该地点，地图拖走后恢复普通大头针。
    private var focusedPlace: Place?
    typealias PointOfInterestLookup = @MainActor @Sendable () async throws -> Place?
    @ObservationIgnored private var pointOfInterestLookup: PointOfInterestLookup?
    private(set) var pointOfInterestRevision = 0
    /// 坐标往返换算有亚米级误差。
    private static let focusTolerance: Double = 5
    private var didAlertAboutPinNameFailure = false
    private var failure: (any Error)?
    var errorMessage: String? { errorMessage(language: .simplifiedChinese) }

    func errorMessage(language: AppLanguage) -> String? {
        failure.map { AppError.description(of: $0, language: language) }
    }

    func clearError() { failure = nil }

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

    func claimInitialCamera() { didClaimInitialCamera = true }

    func takeInitialCameraTarget(for location: LocationState) -> PickerCameraTarget? {
        guard isActive, !didClaimInitialCamera, let coordinate = location.availableCoordinate else { return nil }
        claimInitialCamera()
        if case .approximate = location { return PickerCameraTarget(coordinate: coordinate, spanMeters: 30_000) }
        return PickerCameraTarget(coordinate: coordinate)
    }

    /// 手动起点变更或可用于搜索的定位变化时立即作废旧响应。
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
        let query = destinationQuery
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
            failure = error
        }
    }

    var canAimAtDestination: Bool { !isPinMoving && lastMapCenter != nil }

    func pinPlace(near origin: Coordinate?) -> Place {
        if let focusedPlace { return focusedPlace }
        return Place.pin(
            at: lastMapCenter ?? origin ?? Coordinate(latitude: 0, longitude: 0),
            name: pinName,
            subtitle: pinSubtitle,
            category: pinCategory
        )
    }

    /// 点搜索结果后，由视图把地图移到该地点。
    func focus(_ place: Place) {
        focusPin(at: place.coordinate, place: place, lookup: nil)
    }

    func focusUnnamedPointOfInterest(at coordinate: Coordinate, lookup: @escaping PointOfInterestLookup) {
        focusPin(at: coordinate, place: nil, lookup: lookup)
        pointOfInterestRevision += 1
    }

    private func focusPin(at coordinate: Coordinate, place: Place?, lookup: PointOfInterestLookup?) {
        guard isActive else { return }
        claimInitialCamera()
        exitSearch()
        pinGeneration += 1
        focusedPlace = place
        pointOfInterestLookup = lookup
        lastMapCenter = coordinate
        pinName = place?.name ?? Place.unnamedPinName
        pinSubtitle = place?.subtitle ?? ""
        pinCategory = place?.category
        pinAddress = place.map { .resolved($0.name) } ?? .resolving
        isPinMoving = false
    }

    func mapWillMove() {
        guard isActive else { return }
        if !isPinMoving { pinSearchBiasDidChange() }
        isPinMoving = true
        pinGeneration += 1
    }

    func mapDidStop(at center: Coordinate?) {
        guard isActive else { return }
        guard let center else {
            if lastMapCenter == nil { pinAddress = .awaitingSelection }
            isPinMoving = false
            return
        }
        if isPinMoving || lastMapCenter != center { pinSearchBiasDidChange() }
        let focusedCoordinate = focusedPlace?.coordinate ?? (pointOfInterestLookup == nil ? nil : lastMapCenter)
        if let focusedCoordinate, center.distance(to: focusedCoordinate) < Self.focusTolerance {
            lastMapCenter = center
            isPinMoving = false
            return
        }
        focusedPlace = nil
        pointOfInterestLookup = nil
        if lastMapCenter != center {
            pinGeneration += 1
            pinName = Place.unnamedPinName
            pinSubtitle = ""
            pinCategory = nil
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
            if let lookup = pointOfInterestLookup {
                let place = try? await withPinNameTimeout { try await lookup() }
                guard isCurrent() else { return }
                pointOfInterestLookup = nil
                if let place {
                    focusedPlace = place
                    pinName = place.name
                    pinSubtitle = place.subtitle
                    pinCategory = place.category
                    pinAddress = .resolved(place.name)
                    return
                }
            }
            let service = placeSearch
            let result = try await withPinNameTimeout { try await service.lookupPin(at: center) }
            guard isCurrent() else { return }
            if result.name == Place.unnamedPinName {
                pinSubtitle = ""
                pinCategory = nil
                pinAddress = .failed(center)
            } else {
                pinName = result.name
                pinSubtitle = result.subtitle
                pinCategory = result.category
                pinAddress = .resolved(result.name)
            }
        } catch is CancellationError {
        } catch {
            guard isCurrent() else { return }
            pinAddress = .failed(center)
            guard !didAlertAboutPinNameFailure else { return }
            didAlertAboutPinNameFailure = true
            failure = AppError.pinNameUnavailable
        }
    }

    private func withPinNameTimeout<Value: Sendable>(_ operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let timeout = pinNameTimeout
        return try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await Task.sleep(for: timeout)
                throw PinNameTimeout()
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw CancellationError() }
            return value
        }
    }
}
