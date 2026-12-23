import Foundation

/// 定位状态：规划页面状态的输入。模糊位置和精确位置附带当前坐标（可能暂时为空）。
enum LocationState: Equatable, Sendable {
    case notDetermined
    case denied
    case restricted
    /// iOS 的定位服务总开关关闭：所有 App 都拿不到位置，与权限被拒是两件事。
    case servicesOff
    case approximate(Coordinate?)
    case precise(Coordinate?)

    var availableCoordinate: Coordinate? {
        switch self {
        case .approximate(let coordinate), .precise(let coordinate): coordinate
        default: nil
        }
    }
}
