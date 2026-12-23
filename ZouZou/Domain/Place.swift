import Foundation

struct Place: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let coordinate: Coordinate
    /// 地点类别，供列表选图标；适配器给不出时为 nil。
    var category: PlaceCategory? = nil
}

/// 地点类别：由地图服务返回的兴趣点类别（MKPointOfInterestCategory）映射得到。
enum PlaceCategory: String, Codable, Hashable, Sendable {
    case subway
    case residential
    case office
    case restaurant
    case cafe
    case park
    case shopping
    case culture
    case fitness
    case school
    case hospital
    case hotel
    case parking
}

extension Place {
    /// 大头针所在位置的标识：选点页大头针行用它。
    static let pinID = "pin"
    /// 反向地理编码取不到名称时，大头针所在位置的名称。
    static let unnamedPinName = "无名小路"
    /// 大头针所在位置现成的名字。
    static let pinName = "大头针这里"

    static func unnamedPinTitle(language: AppLanguage) -> String {
        language.string("place.unnamed_pin", defaultValue: "无名小路", table: "Planning")
    }

    func displayName(language: AppLanguage) -> String {
        if isLoopRecord && name == Self.loopName {
            return language.string("place.near_my_location", defaultValue: "我的位置附近", table: "Planning")
        }
        guard isPin else { return name }
        switch name {
        case Self.unnamedPinName: return Self.unnamedPinTitle(language: language)
        case Self.pinName:
            return language.string("place.dropped_pin", defaultValue: "大头针这里", table: "Planning")
        default: return name
        }
    }

    /// 最近使用列表的副行：地址。地址为空时没有副行，只显示主行的地点名。
    var recentDetail: String? {
        recentDetail(language: .simplifiedChinese)
    }

    func recentDetail(language: AppLanguage) -> String? {
        if isLoopRecord && subtitle == "绕圈" {
            return language.string("place.loop_detail", defaultValue: "绕圈", table: "Planning")
        }
        let text = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// 绕圈记录的名字。
    static let loopName = "我的位置附近"
    /// 最近使用里的绕圈记录：编号带 recent-loop- 前缀，选中时回到原位绕圈。
    static func loopRecord(at coordinate: Coordinate) -> Place {
        Place(id: "recent-loop-\(coordinate.latitude),\(coordinate.longitude)",
              name: loopName, subtitle: "绕圈", coordinate: coordinate)
    }

    /// 是否是一条绕圈记录。
    var isLoopRecord: Bool { id.hasPrefix("recent-loop-") }
    /// 只有「大头针这里」和最近使用里的绕圈记录才可能绕圈；其他地点再近也按「去某地」。
    var canBeLoop: Bool { isPin || isLoopRecord }

    /// 大头针所在位置：坐标保持原值，名称、详细地址与类别来自反向地理编码。
    static func pin(
        at coordinate: Coordinate,
        name: String = unnamedPinName,
        subtitle: String = "",
        category: PlaceCategory? = nil
    ) -> Place {
        Place(id: pinID, name: name, subtitle: subtitle, coordinate: coordinate, category: category)
    }

    /// 是否为大头针所在位置。
    var isPin: Bool { id == Self.pinID }

    /// 同一个地方的判定半径（米）：两个坐标相距不到它就算同一个地方，与编号无关。
    static let samePlaceRadius: Double = 30

    /// 与另一个地点是否是同一个地方：编号相同（大头针位置的编号都一样，不算），或相距不到 `samePlaceRadius`。
    func isSamePlace(as other: Place) -> Bool {
        (id == other.id && !isPin) || coordinate.distance(to: other.coordinate) < Self.samePlaceRadius
    }
}
