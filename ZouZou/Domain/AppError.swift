import Foundation

enum AppError: LocalizedError, Equatable {
    case invalidInput(String)
    case invalidResponse
    case mapServiceUnavailable
    case noRoute
    /// 地图服务正常，但附近找不到回头路可接受的绕圈路线。
    case loopUnavailable
    case locationUnavailable
    /// 算路超过 8 秒还没有结果。
    case planTimedOut

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message): message
        case .invalidResponse: "Apple 地图返回了无法识别的数据。"
        case .mapServiceUnavailable: "暂时无法连接 Apple 地图，请稍后重试。"
        case .noRoute: "当前条件下没有可用路线。"
        case .loopUnavailable: "这附近不好绕圈。"
        case .locationUnavailable: "正在等待当前位置。"
        case .planTimedOut: "算得太久了，网络可能不太好。"
        }
    }
}
