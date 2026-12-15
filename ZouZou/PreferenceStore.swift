import Foundation

/// 偏好存储：规划页读写 `UserDefaults` 的全部入口，连同旧版本数据的迁移。
///
/// 这些读写原来散在 `PlannerModel` 里：初始化时读六项、五个动作里各写一项，
/// 外加两段旧数据迁移。收进这里以后，模型只问「记住的是什么」和「记住这个」。
/// 键名、编码方式和迁移规则都归这一层，模型不再碰 `UserDefaults`。
@MainActor
final class PreferenceStore {
    /// 偏好存储的键。读到的时长规整到最近的档位；配速不再存取。
    enum Key {
        static let activity = "activity"
        static let duration = "duration"
        static let mode = "plannerMode"
        static let lastDeparture = "mapKitLastDeparture"
    }

    private let defaults: UserDefaults

    /// 建好的同时把旧版本数据迁移到现在的键上，之后再读到的都是迁移后的结果。
    init(defaults: UserDefaults) {
        self.defaults = defaults
        migrateLegacyData()
    }

    var activity: Activity? {
        defaults.string(forKey: Key.activity).flatMap(Activity.init(rawValue:))
    }

    /// 记住的期望总耗时：规整到最近的档位，没存过时用默认值。
    var duration: Int {
        (defaults.object(forKey: Key.duration) as? Int).map(TargetDuration.sanitized) ?? TargetDuration.initial
    }

    var mode: PlannerMode {
        defaults.string(forKey: Key.mode).flatMap(PlannerMode.init(rawValue:)) ?? .destination
    }

    /// 上次出发的完整设置；没有或解不出来时为 nil。
    var lastDeparture: LastDeparture? {
        defaults.data(forKey: Key.lastDeparture)
            .flatMap { try? JSONDecoder().decode(LastDeparture.self, from: $0) }
    }

    /// 最近使用：最新在前，最多 `RecentPlaces.limit` 个。
    var recentPlaces: [Place] { RecentPlaces.load(from: defaults) }

    func save(activity: Activity) {
        defaults.set(activity.rawValue, forKey: Key.activity)
    }

    func save(duration minutes: Int) {
        defaults.set(minutes, forKey: Key.duration)
    }

    func save(mode: PlannerMode) {
        defaults.set(mode.rawValue, forKey: Key.mode)
    }

    func save(lastDeparture: LastDeparture) {
        guard let data = try? JSONEncoder().encode(lastDeparture) else { return }
        defaults.set(data, forKey: Key.lastDeparture)
    }

    func save(recentPlaces: [Place]) {
        RecentPlaces.save(recentPlaces, to: defaults)
    }

    // MARK: - 旧数据迁移

    private func migrateLegacyData() {
        // 定时往返已退场：旧用户存下的模式安全忽略，回到「去某地」。
        if defaults.string(forKey: Key.mode) == "timedTrip" {
            defaults.removeObject(forKey: Key.mode)
        }
        MapKitStoredPlaces.migrate(in: defaults)
        // 旧版「定时往返」的出发记录不再可用：丢掉它，其余偏好（运动、时长、最近使用）不动。
        if let storedDeparture = defaults.data(forKey: Key.lastDeparture),
           (try? JSONDecoder().decode(LastDeparture.self, from: storedDeparture)) == nil,
           (try? JSONDecoder().decode(StoredDepartureMode.self, from: storedDeparture))?.mode == "timedTrip" {
            defaults.removeObject(forKey: Key.lastDeparture)
        }
    }
}

/// 最近使用的地点：只从 MapKit 版本的偏好存储读取。
enum RecentPlaces {
    static let key = "mapKitRecentPlaces"
    static let limit = 8
    /// 首页「最近使用」最多显示几条。暂定 3，等真机手感确认后再改。
    static let homeLimit = 3

    /// 首页「最近使用」：最新在前，不含绕圈记录和没有具体名称的旧记录。
    static func home(_ places: [Place]) -> [Place] {
        Array(places.filter { !$0.isLoopRecord && $0.name != Place.unnamedPinName }.prefix(homeLimit))
    }

    static func load(from preferences: UserDefaults) -> [Place] {
        guard let data = preferences.data(forKey: key),
              let places = try? JSONDecoder().decode([Place].self, from: data) else { return [] }
        return Array(places.prefix(limit))
    }

    static func save(_ places: [Place], to preferences: UserDefaults) {
        guard let data = try? JSONEncoder().encode(places) else { return }
        preferences.set(data, forKey: key)
    }

    /// 放到最前；去掉同一个地方的旧记录，超出 8 个时丢掉最旧的。大头针位置换成按坐标的编号，避免互相冲突。
    static func inserting(_ place: Place, into places: [Place]) -> [Place] {
        let entry = place.isPin
            ? Place(id: "recent-\(place.coordinate.latitude),\(place.coordinate.longitude)", name: place.name,
                    subtitle: place.subtitle, coordinate: place.coordinate, category: place.category)
            : place
        // 绕圈记录只留一条（写的都是「我的位置附近 · 绕圈」）；地点之间按同一个地方去重。
        let rest = places.filter { other in
            if entry.isLoopRecord || other.isLoopRecord { return entry.isLoopRecord != other.isLoopRecord }
            return !other.isSamePlace(as: entry) && other.id != entry.id
        }
        return Array(([entry] + rest).prefix(limit))
    }
}

/// 只读出发记录里的模式字符串：旧版「定时往返」记录整体解码会失败，靠它识别并丢掉。
private struct StoredDepartureMode: Decodable {
    let mode: String
}

/// 旧版本把收藏写在 Application Support 下；启动时清理掉这份个人位置数据。
enum LegacyFavorites {
    static func remove(at url: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "ZouZou/favorites.json")) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Legacy records had no coordinate provenance. Never send their coordinates to Apple.
@MainActor
enum MapKitStoredPlaces {
    static func migrate(in preferences: UserDefaults) {
        if let data = preferences.data(forKey: "lastDeparture"),
           var last = try? JSONDecoder().decode(LastDeparture.self, from: data),
           last.mode != .destination, preferences.object(forKey: PreferenceStore.Key.lastDeparture) == nil {
            last.place = nil
            preferences.set(try? JSONEncoder().encode(last), forKey: PreferenceStore.Key.lastDeparture)
        }
        if let data = preferences.data(forKey: "recentPlaces"),
           let places = try? JSONDecoder().decode([Place].self, from: data),
           places.contains(where: \.isLoopRecord), preferences.object(forKey: RecentPlaces.key) == nil {
            // A loop shortcut is semantic: choosing it always binds it to the new session's origin.
            RecentPlaces.save([Place.loopRecord(at: Coordinate(latitude: 0, longitude: 0))], to: preferences)
        }
        preferences.removeObject(forKey: "lastDeparture")
        preferences.removeObject(forKey: "recentPlaces")
    }
}
