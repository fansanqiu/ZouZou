import Foundation
import Testing
@testable import ZouZou

/// 历史仓库：每个测试用自己的临时目录，不碰真实数据。
struct HistoryStoreTests {
    private func makeStore() -> HistoryStore {
        HistoryStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("history-tests-\(UUID().uuidString)", isDirectory: true))
    }

    private func record(_ index: Int) -> HistoryRecord {
        let end = Date(timeIntervalSince1970: 1_800_000_000 + TimeInterval(index) * 3_600)
        return HistoryRecord(
            id: UUID(),
            startedAt: end.addingTimeInterval(-1_800),
            endedAt: end,
            activity: .walking,
            elapsedSeconds: 1_800,
            meters: 3_000,
            plannedCoordinates: [Coordinate(latitude: 31.2, longitude: 121.4), Coordinate(latitude: 31.21, longitude: 121.41)],
            travelledCoordinates: [Coordinate(latitude: 31.2, longitude: 121.4)],
            destinationName: "外滩"
        )
    }

    @Test func emptyWhenNothingWasWritten() {
        #expect(makeStore().all().isEmpty)
    }

    @Test func recordsComeBackInTheOrderTheyWereAppendedAndSurviveANewStore() throws {
        let store = makeStore()
        let first = record(1), second = record(2)
        try store.append(first)
        try store.append(second)
        #expect(store.all() == [first, second])
        #expect(HistoryStore(directory: store.directory).all() == [first, second])
    }

    @Test func keepsAtMost500AndDropsTheOldest() throws {
        let store = makeStore()
        let records = (0...500).map(record)
        for item in records { try store.append(item) }
        let kept = store.all()
        #expect(kept.count == 500)
        #expect(kept.first == records[1])
        #expect(kept.last == records[500])
    }

    @Test func corruptFileReadsAsEmptyAndCanBeWrittenAgain() throws {
        let store = makeStore()
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("not json {".utf8).write(to: store.directory.appendingPathComponent(HistoryStore.fileName))
        #expect(store.all().isEmpty)
        let fresh = record(1)
        try store.append(fresh)
        #expect(store.all() == [fresh])
    }

    @Test func removeDeletesOnlyThatRecord() throws {
        let store = makeStore()
        let first = record(1), second = record(2), third = record(3)
        for item in [first, second, third] { try store.append(item) }
        try store.remove(id: second.id)
        #expect(store.all() == [first, third])
    }

    @Test func fileIsOneJSONFileNamedHistory() {
        #expect(HistoryStore.fileName == "history.json")
        #expect(HistoryStore.limit == 500)
    }
}

/// 结束卡片 → 历史记录：只有满 5 分钟的成功记录才入库。
struct HistoryRecordTests {
    private let origin = Coordinate(latitude: 31.2, longitude: 121.4)

    private func track(meters: [Double]) -> [Coordinate] {
        meters.map { origin.point(bearingDegrees: 90, distanceMeters: $0) }
    }

    /// 一趟的小结就是一条记录：卡片与历史共用同一个类型、同一个 id。
    private func summary(
        seconds: TimeInterval,
        meters: Double = 3_000,
        travelled: [Coordinate] = []
    ) -> HistoryRecord {
        HistoryRecord(
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            endedAt: Date(timeIntervalSince1970: 1_800_001_800),
            activity: .running,
            elapsedSeconds: seconds,
            meters: meters,
            plannedCoordinates: [Coordinate(latitude: 31.2, longitude: 121.4)],
            travelledCoordinates: travelled,
            destinationName: "外滩",
            targetMinutes: 30
        )
    }

    @Test func underFiveMinutesIsNotRecorded() {
        #expect(summary(seconds: 299).belongsInHistory == false)
    }

    @Test func fiveMinutesOrMoreBecomesARecordWithTheEndCardData() {
        let item = summary(seconds: 1_800)
        #expect(item.activity == .running)
        #expect(item.elapsedSeconds == 1_800)
        #expect(item.meters == 3_000)
        #expect(item.averageKilometersPerHour == 6)
        #expect(item.startedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(item.endedAt == Date(timeIntervalSince1970: 1_800_001_800))
        #expect(item.plannedCoordinates == [Coordinate(latitude: 31.2, longitude: 121.4)])
        #expect(item.travelledCoordinates.isEmpty)
        #expect(item.destinationName == "外滩")
        #expect(summary(seconds: 300).belongsInHistory)
    }

    @Test func tooShortADistanceHasNoAverageSpeed() {
        let item = summary(seconds: 600, meters: 40)
        #expect(item.averageKilometersPerHour == nil)
    }

    /// 同一条记录里两条线分开存：规划路线原样保留，实际轨迹到落盘那一步才按最小间距抽样。
    @Test func storesBothThePlannedRouteAndTheSampledTravelledTrack() throws {
        let raw = track(meters: Array(stride(from: 0.0, through: 100, by: 5)))
        let store = HistoryStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("history-tests-\(UUID().uuidString)", isDirectory: true))
        try store.append(summary(seconds: 1_800, travelled: raw))
        let item = try #require(store.all().first)
        #expect(item.plannedCoordinates == [Coordinate(latitude: 31.2, longitude: 121.4)])
        #expect(item.travelledCoordinates == HistoryTrack.sampled(raw))
        #expect(item.travelledCoordinates.count < raw.count)
    }

    /// 没有实际轨迹、或只收到一个点时，记录照写，读取方拿到空数组或单点。
    @Test func emptyOrSinglePointTrackStillMakesARecord() {
        let empty = summary(seconds: 1_800)
        #expect(empty.travelledCoordinates.isEmpty)
        let single = summary(seconds: 1_800, travelled: track(meters: [0]))
        #expect(single.travelledCoordinates.count == 1)
    }
}

/// 实际轨迹抽样：按最小间距丢点，首尾点始终保留，控制 500 条记录的文件体积。
struct HistoryTrackTests {
    private let origin = Coordinate(latitude: 31.2, longitude: 121.4)

    private func track(meters: [Double]) -> [Coordinate] {
        meters.map { origin.point(bearingDegrees: 90, distanceMeters: $0) }
    }

    @Test func emptyOrSinglePointComesBackUnchanged() {
        #expect(HistoryTrack.sampled([]).isEmpty)
        let one = track(meters: [3])
        #expect(HistoryTrack.sampled(one) == one)
        #expect(HistoryTrack.sampled(one, minimumSpacingMeters: 20) == one)
    }

    /// 两点相距不到阈值也都要留：首点和末点不许丢。
    @Test func twoPointsCloserThanTheThresholdAreBothKept() {
        let raw = track(meters: [0, 5])
        #expect(HistoryTrack.sampled(raw, minimumSpacingMeters: 20) == raw)
    }

    /// 每 5 米一个定位点、阈值 12 米：每第三个点留下；末点 100 距上一个只有 10 米，仍保留。
    @Test func keepsEveryThirdPointAndAlwaysTheLastOne() {
        let raw = track(meters: Array(stride(from: 0.0, through: 100, by: 5)))
        #expect(HistoryTrack.sampled(raw, minimumSpacingMeters: 12) == track(meters: [0, 15, 30, 45, 60, 75, 90, 100]))
    }

    /// 弯曲轨迹：除末点那一段，相邻保留点都不小于阈值；方向变化不会被抹平成一串同向点。
    @Test func adjacentKeptPointsAreAtLeastTheMinimumSpacingApart() {
        let raw = (0...40).map { index in
            origin.point(bearingDegrees: Double(index * 3), distanceMeters: Double(index) * 9)
        }
        let sampled = HistoryTrack.sampled(raw, minimumSpacingMeters: 20)
        #expect(sampled.first == raw.first)
        #expect(sampled.last == raw.last)
        #expect(sampled.count > 2)
        for (a, b) in Array(zip(sampled, sampled.dropFirst())).dropLast() {
            #expect(a.distance(to: b) >= 20)
        }
    }

    @Test func sampleSpacingIsTwentyMeters() {
        #expect(HistoryTrack.minimumSpacingMeters == 20)
    }
}

/// 编码兼容：1.3 之前只有规划路线（键名 coordinates）的历史文件仍要读出来，且能继续追加。
struct HistoryCodingTests {
    /// 旧文件里的记录形态：只有 coordinates，没有实际轨迹。
    private struct LegacyRecord: Codable {
        let id: UUID
        let startedAt: Date
        let endedAt: Date
        let activity: Activity
        let elapsedSeconds: TimeInterval
        let meters: Double
        let averageKilometersPerHour: Double?
        let coordinates: [Coordinate]
        let destinationName: String?
    }

    private func makeStore() -> HistoryStore {
        HistoryStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("history-coding-tests-\(UUID().uuidString)", isDirectory: true))
    }

    private func legacyRecord() -> LegacyRecord {
        LegacyRecord(
            id: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            endedAt: Date(timeIntervalSince1970: 1_800_001_800),
            activity: .walking,
            elapsedSeconds: 1_800,
            meters: 3_000,
            averageKilometersPerHour: 6,
            coordinates: [Coordinate(latitude: 31.2, longitude: 121.4)],
            destinationName: "外滩"
        )
    }

    private func writeLegacy(_ records: [LegacyRecord], to store: HistoryStore) throws {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        try data.write(to: store.directory.appendingPathComponent(HistoryStore.fileName))
    }

    @Test func legacyFileWithoutTravelledTrackStillReadsAndKeepsItsPlannedRoute() throws {
        let store = makeStore()
        let legacy = legacyRecord()
        try writeLegacy([legacy], to: store)
        let loaded = store.all()
        #expect(loaded.count == 1)
        #expect(loaded.first?.plannedCoordinates == legacy.coordinates)
        #expect(loaded.first?.travelledCoordinates.isEmpty == true)
    }

    @Test func appendingKeepsRecordsWrittenBeforeTheChange() throws {
        let store = makeStore()
        let legacy = legacyRecord()
        try writeLegacy([legacy], to: store)
        let fresh = HistoryRecord(
            id: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_800_003_600),
            endedAt: Date(timeIntervalSince1970: 1_800_005_400),
            activity: .running,
            elapsedSeconds: 1_800,
            meters: 3_000,
            plannedCoordinates: [Coordinate(latitude: 31.3, longitude: 121.5)],
            travelledCoordinates: [Coordinate(latitude: 31.3, longitude: 121.5)],
            destinationName: "外滩"
        )
        try store.append(fresh)
        let loaded = store.all()
        #expect(loaded.count == 2)
        #expect(loaded.first?.id == legacy.id)
        #expect(loaded.last == fresh)
    }

    /// 新写入的文件用两个一眼能分的键；旧键不再出现。
    @Test func newRecordsEncodePlannedAndTravelledUnderSeparateKeys() throws {
        let record = HistoryRecord(
            id: UUID(),
            startedAt: Date(timeIntervalSince1970: 1_800_000_000),
            endedAt: Date(timeIntervalSince1970: 1_800_001_800),
            activity: .walking,
            elapsedSeconds: 1_800,
            meters: 3_000,
            plannedCoordinates: [Coordinate(latitude: 31.2, longitude: 121.4)],
            travelledCoordinates: [Coordinate(latitude: 31.2, longitude: 121.4)],
            destinationName: "外滩"
        )
        let data = try JSONEncoder().encode(record)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["plannedCoordinates"] != nil)
        #expect(object["travelledCoordinates"] != nil)
        #expect(object["coordinates"] == nil)
        #expect(try JSONDecoder().decode(HistoryRecord.self, from: data) == record)
    }
}

/// 历史列表：本周（周一起）与更早两组，每行主行日期时间、副行「公里 · 分钟」。
struct HistoryListTests {
    /// 固定时区与周一起算，不依赖运行机器的设置。
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 8, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func record(startedAt: Date, seconds: TimeInterval = 1_925, meters: Double = 3_712) -> HistoryRecord {
        HistoryRecord(
            id: UUID(),
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(seconds),
            activity: .walking,
            elapsedSeconds: seconds,
            meters: meters,
            plannedCoordinates: [],
            travelledCoordinates: [],
            destinationName: nil
        )
    }

    private func titles(_ sections: [HistoryList.Section]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: sections.map { ($0.title, $0.rows.map(\.title)) })
    }

    @Test func emptyHistoryHasNoSections() {
        #expect(HistoryList.sections([], now: date(2026, 12, 7), calendar: calendar).isEmpty)
    }

    /// 还没读完时必须是 `.loading`：这一档是唯一保证 body 里有东西的，
    /// 早先 nil 时 body 全空，`.task` 挂不上，历史页永远白板。
    @Test func nilRecordsMeanLoadingNotBlank() {
        #expect(HistoryList.content(nil, now: date(2026, 12, 7), calendar: calendar) == .loading)
    }

    @Test func finishedWithNoRecordsIsTheEmptyState() {
        #expect(HistoryList.content([], now: date(2026, 12, 7), calendar: calendar) == .empty)
    }

    /// 读失败在视图里被当作空数组，因此落到空态，不会停在转圈。
    @Test func unreadableFilesReadAsEmptySoTheScreenNeverWaits() throws {
        let store = HistoryStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("history-unreadable-\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("not json {".utf8).write(to: store.directory.appendingPathComponent(HistoryStore.fileName))
        #expect(throws: (any Error).self) { try store.load() }
        #expect(HistoryList.content(store.all(), now: date(2026, 12, 7), calendar: calendar) == .empty)
    }

    @Test func recordsBecomeTheList() {
        let sections = HistoryList.content([record(startedAt: date(2026, 12, 7, 7, 5))], now: date(2026, 12, 7, 10), calendar: calendar)
        guard case .list(let list) = sections else {
            Issue.record("应该是有记录的那一档")
            return
        }
        #expect(list.map(\.title) == ["本周"])
    }

    @Test func singleRecordShowsDateTimeAndKilometersMinutes() {
        let sections = HistoryList.sections([record(startedAt: date(2026, 12, 7, 7, 5))], now: date(2026, 12, 7, 10), calendar: calendar)
        #expect(sections.map(\.title) == ["本周"])
        #expect(sections[0].rows.map(\.title) == ["12月7日 07:05"])
        #expect(sections[0].rows.map(\.subtitle) == ["3.7 公里 · 32 分钟"])
    }

    @MainActor
    @Test func historyListAndDetailUseTheEffectiveRegionalDateFormat() throws {
        let suite = "HistoryListTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = AppLanguagePreference(defaults: defaults, preferredLanguages: { ["es-MX"] })
        let startedAt = date(2026, 12, 7, 17, 5)
        let item = record(startedAt: startedAt)
        let now = date(2026, 12, 8)
        let language = preference.effectiveLanguage
        let locale = preference.effectiveLocale
        let expected = startedAt.formatted(Date.FormatStyle(
            locale: Locale(identifier: "es-MX"), calendar: calendar, timeZone: calendar.timeZone
        ).month(.abbreviated).day().hour().minute())

        let content = HistoryList.content([item], now: now, calendar: calendar, language: language, locale: locale)
        guard case .list(let sections) = content else {
            Issue.record("Expected a history row")
            return
        }
        #expect(sections.first?.rows.first?.title == expected)
        #expect(HistoryList.title(for: item, now: now, calendar: calendar, language: language, locale: locale) == expected)

        preference.selection = .spanish
        #expect(HistoryList.title(for: item, now: now, calendar: calendar,
                                  language: preference.effectiveLanguage, locale: preference.effectiveLocale) != expected)
    }

    @Test func sameStoredRecordUsesSelectedLanguageInListAndDetail() throws {
        let startedAt = date(2026, 12, 7, 7, 5)
        let original = HistoryRecord(
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(300),
            activity: .walking,
            elapsedSeconds: 300,
            meters: 617,
            plannedCoordinates: [],
            destinationName: "東京駅"
        )
        let stored = try JSONDecoder().decode(HistoryRecord.self, from: JSONEncoder().encode(original))
        let now = date(2026, 12, 7, 10)
        let sections = HistoryList.sections([stored], now: now, calendar: calendar, language: .brazilianPortuguese)
        let section = try #require(sections.first)
        let row = try #require(section.rows.first)
        #expect(section.title == "Esta semana")
        #expect(row.title.contains("07:05"))
        #expect(row.subtitle == "0,6 km · 5 minutos")
        #expect(row.spokenLabel.contains("0,6 km, 5 minutos"))
        #expect(row.record.destinationName == "東京駅")
        #expect(HistoryDetail.readings(stored, language: .brazilianPortuguese).map(\.value)
            == ["0,6 km", "5 minutos", "7,4 km/h"])
        #expect(HistoryDetail.readings(stored, language: .traditionalChinese).map(\.title)
            == ["距離", "時間", "平均速度"])
    }

    /// 今天周一：周一零点算本周，前一天周日深夜算更早。
    @Test func weekStartsOnMonday() {
        let monday = record(startedAt: date(2026, 12, 7, 0, 0))
        let sunday = record(startedAt: date(2026, 12, 6, 23, 59))
        let sections = HistoryList.sections([sunday, monday], now: date(2026, 12, 7, 10), calendar: calendar)
        #expect(sections.map(\.title) == ["本周", "更早"])
        #expect(titles(sections) == ["本周": ["12月7日 00:00"], "更早": ["12月6日 23:59"]])
    }

    /// 今天周日：同周的周一仍是本周，上周日是更早。
    @Test func sundayIsTheLastDayOfTheWeek() {
        let monday = record(startedAt: date(2026, 12, 7, 6))
        let lastSunday = record(startedAt: date(2026, 12, 6, 6))
        let sections = HistoryList.sections([lastSunday, monday], now: date(2026, 12, 13, 22), calendar: calendar)
        #expect(titles(sections) == ["本周": ["12月7日 06:00"], "更早": ["12月6日 06:00"]])
    }

    /// 跨年那一周：去年的周一也算本周，不是今年的就带上年份。
    @Test func weekAcrossNewYearAndOtherYearsShowTheYear() {
        let monday = record(startedAt: date(2026, 12, 28, 8))
        let sunday = record(startedAt: date(2026, 12, 27, 8))
        let newYear = record(startedAt: date(2027, 1, 1, 7))
        let sections = HistoryList.sections([sunday, monday, newYear], now: date(2027, 1, 1, 9), calendar: calendar)
        #expect(titles(sections) == [
            "本周": ["1月1日 07:00", "2026年12月28日 08:00"],
            "更早": ["2026年12月27日 08:00"],
        ])
    }

    @Test func newestComesFirstInEachSection() {
        let older = record(startedAt: date(2026, 11, 2, 8))
        let newer = record(startedAt: date(2026, 11, 20, 8))
        let sections = HistoryList.sections([older, newer], now: date(2026, 12, 7, 10), calendar: calendar)
        #expect(sections.map(\.title) == ["更早"])
        #expect(sections[0].rows.map(\.title) == ["11月20日 08:00", "11月2日 08:00"])
    }
}

/// 历史详情：画哪几条线、图例写哪几行、读数写什么、起终点在哪。纯函数，地图只按结果画。
struct HistoryDetailTests {
    private let start = Coordinate(latitude: 31.2, longitude: 121.4)

    private func track(_ meters: [Double]) -> [Coordinate] {
        meters.map { start.point(bearingDegrees: 90, distanceMeters: $0) }
    }

    /// 两条线都在时两条都画：实际轨迹先画，规划路线后画（后画的压在上面，重合时也看得见）。
    @Test func bothLinesAreDrawnTravelledFirstThenPlanned() {
        let travelled = track([0, 100, 200])
        let planned = track([0, 100, 300])
        let lines = HistoryDetail.lines(travelled: travelled, planned: planned)
        #expect(lines.map(\.line) == [.travelled, .planned])
        #expect(lines.map(\.coordinates) == [travelled, planned])
    }

    /// 图例只说明真的画出来的线：两条都有两行，只有一条只一行，都没有就不出图例。
    @Test func legendListsOnlyTheLinesThatAreDrawn() {
        let travelled = track([0, 100])
        let planned = track([0, 100, 300])
        #expect(HistoryDetail.legend(travelled: travelled, planned: planned).map(\.title) == ["实际轨迹", "规划路线"])
        #expect(HistoryDetail.legend(travelled: [], planned: planned).map(\.title) == ["规划路线"])
        #expect(HistoryDetail.legend(travelled: travelled, planned: []).map(\.title) == ["实际轨迹"])
        #expect(HistoryDetail.legend(travelled: [], planned: []).isEmpty)
    }

    /// 一个点连不成线：不画也不进图例；只有规划路线的旧记录只画那一条。
    @Test func aSinglePointIsNotDrawnAndAPlannedOnlyRecordStillDrawsOneLine() {
        #expect(HistoryDetail.lines(travelled: [start], planned: []).isEmpty)
        #expect(HistoryDetail.legend(travelled: [start], planned: []).isEmpty)
        let planned = track([0, 100, 200])
        #expect(HistoryDetail.lines(travelled: [], planned: planned)
            == [HistoryDetail.DrawnLine(line: .planned, coordinates: planned)])
        #expect(HistoryDetail.legend(travelled: [start], planned: planned).map(\.title) == ["规划路线"])
    }

    private func record(meters: Double, seconds: TimeInterval = 1_925) -> HistoryRecord {
        let startedAt = Date(timeIntervalSince1970: 1_800_000_000)
        return HistoryRecord(
            id: UUID(),
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(seconds),
            activity: .walking,
            elapsedSeconds: seconds,
            meters: meters,
            plannedCoordinates: [],
            travelledCoordinates: [],
            destinationName: "外滩"
        )
    }

    /// 读数：距离、时长两列，加一行平均速度（公里/时，一位小数），不出现配速。
    @Test func readingsShowDistanceDurationAndAverageSpeed() {
        let readings = HistoryDetail.readings(record(meters: 3_712))
        #expect(readings.map(\.title) == ["距离", "时长", "平均速度"])
        #expect(readings.map(\.value) == ["3.7 公里", "32 分钟", "6.9 公里/时"])
    }

    /// 距离太短没算出速度时写「—」，不写 0，也不换成配速。
    @Test func readingsShowADashWhenNoAverageSpeedCouldBeWorkedOut() {
        #expect(HistoryDetail.readings(record(meters: 40, seconds: 300)).map(\.value)
            == ["0.0 公里", "5 分钟", "—"])
    }

    /// 起终点标记取规划路线的首尾；没有规划路线时退回实际轨迹；两条都没有就一个标记也不给。
    @Test func markersFollowThePlannedRouteAndFallBackToTheTrack() {
        let planned = track([0, 100, 300])
        #expect(HistoryDetail.endpoints(travelled: track([50, 200]), planned: planned)
            == HistoryDetail.Endpoints(origin: planned.first, destination: planned.last))
        let travelled = track([50, 200])
        #expect(HistoryDetail.endpoints(travelled: travelled, planned: [])
            == HistoryDetail.Endpoints(origin: travelled.first, destination: travelled.last))
        #expect(HistoryDetail.endpoints(travelled: [], planned: [])
            == HistoryDetail.Endpoints(origin: nil, destination: nil))
    }
}
