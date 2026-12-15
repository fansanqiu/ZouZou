@preconcurrency import CoreLocation
import Foundation
import Observation

@MainActor
@Observable
final class LocationService: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private(set) var coordinate: Coordinate?
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var accuracyAuthorization: CLAccuracyAuthorization
    private(set) var locationServicesEnabled = true
    private(set) var errorMessage: String?
    @ObservationIgnored private var plannerAccess: PlannerLocationAccess
    @ObservationIgnored private let queryLocationServicesEnabled: @Sendable () -> Bool
    /// 最近一次后台查询；测试等它完成。
    @ObservationIgnored private(set) var locationServicesTask: Task<Void, Never>?

    /// 定位状态：未决定、已拒绝、受限、服务关闭、模糊位置、精确位置。
    var state: LocationState {
        guard locationServicesEnabled else { return .servicesOff }
        return switch authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        default: accuracyAuthorization == .fullAccuracy ? .precise(coordinate) : .approximate(coordinate)
        }
    }

    init(
        manager: CLLocationManager = CLLocationManager(),
        locationServicesEnabled: @escaping @Sendable () -> Bool = { CLLocationManager.locationServicesEnabled() }
    ) {
        self.manager = manager
        self.queryLocationServicesEnabled = locationServicesEnabled
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        plannerAccess = PlannerLocationAccess(authorization: manager.authorizationStatus, accuracy: manager.accuracyAuthorization)
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // 起点要跟上实际位置：位置移动超过 5 米才回报，避免无谓刷新。
        manager.distanceFilter = 5
        refreshUpdates()
        refreshLocationServicesEnabled()
    }

    /// 后台查询系统定位服务总开关：Core Location 提示该查询可能阻塞主线程。
    /// 授权变化、回到前台、进入首页时调用。
    func refreshLocationServicesEnabled() {
        locationServicesTask?.cancel()
        let query = queryLocationServicesEnabled
        locationServicesTask = Task { [weak self] in
            let enabled = await Task.detached { query() }.value
            guard !Task.isCancelled else { return }
            self?.locationServicesEnabled = enabled
        }
    }

    // The prompt completion can precede our delegate update. Remember when access changed
    // so even another tap cannot use an approximate fix still held by MapKit.
    func currentPlannerAccess(at now: Date = .now) -> PlannerLocationAccess {
        plannerAccess.update(authorization: manager.authorizationStatus, accuracy: manager.accuracyAuthorization, at: now)
        return plannerAccess
    }

    var plannerAccuracyAuthorization: CLAccuracyAuthorization { manager.accuracyAuthorization }

    func requestPlannerAuthorization() {
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func requestPlannerPreciseAuthorization(completion: @escaping @MainActor () -> Void) {
        guard Self.shouldUpdate(authorization: manager.authorizationStatus),
              manager.accuracyAuthorization == .reducedAccuracy else {
            completion()
            return
        }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "PlannerRecenter") { _ in
            // A nil error only means the user answered; it does not imply they granted access.
            Task { @MainActor in completion() }
        }
    }

    /// 只在用户真正需要当前位置时才弹系统授权（首次点「回到当前位置」或「去这里」），冷启动不主动索取。
    func requestAuthorizationIfNeeded() {
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    private func refreshUpdates() {
        if Self.shouldUpdate(authorization: manager.authorizationStatus) {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
            coordinate = nil
        }
    }

    static func shouldUpdate(authorization: CLAuthorizationStatus) -> Bool {
        authorization == .authorizedAlways || authorization == .authorizedWhenInUse
    }

    func clearError() {
        errorMessage = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        _ = currentPlannerAccess()
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        refreshUpdates()
        refreshLocationServicesEnabled()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard Self.shouldUpdate(authorization: manager.authorizationStatus),
              let value = locations.last else { return }
        coordinate = Coordinate(latitude: value.coordinate.latitude, longitude: value.coordinate.longitude)
        errorMessage = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code != .locationUnknown else { return }
        errorMessage = error.localizedDescription
    }
}
