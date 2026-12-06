import Foundation
import SwiftUI
#if !targetEnvironment(simulator)
@preconcurrency import AMapFoundationKit
@preconcurrency import AMapSearchKit
@preconcurrency import MAMapKit
#endif

enum MapProvider: String, CaseIterable, Identifiable {
    case amap
    case personal

    var id: String { rawValue }
    /// 当前构建能否使用该方案。模拟器没有高德库；真机没有配置高德 Key 时高德不可选，自动用个人版备用。
    var isSupported: Bool {
        #if targetEnvironment(simulator)
        self == .personal
        #else
        self == .personal || MapProvider.hasAMapKey
        #endif
    }

    /// 构建时是否注入了高德 iOS Key（未配置时 Info.plist 里是空串或未展开的 $(AMAP_IOS_KEY)）。
    static var hasAMapKey: Bool {
        let value = (Bundle.main.object(forInfoDictionaryKey: "AMapAPIKey") as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && !value.hasPrefix("$(")
    }
    static var defaultProvider: MapProvider {
        #if targetEnvironment(simulator)
        .personal
        #else
        hasAMapKey ? .amap : .personal
        #endif
    }
    var title: String { self == .amap ? "高德地图" : "个人版备用" }
    var consentKey: String { self == .amap ? "amapServiceConsent" : "publicServiceConsent" }
    var consentMessage: String {
        switch self {
        case .amap:
            "地图、地点搜索和路线规划使用高德 SDK（高德软件有限公司）。SDK 会处理位置信息、设备信息和网络信息，用于地图展示、地点检索、算路及服务安全。当前位置、搜索词、地图视区、起终点和中间点会发送给高德。详见高德隐私政策。"
        case .personal:
            "地图使用 OpenFreeMap，地点搜索使用 Apple 地图，算路使用 Valhalla。地图视区、搜索词、当前位置、终点及中间点会发送给相应服务。公共服务没有可用性保证。"
        }
    }

    @MainActor func makeModel(preferences: UserDefaults = .standard) -> PlannerModel {
        let hasConsent = preferences.bool(forKey: consentKey)
        #if !targetEnvironment(simulator)
        if self == .amap {
            return PlannerModel(
                planner: RoutePlanner(routing: AMapRouteService()),
                placeSearch: AMapPlaceService(),
                preferences: preferences,
                isMapServiceAllowed: hasConsent
            )
        }
        #endif
        return PlannerModel(preferences: preferences, isMapServiceAllowed: hasConsent)
    }

    func makePlanner() -> RoutePlanner {
        #if targetEnvironment(simulator)
        RoutePlanner()
        #else
        self == .amap ? RoutePlanner(routing: AMapRouteService()) : RoutePlanner()
        #endif
    }
}

#if !targetEnvironment(simulator)
@MainActor
enum AMapConfiguration {
    static var key: String {
        let value = (Bundle.main.object(forInfoDictionaryKey: "AMapAPIKey") as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("$(") ? "" : value
    }

    static func prepare() throws {
        guard UserDefaults.standard.bool(forKey: MapProvider.amap.consentKey) else {
            throw AppError.invalidInput("请先阅读并同意高德地图服务说明。")
        }
        guard !key.isEmpty else { throw AppError.invalidInput("尚未配置高德 iOS Key，请检查本地 Secrets.xcconfig。") }
        MAMapView.updatePrivacyShow(.didShow, privacyInfo: .didContain)
        MAMapView.updatePrivacyAgree(.didAgree)
        AMapSearchAPI.updatePrivacyShow(.didShow, privacyInfo: .didContain)
        AMapSearchAPI.updatePrivacyAgree(.didAgree)
        AMapServices.shared().apiKey = key
        AMapServices.shared().enableHTTPS = true
    }
}

#endif

struct MapProviderRoot: View {
    @AppStorage("mapProvider") private var storedProvider = MapProvider.defaultProvider.rawValue

    var body: some View {
        let preferred = MapProvider(rawValue: storedProvider) ?? MapProvider.defaultProvider
        let provider = preferred.isSupported ? preferred : .personal
        ContentView(provider: provider) { storedProvider = $0.rawValue }
            .id(provider)
    }
}
