import Foundation

struct SearchKey: Equatable {
    let query: String
    let manualOrigin: Coordinate?
    let enabled: Bool
    let usesApproximateLocation: Bool
    let pinRevision: Int?
}

/// 触发系统定位授权的那一按：允许后执行一次就清掉。
enum AwaitingChoice {
    case place(Place)
    case pin
}

struct PinGeocodeKey: Equatable {
    let center: Coordinate?
    let isMoving: Bool
    let enabled: Bool
    let pointOfInterestRevision: Int
}
