import Foundation

/// 一趟的记录：结束卡片的小结与历史记录是同一份数据，只是存在期不同——卡片当场用完即弃，满 5 分钟的才落盘。
struct HistoryRecord: Codable, Identifiable, Equatable, Sendable {
    /// 小结点「完成」和时间线共用同一个 id：卡片上的震动、历史里的一行都认它。
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let activity: Activity
    /// 实际时长（秒）。
    let elapsedSeconds: TimeInterval
    /// 实际走过的距离（米）。
    let meters: Double
    /// 平均速度（公里/时）；距离太短算不出时为 nil，规则与结束卡片相同。构造时按 `EndCardFormatting.kilometersPerHour` 算出，读旧文件时取存下来的值。
    let averageKilometersPerHour: Double?
    /// 规划时的整条路线（Apple 地图返回的路线点，不是实际走过的）。
    let plannedCoordinates: [Coordinate]
    /// 导航中逐点累积的实际轨迹（未抽样，卡片上的路线小图用它）；落盘前按 `HistoryTrack.minimumSpacingMeters` 抽样。
    var travelledCoordinates: [Coordinate]
    /// 终点名；绕圈为 nil。
    let destinationName: String?

    // 小结点评用的三项：只有当场的那一趟有值，不落盘（历史界面不读）。
    /// 期望总时长（分钟）。
    var targetMinutes: Int = 0
    /// 点按「结束」提前结束（没到终点）。
    var endedEarly: Bool = false
    /// 所选配速（秒/公里）；点评快慢用。骑行也换算成分/公里。
    var targetPaceSecondsPerKilometer: Double = 0

    init(
        id: UUID = UUID(),
        startedAt: Date,
        endedAt: Date,
        activity: Activity,
        elapsedSeconds: TimeInterval,
        meters: Double,
        plannedCoordinates: [Coordinate],
        travelledCoordinates: [Coordinate] = [],
        destinationName: String?,
        targetMinutes: Int = 0,
        endedEarly: Bool = false,
        targetPaceSecondsPerKilometer: Double = 0
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activity = activity
        self.elapsedSeconds = elapsedSeconds
        self.meters = meters
        self.averageKilometersPerHour = EndCardFormatting.kilometersPerHour(seconds: elapsedSeconds, meters: meters)
        self.plannedCoordinates = plannedCoordinates
        self.travelledCoordinates = travelledCoordinates
        self.destinationName = destinationName
        self.targetMinutes = targetMinutes
        self.endedEarly = endedEarly
        self.targetPaceSecondsPerKilometer = targetPaceSecondsPerKilometer
    }

    /// 未满 5 分钟（结束卡片的未成功）不入历史。
    var belongsInHistory: Bool {
        EndCardVariant(elapsedSeconds: elapsedSeconds) == .success
    }
}

/// 实际轨迹的抽样：控制 500 条长期记录的文件体积。
enum HistoryTrack {
    /// 抽样最小间距（米）。定位已按 5 米间隔、精度 ≤50 米过滤，20 米约四个定位点一格：
    /// 更密只是把定位噪声记成弯折，白占体积；更疏会把一次转弯画成一根斜线。
    /// 按它算，一条 3 公里散步约 150 个点、一条记录约 6 KB，500 条约 3 MB。
    nonisolated static let minimumSpacingMeters: Double = 20

    /// 首点必留；之后每个点离上次保留点至少 `minimumSpacingMeters` 才留；末点必留。
    /// 空轨迹给空数组，单点原样返回，因此读取方不用单独处理过短的轨迹。
    static func sampled(
        _ track: [Coordinate],
        minimumSpacingMeters: Double = HistoryTrack.minimumSpacingMeters
    ) -> [Coordinate] {
        guard let first = track.first else { return [] }
        var kept = [first]
        var lastKept = first
        for point in track.dropFirst() where point.distance(to: lastKept) >= minimumSpacingMeters {
            kept.append(point)
            lastKept = point
        }
        // 末点必留；它刚好就是上一个保留点时不必重复。
        if let last = track.last, last != lastKept { kept.append(last) }
        return kept
    }
}

extension HistoryRecord {
    private enum CodingKeys: String, CodingKey {
        case id, startedAt, endedAt, activity, elapsedSeconds, meters, averageKilometersPerHour
        case plannedCoordinates, travelledCoordinates, destinationName
        /// 1.3 之前的规划路线键名；只读，写出时用 `plannedCoordinates`。
        case legacyCoordinates = "coordinates"
    }

    /// 旧记录只有规划路线；缺实际轨迹时给空数组，不让整份文件读不出来。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        endedAt = try container.decode(Date.self, forKey: .endedAt)
        activity = try container.decode(Activity.self, forKey: .activity)
        elapsedSeconds = try container.decode(TimeInterval.self, forKey: .elapsedSeconds)
        meters = try container.decode(Double.self, forKey: .meters)
        averageKilometersPerHour = try container.decodeIfPresent(Double.self, forKey: .averageKilometersPerHour)
        plannedCoordinates = try container.decodeIfPresent([Coordinate].self, forKey: .plannedCoordinates)
            ?? container.decodeIfPresent([Coordinate].self, forKey: .legacyCoordinates)
            ?? []
        travelledCoordinates = try container.decodeIfPresent([Coordinate].self, forKey: .travelledCoordinates) ?? []
        destinationName = try container.decodeIfPresent(String.self, forKey: .destinationName)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(endedAt, forKey: .endedAt)
        try container.encode(activity, forKey: .activity)
        try container.encode(elapsedSeconds, forKey: .elapsedSeconds)
        try container.encode(meters, forKey: .meters)
        try container.encodeIfPresent(averageKilometersPerHour, forKey: .averageKilometersPerHour)
        try container.encode(plannedCoordinates, forKey: .plannedCoordinates)
        try container.encode(travelledCoordinates, forKey: .travelledCoordinates)
        try container.encodeIfPresent(destinationName, forKey: .destinationName)
    }
}

extension HistoryRecord {
    /// 落盘前按最小间距抽样实际轨迹；小结当场画路线用的仍是未抽样的原始轨迹。
    var sampledForStorage: HistoryRecord {
        var record = self
        record.travelledCoordinates = HistoryTrack.sampled(travelledCoordinates)
        return record
    }
}

/// 历史仓库：Application Support/History/history.json 一个文件，按写入顺序存，最多 500 条。
/// 文件读不出（没有或损坏）一律当空列表，不崩溃。
struct HistoryStore: Sendable {
    nonisolated static let fileName = "history.json"
    nonisolated static let directoryName = "History"
    /// 超过就丢掉最早写入的。
    nonisolated static let limit = 500

    let directory: URL

    init(directory: URL = HistoryStore.defaultDirectory()) {
        self.directory = directory
    }

    /// Application Support/History/。
    nonisolated static func defaultDirectory() -> URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(directoryName, isDirectory: true)
    }

    private var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// 全部记录，最早写入的在前。读不出来的当没有：调用方只看得到「空」。
    func all() -> [HistoryRecord] {
        (try? load()) ?? []
    }

    /// 全部记录，最早写入的在前。文件不存在给空数组；读不出、解码失败会抛，
    /// 界面用它在「读失败」和「本来就没有」之间分开处理。
    func load() throws -> [HistoryRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([HistoryRecord].self, from: data)
    }

    /// 追加一条；超过 500 条时丢掉最早的。实际轨迹在这一步抽样，写进去的总是抽样过的。
    func append(_ record: HistoryRecord) throws {
        try write(Array((all() + [record.sampledForStorage]).suffix(Self.limit)))
    }

    /// 删掉一条；找不到就什么都不做。
    func remove(id: HistoryRecord.ID) throws {
        try write(all().filter { $0.id != id })
    }

    private func write(_ records: [HistoryRecord]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
    }
}

/// 历史详情要画什么、写什么：纯函数，视图只按结果画。
enum HistoryDetail {
    /// 详情地图上的一条线。
    enum Line: Hashable, Sendable {
        /// 导航中逐点累积的实际轨迹。
        case travelled
        /// 规划时的整条路线。
        case planned
    }

    struct DrawnLine: Equatable, Sendable {
        let line: Line
        let coordinates: [Coordinate]
    }

    /// 实际轨迹先画、规划路线后画：后加的压在上面，两条重合时仍看得出规划路线在哪。
    /// 缺一条就只给另一条；不足两个点连不成线，当作没有。
    static func lines(travelled: [Coordinate], planned: [Coordinate]) -> [DrawnLine] {
        [(Line.travelled, travelled), (.planned, planned)].compactMap { line, coordinates in
            coordinates.count >= 2 ? DrawnLine(line: line, coordinates: coordinates) : nil
        }
    }

    /// 图例的一行：哪种线，写什么。
    struct LegendRow: Equatable, Sendable {
        let line: Line
        let title: String
    }

    /// 图例只说明真的画出来的线，顺序与 `lines` 一致；一条线都没有时是空数组，视图不出图例。
    static func legend(travelled: [Coordinate], planned: [Coordinate], language: AppLanguage = .simplifiedChinese) -> [LegendRow] {
        lines(travelled: travelled, planned: planned).map { drawn in
            LegendRow(line: drawn.line, title: drawn.line.title(in: language))
        }
    }

    /// 地图上的起点与终点。绕圈时两点重合，由终点标记盖住起点。
    struct Endpoints: Equatable, Sendable {
        let origin: Coordinate?
        let destination: Coordinate?
    }

    /// 起终点取规划路线的首尾（旧记录也只有它）；没有规划路线时退回实际轨迹；都没有就一个标记也不给。
    static func endpoints(travelled: [Coordinate], planned: [Coordinate]) -> Endpoints {
        let reference = planned.isEmpty ? travelled : planned
        return Endpoints(origin: reference.first, destination: reference.last)
    }

    /// 详情页下半屏的一行读数。
    struct Reading: Equatable, Sendable {
        let title: String
        let value: String
    }

    /// 距离、时长两列，加一行平均速度（公里/时，一位小数）。格式化沿用结束卡片那一套，不另写。
    static func readings(_ record: HistoryRecord, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> [Reading] {
        [
            Reading(
                title: language.historyAndEndCard("stat.distance", "距离"),
                value: EndCardFormatting.distance(meters: record.meters, language: language, locale: locale)
            ),
            Reading(
                title: language.historyAndEndCard("stat.duration", "时长"),
                value: EndCardFormatting.duration(seconds: record.elapsedSeconds, variant: .success, language: language)
            ),
            Reading(
                title: language.historyAndEndCard("stat.speed", "平均速度"),
                value: EndCardFormatting.speed(kilometersPerHour: record.averageKilometersPerHour, language: language, locale: locale)
            ),
        ]
    }
}

private extension HistoryDetail.Line {
    func title(in language: AppLanguage) -> String {
        switch self {
        case .travelled: language.historyAndEndCard("history.legend.travelled", "实际轨迹")
        case .planned: language.historyAndEndCard("history.legend.planned", "规划路线")
        }
    }
}

/// 历史列表的分组与每行文案：纯函数，日历和「现在」都由外面传入。
enum HistoryList {
    /// 列表这一刻该画什么。`nil` 是「还没读完」，必须有可见内容：
    /// 早先 nil 时整个 body 是空的，`.task` 于是挂不上、永远不读，白板卡死。
    enum Content: Equatable {
        /// 文件还在读：给转圈，同时让导航栏出来。
        case loading
        /// 读完了，一条也没有。
        case empty
        /// 读完了，有记录。
        case list([Section])
    }

    /// 记录为 nil（还没读完）给 `.loading`，读完但一条没有给 `.empty`，其余按周分组。
    static func content(_ records: [HistoryRecord]?, now: Date, calendar: Calendar, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> Content {
        guard let records else { return .loading }
        let sections = sections(records, now: now, calendar: calendar, language: language, locale: locale)
        return sections.isEmpty ? .empty : .list(sections)
    }

    struct Section: Equatable {
        let isThisWeek: Bool
        /// 「本周」或「更早」。
        let title: String
        let rows: [Row]
    }

    struct Row: Equatable, Identifiable {
        let record: HistoryRecord
        /// 「12月7日 07:05」；不是今年的带年份「2025年12月7日 07:05」。
        let title: String
        /// 「3.7 公里 · 32 分钟」。
        let subtitle: String
        let spokenLabel: String

        var id: HistoryRecord.ID { record.id }
    }

    /// 按出发时间分成本周（从 `calendar` 的一周第一天零点起，界面传周一）与更早；新的在前，空组不出现。
    static func sections(_ records: [HistoryRecord], now: Date, calendar: Calendar, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> [Section] {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let rows = records
            .sorted { $0.startedAt > $1.startedAt }
            .map { row($0, now: now, calendar: calendar, language: language, locale: locale) }
        let thisWeek = rows.filter { $0.record.startedAt >= weekStart }
        let earlier = rows.filter { $0.record.startedAt < weekStart }
        return [
            Section(isThisWeek: true, title: language.historyAndEndCard("history.group.thisWeek", "本周"), rows: thisWeek),
            Section(isThisWeek: false, title: language.historyAndEndCard("history.group.earlier", "更早"), rows: earlier),
        ].filter { !$0.rows.isEmpty }
    }

    static func title(for record: HistoryRecord, now: Date, calendar: Calendar, language: AppLanguage, locale: Locale? = nil) -> String {
        let date = record.startedAt
        let style = Date.FormatStyle(locale: locale ?? language.locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day().hour().minute()
        let isThisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(isThisYear ? style : style.year())
    }

    private static func row(_ record: HistoryRecord, now: Date, calendar: Calendar, language: AppLanguage, locale: Locale?) -> Row {
        let title = title(for: record, now: now, calendar: calendar, language: language, locale: locale)
        let distance = EndCardFormatting.distance(meters: record.meters, language: language, locale: locale)
        let duration = EndCardFormatting.duration(seconds: record.elapsedSeconds, variant: .success, language: language)
        return Row(
            record: record,
            title: title,
            subtitle: language.historyAndEndCard("history.row.subtitle", "\(distance) · \(duration)"),
            spokenLabel: language.historyAndEndCard("history.row.accessibility", "\(title)，\(distance)，\(duration)")
        )
    }
}
