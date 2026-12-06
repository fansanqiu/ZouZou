import Foundation

/// Earlier provider-specific approvals do not authorize this combination of Apple services.
enum MapKitConsent {
    static let key = "appleMapServiceConsent"
    static let message = "走走使用 Apple 地图显示地图、查找地点和规划步行或骑行路线。Apple 地图会处理地图视区、搜索词和用于这些功能的坐标（包括起终点及中间点）。你可以不用系统定位，在地图上手动选择起点；实时导航需要精确位置。"

    @MainActor static func makeModel(preferences: UserDefaults = .standard) -> PlannerModel {
        PlannerModel(preferences: preferences, isMapServiceAllowed: preferences.bool(forKey: key))
    }
}
