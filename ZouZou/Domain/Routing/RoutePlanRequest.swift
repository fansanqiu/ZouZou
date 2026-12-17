import Foundation

/// 一次规划的输入：起点、终点、运动方式、配速、期望总耗时，以及换一批时要避开的路线签名。
struct RoutePlanRequest: Sendable {
    let origin: Coordinate
    let destination: Coordinate
    let activity: Activity
    let pace: Pace
    let targetDuration: TimeInterval
    var excludingSignatures: Set<String> = []
    /// 终点是具体地点（不是大头针）：再近也按点到点规划。
    var forcesPointToPoint = false
}
