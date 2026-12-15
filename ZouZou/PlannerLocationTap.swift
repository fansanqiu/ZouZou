@preconcurrency import CoreLocation
import Foundation

struct PlannerLocationAccess: Equatable {
    private(set) var authorization: CLAuthorizationStatus
    private(set) var accuracy: CLAccuracyAuthorization
    private(set) var changedAt: Date?

    init(authorization: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization) {
        self.authorization = authorization
        self.accuracy = accuracy
    }

    var isPrecise: Bool {
        (authorization == .authorizedAlways || authorization == .authorizedWhenInUse) && accuracy == .fullAccuracy
    }

    mutating func update(authorization: CLAuthorizationStatus, accuracy: CLAccuracyAuthorization, at now: Date) {
        guard self.authorization != authorization || self.accuracy != accuracy else { return }
        self.authorization = authorization
        self.accuracy = accuracy
        changedAt = now
    }
}

/// One native blue-dot snapshot, only for a camera action. Its coordinate is already in map space.
struct PlannerLocationFix {
    let coordinate: CLLocationCoordinate2D
    let timestamp: Date
    let horizontalAccuracy: CLLocationAccuracy

    init?(coordinate: CLLocationCoordinate2D, location: CLLocation) {
        guard CLLocationCoordinate2DIsValid(coordinate), CLLocationCoordinate2DIsValid(location.coordinate) else { return nil }
        self.coordinate = coordinate
        timestamp = location.timestamp
        horizontalAccuracy = location.horizontalAccuracy
    }
}

/// A per-tap lifecycle shared by the UI and the one-shot camera command. An old
/// async result cannot advance a different request or survive cancellation.
struct PlannerLocationRequest: Equatable {
    enum Phase: Equatable {
        case checkingServices, awaitingAuthorization, awaitingPreciseAuthorization, preciseAuthorizationResolved
        case refreshing, applying
    }
    private(set) var id: UUID?
    private(set) var phase: Phase?
    /// A blue dot this recent is used at once; an older one moves the map first, then a newer one corrects it.
    static let cachedFixAge: TimeInterval = 30
    /// The map has moved to an old pre-tap fix and waits, quietly, for a newer one.
    private(set) var isCorrecting = false
    /// A snapshot older than the tap comes from a position the user has not left yet.
    static func isPreTap(_ fix: PlannerLocationFix, tappedAt: Date) -> Bool { fix.timestamp < tappedAt }
    private(set) var tappedAt: Date?
    /// The blue dot's own accuracy ring. Indoors or on Wi-Fi-only fixes it is often 100 to 500 m; a
    /// larger ring is not a place to move the map to.
    static let maxAccuracy: CLLocationAccuracy = 1_000
    /// A real phone's blue-dot timestamp can run a second or so ahead of its own clock; that is not a
    /// future fix. Beyond this much it is.
    static let clockSkew: TimeInterval = 5
    /// Accuracy of the last snapshot refused only for being too coarse, so a timeout can say so.
    private(set) var coarseAccuracy: CLLocationAccuracy?
    private var tapAccess: PlannerLocationAccess?
    private var freshOnlySince: Date?

    mutating func begin(at now: Date, access: PlannerLocationAccess) -> UUID? {
        guard id == nil else { return nil }
        let id = UUID()
        self.id = id
        phase = .checkingServices
        tappedAt = now
        tapAccess = access
        return id
    }

    @discardableResult mutating func advance(_ id: UUID, to next: Phase) -> Bool {
        guard self.id == id else { return false }
        switch (phase, next) {
        case (.checkingServices, .awaitingAuthorization),
             (.awaitingAuthorization, .awaitingPreciseAuthorization),
             (.awaitingPreciseAuthorization, .preciseAuthorizationResolved):
            phase = next
            return true
        default: return false
        }
    }

    mutating func startRefreshing(_ id: UUID, access: PlannerLocationAccess, at now: Date) -> Bool {
        guard self.id == id, access.isPrecise,
              phase == .awaitingAuthorization || phase == .preciseAuthorizationResolved else { return false }
        // For a stable, already-authorized tap, fixes delivered during the async services
        // check count as post-tap. After a permission prompt, wait for a genuinely new fix.
        if tapAccess != access || phase == .preciseAuthorizationResolved { freshOnlySince = now }
        phase = .refreshing
        return true
    }

    mutating func claim(_ id: UUID, fix: PlannerLocationFix, access: PlannerLocationAccess, at now: Date) -> Bool {
        guard self.id == id, phase == .refreshing, let tappedAt, access.isPrecise,
              access.changedAt.map({ fix.timestamp >= $0 }) ?? true else { return false }
        if let freshOnlySince, fix.timestamp < freshOnlySince { return false }
        if (0...Self.maxAccuracy).contains(fix.horizontalAccuracy) == false {
            if fix.horizontalAccuracy > Self.maxAccuracy { coarseAccuracy = fix.horizontalAccuracy }
            return false
        }
        coarseAccuracy = nil
        if Self.isPreTap(fix, tappedAt: tappedAt) {
            // Standing still stops the blue dot from updating, so an old snapshot is the current
            // position rather than a wrong one: moving produces a new delivery. Only its accuracy
            // has to be believable.
            guard access == tapAccess, !isCorrecting else { return false }
            if now.timeIntervalSince(fix.timestamp) > Self.cachedFixAge {
                isCorrecting = true
                return true
            }
        } else {
            let age = now.timeIntervalSince(fix.timestamp)
            guard (-Self.clockSkew...15).contains(age) else { return false }
        }
        phase = .applying
        return true
    }

    mutating func cancel() { self = Self() }
}
