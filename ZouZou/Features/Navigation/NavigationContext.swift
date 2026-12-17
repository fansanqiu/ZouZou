import Foundation

struct NavigationContext: Sendable {
    let route: RouteCandidate
    let origin: Coordinate
    let destination: Place
    let activity: Activity
    let pace: Pace
    let targetDurationSeconds: TimeInterval
    /// Navigation intent is determined by the plan, not endpoint proximity.
    var isLoop = false

    /// 目标配速换成秒/公里（骑行也换算），小结点评用。
    var targetPaceSecondsPerKilometer: Double {
        switch activity {
        case .walking, .running: pace.value * 60
        case .cycling: 3_600 / pace.value
        }
    }
}
