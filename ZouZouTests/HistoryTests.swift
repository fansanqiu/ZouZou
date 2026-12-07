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
            averageKilometersPerHour: 6,
            coordinates: [Coordinate(latitude: 31.2, longitude: 121.4), Coordinate(latitude: 31.21, longitude: 121.41)],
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
    private func summary(seconds: TimeInterval, meters: Double = 3_000) -> WorkoutSummary {
        WorkoutSummary(
            activity: .running,
            targetMinutes: 30,
            elapsedSeconds: seconds,
            travelledMeters: meters,
            coordinates: [Coordinate(latitude: 31.2, longitude: 121.4)],
            destinationName: "外滩",
            endedAt: Date(timeIntervalSince1970: 1_800_001_800),
            startedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    @Test func underFiveMinutesIsNotRecorded() {
        #expect(HistoryRecord(summary: summary(seconds: 299)) == nil)
    }

    @Test func fiveMinutesOrMoreBecomesARecordWithTheEndCardData() throws {
        let item = try #require(HistoryRecord(summary: summary(seconds: 1_800)))
        #expect(item.activity == .running)
        #expect(item.elapsedSeconds == 1_800)
        #expect(item.meters == 3_000)
        #expect(item.averageKilometersPerHour == 6)
        #expect(item.startedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(item.endedAt == Date(timeIntervalSince1970: 1_800_001_800))
        #expect(item.coordinates == [Coordinate(latitude: 31.2, longitude: 121.4)])
        #expect(item.destinationName == "外滩")
        #expect(HistoryRecord(summary: summary(seconds: 300)) != nil)
    }

    @Test func tooShortADistanceHasNoAverageSpeed() throws {
        let item = try #require(HistoryRecord(summary: summary(seconds: 600, meters: 40)))
        #expect(item.averageKilometersPerHour == nil)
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
            averageKilometersPerHour: nil,
            coordinates: [],
            destinationName: nil
        )
    }

    private func titles(_ sections: [HistoryList.Section]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: sections.map { ($0.title, $0.rows.map(\.title)) })
    }

    @Test func emptyHistoryHasNoSections() {
        #expect(HistoryList.sections([], now: date(2026, 12, 7), calendar: calendar).isEmpty)
    }

    @Test func singleRecordShowsDateTimeAndKilometersMinutes() {
        let sections = HistoryList.sections([record(startedAt: date(2026, 12, 7, 7, 5))], now: date(2026, 12, 7, 10), calendar: calendar)
        #expect(sections.map(\.title) == ["本周"])
        #expect(sections[0].rows.map(\.title) == ["12月7日 07:05"])
        #expect(sections[0].rows.map(\.subtitle) == ["3.7 公里 · 32 分钟"])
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
