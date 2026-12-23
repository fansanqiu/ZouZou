import Foundation

enum AppError: LocalizedError, Equatable {
    case invalidInput(String)
    case invalidResponse
    case mapServiceUnavailable
    case noRoute
    /// 地图服务正常，但附近找不到回头路可接受的绕圈路线。
    case loopUnavailable
    case locationUnavailable
    case locationUpdateFailed
    /// 算路超过 8 秒还没有结果。
    case planTimedOut
    case preciseLocationRequired
    case tooFarFromRouteStart(maximumMeters: Int)
    case recenterLocationUnavailable
    case pinNameUnavailable

    var errorDescription: String? { description(language: .simplifiedChinese) }

    func description(language: AppLanguage) -> String {
        switch self {
        case .invalidInput(let message): message
        case .invalidResponse:
            language.string("error.map_response", defaultValue: "Apple 地图返回了无法识别的数据。", table: "Planning")
        case .mapServiceUnavailable:
            language.string("error.map_service", defaultValue: "暂时无法连接 Apple 地图，请稍后重试。", table: "Planning")
        case .noRoute:
            language.string("error.no_route", defaultValue: "当前条件下没有可用路线。", table: "Planning")
        case .loopUnavailable:
            language.string("error.no_loop", defaultValue: "这附近不好绕圈。", table: "Planning")
        case .locationUnavailable:
            language.string("error.waiting_for_location", defaultValue: "正在等待当前位置。", table: "Planning")
        case .locationUpdateFailed:
            language.string("error.location_update_failed", defaultValue: "暂时无法更新你的位置。请检查定位服务，然后重试。", table: "Planning")
        case .planTimedOut:
            language.string("error.plan_timeout", defaultValue: "算得太久了，网络可能不太好。", table: "Planning")
        case .preciseLocationRequired:
            language.string("error.precise_location_required", defaultValue: "实时导航需要精确位置", table: "Planning")
        case .tooFarFromRouteStart(let maximumMeters):
            language.string("error.too_far_from_start", defaultValue: "离路线起点超过 \(Formatting.distance(Double(maximumMeters), language: language))", table: "Planning")
        case .recenterLocationUnavailable:
            language.string("error.recenter_location", defaultValue: "暂时无法获取当前位置，请稍后再试。", table: "Planning")
        case .pinNameUnavailable:
            language.string("error.pin_name", defaultValue: "暂时无法获取这个位置的名称，可以直接从这里出发。", table: "Planning")
        }
    }

    static func description(of error: any Error, language: AppLanguage) -> String {
        (error as? AppError)?.description(language: language) ?? error.localizedDescription
    }
}
