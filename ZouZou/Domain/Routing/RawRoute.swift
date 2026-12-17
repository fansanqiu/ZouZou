import Foundation

struct RawRoute: Sendable {
    let distanceMeters: Double
    let coordinates: [Coordinate]
    let navigationSteps: [NavigationStep]
    let expectedTravelTime: TimeInterval?

    init(distanceMeters: Double, coordinates: [Coordinate], navigationSteps: [NavigationStep], expectedTravelTime: TimeInterval? = nil) {
        self.distanceMeters = distanceMeters
        self.coordinates = coordinates
        self.navigationSteps = navigationSteps
        self.expectedTravelTime = expectedTravelTime
    }

    /// Walking/cycling use Apple's direct ETA; running requests walking geometry but still uses running pace.
    func directDuration(activity: Activity, pace: Pace) -> TimeInterval {
        if activity != .running, let expectedTravelTime, expectedTravelTime.isFinite, expectedTravelTime > 0 {
            return expectedTravelTime
        }
        return pace.duration(for: distanceMeters)
    }
}
