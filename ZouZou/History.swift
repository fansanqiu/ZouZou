import Foundation

/// 一条历史记录：满 5 分钟的一次运动，从结束卡片的小结得来，只存在这台手机上。
struct HistoryRecord: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date
    let activity: Activity
    /// 实际时长（秒）。
    let elapsedSeconds: TimeInterval
    /// 实际走过的距离（米）。
    let meters: Double
    /// 平均速度（公里/时）；距离太短算不出时为 nil，规则与结束卡片相同。
    let averageKilometersPerHour: Double?
    let coordinates: [Coordinate]
    /// 终点名；绕圈 / 定时往返为 nil。
    let destinationName: String?
}

extension HistoryRecord {
    /// 未满 5 分钟（结束卡片的未成功）不入历史，返回 nil。
    init?(summary: WorkoutSummary) {
        guard EndCardVariant(elapsedSeconds: summary.elapsedSeconds) == .success else { return nil }
        self.init(
            id: UUID(),
            startedAt: summary.startedAt,
            endedAt: summary.endedAt,
            activity: summary.activity,
            elapsedSeconds: summary.elapsedSeconds,
            meters: summary.travelledMeters,
            averageKilometersPerHour: EndCardFormatting.kilometersPerHour(
                seconds: summary.elapsedSeconds, meters: summary.travelledMeters
            ),
            coordinates: summary.coordinates,
            destinationName: summary.destinationName
        )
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

    /// 全部记录，最早写入的在前。
    func all() -> [HistoryRecord] {
        guard let data = try? Data(contentsOf: fileURL),
              let records = try? JSONDecoder().decode([HistoryRecord].self, from: data) else { return [] }
        return records
    }

    /// 追加一条；超过 500 条时丢掉最早的。
    func append(_ record: HistoryRecord) throws {
        try write(Array((all() + [record]).suffix(Self.limit)))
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

/// 历史列表的分组与每行文案：纯函数，日历和「现在」都由外面传入。
enum HistoryList {
    struct Section: Equatable {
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

        var id: HistoryRecord.ID { record.id }
    }

    /// 按出发时间分成本周（从 `calendar` 的一周第一天零点起，界面传周一）与更早；新的在前，空组不出现。
    static func sections(_ records: [HistoryRecord], now: Date, calendar: Calendar) -> [Section] {
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let thisYear = calendar.component(.year, from: now)
        let rows = records
            .sorted { $0.startedAt > $1.startedAt }
            .map { row($0, thisYear: thisYear, calendar: calendar) }
        let thisWeek = rows.filter { $0.record.startedAt >= weekStart }
        let earlier = rows.filter { $0.record.startedAt < weekStart }
        return [Section(title: "本周", rows: thisWeek), Section(title: "更早", rows: earlier)]
            .filter { !$0.rows.isEmpty }
    }

    private static func row(_ record: HistoryRecord, thisYear: Int, calendar: Calendar) -> Row {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: record.startedAt)
        let year = parts.year == thisYear ? "" : "\(parts.year ?? thisYear)年"
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let subtitle = EndCardFormatting.distance(meters: record.meters) + " · "
            + EndCardFormatting.duration(seconds: record.elapsedSeconds, variant: .success)
        return Row(
            record: record,
            title: "\(year)\(parts.month ?? 1)月\(parts.day ?? 1)日 \(time)",
            subtitle: subtitle
        )
    }
}
