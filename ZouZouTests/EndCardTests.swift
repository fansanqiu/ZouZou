import Foundation
import Testing
import UIKit
@testable import ZouZou

/// R5 结束卡片：卡片变体、文案抽取、节日识别、保留数据、存图状态机和存下来的图。
@MainActor
struct EndCardTests {
    // MARK: - 夹具

    /// 上海时区的公历与农历日历：测试不依赖运行机器的时区。
    private var shanghai: TimeZone { TimeZone(identifier: "Asia/Shanghai")! }
    private var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        return calendar
    }
    private var lunar: Calendar {
        var calendar = Calendar(identifier: .chinese)
        calendar.timeZone = shanghai
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func summary(
        seconds: TimeInterval,
        startedAt: Date? = nil,
        endedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> WorkoutSummary {
        WorkoutSummary(
            activity: .running,
            targetMinutes: 30,
            elapsedSeconds: seconds,
            travelledMeters: 3_720,
            coordinates: [Coordinate(latitude: 31.23, longitude: 121.47)],
            destinationName: "人民公园",
            endedEarly: false,
            targetPaceSecondsPerKilometer: 360,
            endedAt: endedAt,
            startedAt: startedAt ?? endedAt
        )
    }

    private func retryPlan() -> EndCardRetry {
        EndCardRetry(
            mode: .destination,
            activity: .running,
            minutes: 30,
            paceValue: 6,
            place: Place(id: "p", name: "人民公园", subtitle: "", coordinate: Coordinate(latitude: 31.24, longitude: 121.48)),
            origin: Coordinate(latitude: 31.23, longitude: 121.47)
        )
    }

    /// 固定种子：同一个测试每次抽到的序列一致，方便复现。
    private struct SeededRNG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - 卡片变体

    @Test func fourFiftyNineIsUnsuccessful() {
        #expect(EndCardVariant(elapsedSeconds: 299) == .unsuccessful)
        #expect(EndCardVariant(elapsedSeconds: 0) == .unsuccessful)
    }

    @Test func fiveMinutesExactlyIsSuccess() {
        #expect(EndCardVariant(elapsedSeconds: 300) == .success)
    }

    @Test func fiveMinutesOneSecondIsSuccess() {
        #expect(EndCardVariant(elapsedSeconds: 301) == .success)
        #expect(EndCardVariant(elapsedSeconds: 1_800) == .success)
    }

    // MARK: - 抽取规则

    @Test func copyPoolsHaveThirtyLinesEachAndNineHolidays() {
        #expect(EndCardCopy.successLines.count == 30)
        #expect(EndCardCopy.unsuccessfulLines.count == 30)
        #expect(EndCardCopy.holidayTitles.count == 9)
        for holiday in EndCardHoliday.allCases {
            #expect(EndCardCopy.holidayTitles[holiday]?.count == 3)
        }
    }

    @Test func pickerNeverRepeatsLineTwiceInARowOrWithinFiveDraws() {
        var rng = SeededRNG(state: 7)
        var picker = EndCardPicker()
        var drawn: [EndCardLine] = []
        for _ in 0..<200 {
            drawn.append(picker.draw(variant: .success, holiday: nil, using: &rng))
        }
        for (index, line) in drawn.enumerated() {
            if index > 0 { #expect(line != drawn[index - 1]) }
            let window = drawn[max(0, index - 5)..<index]
            #expect(!window.contains(line))
        }
        // 两百次里至少出现十条不同的文案，说明真的在抽而不是一直给第一条。
        #expect(Set(drawn).count >= 10)
    }

    @Test func unsuccessfulPickerFollowsSameRules() {
        var rng = SeededRNG(state: 11)
        var picker = EndCardPicker()
        var drawn: [EndCardLine] = []
        for _ in 0..<120 {
            drawn.append(picker.draw(variant: .unsuccessful, holiday: nil, using: &rng))
        }
        for (index, line) in drawn.enumerated() {
            if index > 0 { #expect(line != drawn[index - 1]) }
            #expect(!drawn[max(0, index - 5)..<index].contains(line))
        }
    }

    @Test func holidayOverridesTitleButSubtitleComesFromPool() throws {
        let subtitles = Set(EndCardCopy.successLines.map(\.subtitle))
        let titles = try #require(EndCardCopy.holidayTitles[.chunJie])
        var rng = SeededRNG(state: 3)
        var picker = EndCardPicker()
        var drawn: [EndCardLine] = []
        for _ in 0..<40 {
            let line = picker.draw(variant: .success, holiday: .chunJie, using: &rng)
            #expect(titles.contains(line.title))
            #expect(subtitles.contains(line.subtitle))
            drawn.append(line)
        }
        for (index, line) in drawn.enumerated() {
            if index > 0 { #expect(line.title != drawn[index - 1].title) }
            #expect(!drawn[max(0, index - 5)..<index].contains(line))
        }
    }

    @Test func unsuccessfulCardNeverUsesHolidayTitles() {
        var rng = SeededRNG(state: 5)
        var picker = EndCardPicker()
        let allHolidayTitles = Set(EndCardCopy.holidayTitles.values.flatMap { $0 })
        for _ in 0..<40 {
            let line = picker.draw(variant: .unsuccessful, holiday: .chunJie, using: &rng)
            #expect(!allHolidayTitles.contains(line.title))
        }
    }

    // MARK: - 节日

    @Test func detectsGregorianHolidays() {
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 1, 1), gregorian: gregorian, lunar: lunar) == .yuanDan)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 4, 5), gregorian: gregorian, lunar: lunar) == .qingMing)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 5, 1), gregorian: gregorian, lunar: lunar) == .laoDong)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 10, 1), gregorian: gregorian, lunar: lunar) == .guoQing)
    }

    @Test func detectsLunarHolidays() {
        // 二〇二六年农历：正月初一 2/17、正月十五 3/3、五月初五 6/19、八月十五 9/25、除夕 2/16。
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 2, 17), gregorian: gregorian, lunar: lunar) == .chunJie)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 3, 3), gregorian: gregorian, lunar: lunar) == .yuanXiao)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 6, 19), gregorian: gregorian, lunar: lunar) == .duanWu)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 9, 25), gregorian: gregorian, lunar: lunar) == .zhongQiu)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 2, 16), gregorian: gregorian, lunar: lunar) == .chuXi)
    }

    @Test func ordinaryDayHasNoHoliday() {
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 12, 6), gregorian: gregorian, lunar: lunar) == nil)
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 2, 18), gregorian: gregorian, lunar: lunar) == nil)
    }

    @Test func holidayFollowsEndMomentAcrossMidnight() {
        // 凌晨 00:30 结束：按结束那一刻算，仍是初一（春节）。
        #expect(EndCardHolidayDetector.holiday(on: day(2026, 2, 17, hour: 0), gregorian: gregorian, lunar: lunar) == .chunJie)
    }

    // MARK: - 保留的出发数据

    @Test func unsuccessfulCardRetainsDepartureUntilFinish() {
        var session = EndCardSession(summary: summary(seconds: 299), line: EndCardCopy.unsuccessfulLines[0], retry: retryPlan())
        #expect(session.variant == .unsuccessful)
        #expect(session.retry == retryPlan())
        session.finish()
        #expect(session.retry == nil)
    }

    @Test func successCardNeverRetainsDeparture() {
        var session = EndCardSession(summary: summary(seconds: 300), line: EndCardCopy.successLines[0], retry: retryPlan())
        #expect(session.variant == .success)
        #expect(session.retry == nil)
        session.finish()
        #expect(session.retry == nil)
    }

    // MARK: - 存图状态机

    private final class FakeLibrary: EndCardPhotoLibrary {
        var authorization: EndCardAuthorization
        var authorizationAfterRequest: EndCardAuthorization?
        var saveError: Error?
        private(set) var requestCount = 0
        private(set) var saveCount = 0
        private(set) var lastSaved: UIImage?

        init(authorization: EndCardAuthorization, afterRequest: EndCardAuthorization? = nil) {
            self.authorization = authorization
            self.authorizationAfterRequest = afterRequest
        }

        func requestAddOnly() async -> EndCardAuthorization {
            requestCount += 1
            let result = authorizationAfterRequest ?? .denied
            authorization = result
            return result
        }

        func save(_ image: UIImage) async throws {
            saveCount += 1
            lastSaved = image
            if let saveError { throw saveError }
        }
    }

    private struct SaveFailure: Error {}

    @Test func saveGoesIdleToSavingToSavedWithToast() async {
        let library = FakeLibrary(authorization: .addOnly)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let controller = EndCardSaveController(library: library, now: { start })

        #expect(controller.state == .idle)
        await controller.save(UIImage())

        #expect(controller.state == .saved)
        #expect(library.saveCount == 1)
        #expect(library.requestCount == 0)
        #expect(controller.toastText(at: start) == EndCardCopy.savedToast)
    }

    @Test func firstTapRequestsAddOnlyAndSavesWhenGranted() async {
        let library = FakeLibrary(authorization: .notDetermined, afterRequest: .addOnly)
        let controller = EndCardSaveController(library: library, now: { Date(timeIntervalSince1970: 1_000_000) })

        await controller.save(UIImage())

        #expect(library.requestCount == 1)
        #expect(library.saveCount == 1)
        #expect(controller.state == .saved)
    }

    @Test func failedSaveShowsRetryToast() async {
        let library = FakeLibrary(authorization: .addOnly)
        library.saveError = SaveFailure()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let controller = EndCardSaveController(library: library, now: { start })

        await controller.save(UIImage())

        #expect(controller.state == .failed)
        #expect(controller.toastText(at: start) == EndCardCopy.failedToast)
    }

    @Test func deniedPermissionShowsRowAndNeverPromptsAgain() async {
        let library = FakeLibrary(authorization: .notDetermined, afterRequest: .denied)
        let controller = EndCardSaveController(library: library, now: { Date(timeIntervalSince1970: 1_000_000) })

        await controller.save(UIImage())
        #expect(controller.state == .denied)
        #expect(controller.showsDeniedRow)
        #expect(controller.toastText(at: Date(timeIntervalSince1970: 1_000_000)) == nil)

        await controller.save(UIImage())
        await controller.save(UIImage())
        #expect(library.requestCount == 1)
        #expect(library.saveCount == 0)
        #expect(controller.state == .denied)
    }

    @Test func alreadyDeniedNeverRequests() async {
        let library = FakeLibrary(authorization: .denied)
        let controller = EndCardSaveController(library: library, now: Date.init)

        await controller.save(UIImage())

        #expect(library.requestCount == 0)
        #expect(controller.state == .denied)
    }

    @Test func toastExpiresAfterTwoSeconds() async {
        let library = FakeLibrary(authorization: .addOnly)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let controller = EndCardSaveController(library: library, now: { start })

        await controller.save(UIImage())

        #expect(controller.toastText(at: start.addingTimeInterval(1.9)) == EndCardCopy.savedToast)
        #expect(controller.toastText(at: start.addingTimeInterval(2.0)) == nil)
        #expect(controller.toastText(at: start.addingTimeInterval(5)) == nil)
    }

    @Test func deniedRowClearsWhenPermissionIsTurnedOn() async {
        let library = FakeLibrary(authorization: .notDetermined, afterRequest: .denied)
        let controller = EndCardSaveController(library: library, now: Date.init)
        await controller.save(UIImage())
        #expect(controller.showsDeniedRow)

        library.authorization = .addOnly
        controller.refreshAuthorization()
        #expect(controller.state == .idle)
        #expect(!controller.showsDeniedRow)
    }

    // MARK: - 存下来的图

    @Test func renderedImageIs1080By1350() throws {
        let content = EndCardImageContent(
            title: "到了",
            subtitle: "今天这一段，算数。",
            distance: "3.7 公里",
            duration: "30 分钟",
            speed: "8.0 公里/时",
            dateLine: "12月7日 清晨",
            coordinates: []
        )
        let image = try #require(EndCardImage.render(content))
        #expect(image.cgImage?.width == 1080)
        #expect(image.cgImage?.height == 1350)
        #expect(image.size == CGSize(width: 360, height: 450))
        #expect(image.scale == 3)
    }

    // MARK: - 再来一次的起点

    private var originalStart: Coordinate { Coordinate(latitude: 31.23, longitude: 121.47) }

    @Test func retryWithoutCurrentLocationStartsFromOriginal() {
        let resolved = EndCardRetryStart.resolve(original: originalStart, current: nil)
        #expect(resolved.origin == originalStart)
        #expect(resolved.source == .original)
        #expect(resolved.fellBack)
    }

    @Test func retryAtExactlyFiveHundredMetersStartsFromCurrent() {
        #expect(EndCardRetryStart.source(forDistance: 500) == .current)
    }

    @Test func retryJustBeyondFiveHundredMetersStartsFromOriginal() {
        #expect(EndCardRetryStart.source(forDistance: 500.1) == .original)
    }

    @Test func retryFromTheSamePointStartsFromCurrent() {
        let resolved = EndCardRetryStart.resolve(original: originalStart, current: originalStart)
        #expect(resolved.origin == originalStart)
        #expect(resolved.source == .current)
        #expect(!resolved.fellBack)
    }

    @Test func retryWithInvalidCurrentLocationStartsFromOriginal() {
        let invalid = Coordinate(latitude: .nan, longitude: 121.47)
        let resolved = EndCardRetryStart.resolve(original: originalStart, current: invalid)
        #expect(resolved.origin == originalStart)
        #expect(resolved.source == .original)
        #expect(resolved.fellBack)

        let outOfRange = Coordinate(latitude: 95, longitude: 121.47)
        #expect(EndCardRetryStart.resolve(original: originalStart, current: outOfRange).source == .original)
    }

    @Test func retryUsesStraightLineDistanceToOriginalStart() {
        let near = originalStart.point(bearingDegrees: 90, distanceMeters: 450)
        let nearResolved = EndCardRetryStart.resolve(original: originalStart, current: near)
        #expect(nearResolved.origin == near)
        #expect(nearResolved.source == .current)
        #expect(!nearResolved.fellBack)

        let far = originalStart.point(bearingDegrees: 90, distanceMeters: 550)
        let farResolved = EndCardRetryStart.resolve(original: originalStart, current: far)
        #expect(farResolved.origin == originalStart)
        #expect(farResolved.source == .original)
        #expect(!farResolved.fellBack)
    }

    // MARK: - 日期行与数据格式

    @Test func dateLineIsDepartureDatePlusPeriodWithoutYearWeekdayOrClock() {
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 6), calendar: gregorian) == "12月7日 清晨")
        #expect(EndCardFormatting.dateLine(departure: day(2027, 1, 1, hour: 21), calendar: gregorian) == "1月1日 夜里")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 3), calendar: gregorian) == "12月7日 夜里")
    }

    @Test func dateLinePeriodBoundaries() {
        #expect(EndCardFormatting.period(hour: 4) == "夜里")
        #expect(EndCardFormatting.period(hour: 5) == "清晨")
        #expect(EndCardFormatting.period(hour: 8) == "清晨")
        #expect(EndCardFormatting.period(hour: 9) == "上午")
        #expect(EndCardFormatting.period(hour: 11) == "上午")
        #expect(EndCardFormatting.period(hour: 12) == "下午")
        #expect(EndCardFormatting.period(hour: 16) == "下午")
        #expect(EndCardFormatting.period(hour: 17) == "傍晚")
        #expect(EndCardFormatting.period(hour: 19) == "傍晚")
        #expect(EndCardFormatting.period(hour: 20) == "夜里")
        #expect(EndCardFormatting.period(hour: 23) == "夜里")
    }

    @Test func dateLinePeriodBoundariesOnTheCard() {
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 4, minute: 59), calendar: gregorian) == "12月7日 夜里")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 5, minute: 0), calendar: gregorian) == "12月7日 清晨")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 8, minute: 59), calendar: gregorian) == "12月7日 清晨")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 9, minute: 0), calendar: gregorian) == "12月7日 上午")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 11, minute: 59), calendar: gregorian) == "12月7日 上午")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 12, minute: 0), calendar: gregorian) == "12月7日 下午")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 16, minute: 59), calendar: gregorian) == "12月7日 下午")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 17, minute: 0), calendar: gregorian) == "12月7日 傍晚")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 19, minute: 59), calendar: gregorian) == "12月7日 傍晚")
        #expect(EndCardFormatting.dateLine(departure: day(2026, 12, 7, hour: 20, minute: 0), calendar: gregorian) == "12月7日 夜里")
    }

    @Test func cardDateLineUsesDepartureNotEndTime() {
        let session = EndCardSession(
            summary: summary(seconds: 299, startedAt: day(2026, 12, 7, hour: 12, minute: 30), endedAt: day(2026, 12, 7, hour: 20, minute: 30)),
            line: EndCardCopy.unsuccessfulLines[0],
            retry: retryPlan()
        )
        #expect(session.dateLine(calendar: gregorian) == "12月7日 下午")
    }

    @Test func durationIsWholeMinutesOnSuccessAndMinutesSecondsOtherwise() {
        #expect(EndCardFormatting.duration(seconds: 300, variant: .success) == "5 分钟")
        #expect(EndCardFormatting.duration(seconds: 1_800, variant: .success) == "30 分钟")
        #expect(EndCardFormatting.duration(seconds: 299, variant: .unsuccessful) == "4 分 59 秒")
        #expect(EndCardFormatting.duration(seconds: 59, variant: .unsuccessful) == "59 秒")
    }

    @Test func distanceAndSpeedFormats() {
        #expect(EndCardFormatting.distance(meters: 0) == "0.0 公里")
        #expect(EndCardFormatting.distance(meters: 3_720) == "3.7 公里")
        // 3.7 公里、30 分钟 = 7.4 公里/时。
        #expect(EndCardFormatting.speed(seconds: 1_800, meters: 3_700) == "7.4 公里/时")
        // 整数速度也带一位小数。
        #expect(EndCardFormatting.speed(seconds: 1_800, meters: 4_000) == "8.0 公里/时")
        // 旁白读「公里每小时」。
        #expect(EndCardFormatting.speedSpoken(seconds: 1_800, meters: 3_700) == "7.4 公里每小时")
        #expect(EndCardFormatting.speedSpoken(seconds: 1_800, meters: 10) == "暂无数据")
        #expect(EndCardFormatting.speed(seconds: 300, meters: 49) == "—")
        #expect(EndCardFormatting.speed(seconds: 300, meters: 0) == "—")
        #expect(EndCardFormatting.speed(seconds: 0, meters: 1_000) == "—")
        #expect(EndCardFormatting.speed(seconds: 0.5, meters: 1_000) == "—")
    }
}

// MARK: - R5 v10：名字和头像、平均速度、日期读法

@MainActor
struct EndCardProfileTests {
    /// 独立的 UserDefaults 套件和临时目录：不碰真实设置。
    private struct Sandbox {
        let defaults: UserDefaults
        let directory: URL
        private let suite: String

        init() throws {
            suite = "EndCardProfileTests.\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suite))
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        func tearDown() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        func writeAvatar(named name: String, side: CGFloat = 40) throws {
            let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
                UIColor.systemGreen.setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            }
            try #require(image.jpegData(compressionQuality: 0.9)).write(to: directory.appendingPathComponent(name))
        }
    }

    private func avatarImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
    }

    // MARK: 行是否存在

    @Test func nameOnlyShowsRow() {
        let profile = EndCardProfile(name: "阿福", avatar: nil)
        #expect(profile.showsNameRow)
        #expect(profile.nameRowAccessibilityLabel == "阿福")
    }

    @Test func avatarOnlyShowsRow() {
        let profile = EndCardProfile(name: nil, avatar: avatarImage())
        #expect(profile.showsNameRow)
        #expect(profile.nameRowAccessibilityLabel == "头像")
    }

    @Test func nameAndAvatarShowRowAndReadBoth() {
        let profile = EndCardProfile(name: "阿福", avatar: avatarImage())
        #expect(profile.showsNameRow)
        #expect(profile.nameRowAccessibilityLabel == "阿福，头像")
    }

    @Test func neitherShowsNoRow() {
        #expect(!EndCardProfile().showsNameRow)
        #expect(EndCardProfile().nameRowAccessibilityLabel.isEmpty)
    }

    // MARK: 名字规则

    @Test func nameIsCappedAtTenCharacters() {
        #expect(EndCardProfile.normalize(name: "一二三四五六七八九十十一十二")?.count == 10)
        #expect(EndCardProfile.normalize(name: "一二三四五六七八九十十一十二") == "一二三四五六七八九十")
        #expect(EndCardProfile.normalize(name: "一二三四五六七八九十") == "一二三四五六七八九十")
        #expect(EndCardProfile.normalize(name: "一二三四五六七八九") == "一二三四五六七八九")
    }

    @Test func whitespaceOnlyNameBecomesNil() {
        #expect(EndCardProfile.normalize(name: "   ") == nil)
        #expect(EndCardProfile.normalize(name: " \n\t ") == nil)
        #expect(EndCardProfile.normalize(name: "") == nil)
        #expect(EndCardProfile.normalize(name: nil) == nil)
    }

    @Test func nameIsTrimmedBeforeCapping() {
        #expect(EndCardProfile.normalize(name: "  阿福  ") == "阿福")
    }

    // MARK: 从 UserDefaults 和文件读取

    @Test func loadsNameAndAvatarFromDefaultsAndFile() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        try box.writeAvatar(named: "avatar-test.jpg")
        box.defaults.set("  阿福  ", forKey: "profile.name")
        box.defaults.set("avatar-test.jpg", forKey: "profile.avatarFile")

        let profile = EndCardProfile.load(defaults: box.defaults, profileDirectory: box.directory)
        #expect(profile.name == "阿福")
        #expect(profile.avatar != nil)
        #expect(profile.showsNameRow)
    }

    @Test func loadCapsLongStoredName() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        box.defaults.set("一二三四五六七八九十十一十二", forKey: "profile.name")
        let profile = EndCardProfile.load(defaults: box.defaults, profileDirectory: box.directory)
        #expect(profile.name == "一二三四五六七八九十")
    }

    @Test func missingKeysGiveEmptyProfile() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        let profile = EndCardProfile.load(defaults: box.defaults, profileDirectory: box.directory)
        #expect(profile.name == nil)
        #expect(profile.avatar == nil)
        #expect(!profile.showsNameRow)
    }

    @Test func avatarKeyWithoutFileGivesNilAvatar() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        box.defaults.set("gone.jpg", forKey: "profile.avatarFile")
        let profile = EndCardProfile.load(defaults: box.defaults, profileDirectory: box.directory)
        #expect(profile.avatar == nil)
    }

    @Test func avatarFileWithoutKeyIsIgnored() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        try box.writeAvatar(named: "avatar-test.jpg")
        let profile = EndCardProfile.load(defaults: box.defaults, profileDirectory: box.directory)
        #expect(profile.avatar == nil)
    }

    @Test func avatarKeyIsAFileNameNotAPath() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        try box.writeAvatar(named: "avatar-test.jpg")
        // 旧容器里存下来的绝对路径：只认最后一段文件名，在当前目录里找。
        box.defaults.set("/private/var/old-container/Profile/avatar-test.jpg", forKey: "profile.avatarFile")
        let profile = EndCardProfile.load(defaults: box.defaults, profileDirectory: box.directory)
        #expect(profile.avatar != nil)
    }

    @Test func avatarNameCannotEscapeProfileDirectory() throws {
        let box = try Sandbox()
        defer { box.tearDown() }
        box.defaults.set("..", forKey: "profile.avatarFile")
        #expect(EndCardProfile.avatarFileName(defaults: box.defaults) == nil)
        box.defaults.set("../secret.jpg", forKey: "profile.avatarFile")
        #expect(EndCardProfile.avatarFileName(defaults: box.defaults) == "secret.jpg")
    }

    // MARK: 存下来的图带名字行

    @Test func imageWithProfileStaysAtPortraitSize() throws {
        for profile in [
            EndCardProfile(),
            EndCardProfile(name: "阿福", avatar: nil),
            EndCardProfile(name: nil, avatar: avatarImage()),
            EndCardProfile(name: "一二三四五六七八九十", avatar: avatarImage())
        ] {
            let content = EndCardImageContent(
                title: "走完了",
                subtitle: "今天的一段路",
                distance: "3.7 公里",
                duration: "30 分钟",
                speed: "7.4 公里/时",
                dateLine: "12月7日 傍晚",
                coordinates: [
                    Coordinate(latitude: 31.23, longitude: 121.47),
                    Coordinate(latitude: 31.24, longitude: 121.48)
                ],
                profile: profile
            )
            let image = try #require(EndCardImage.render(content))
            #expect(Int(image.size.width * image.scale) == 1080)
            #expect(Int(image.size.height * image.scale) == 1350)
        }
    }

    // MARK: 平均速度和日期读法

    @Test func speedStatSplitsNumberAndUnit() {
        let stat = EndCardFormatting.speedStat(seconds: 1_800, meters: 3_700)
        #expect(stat.value == "7.4")
        #expect(stat.unit == "公里/时")
        #expect(EndCardFormatting.speedSpoken(seconds: 1_800, meters: 3_700) == "7.4 公里每小时")
    }

    @Test func speedBelowFiftyMetersIsDashWithoutUnit() {
        let stat = EndCardFormatting.speedStat(seconds: 600, meters: 49)
        #expect(stat.value == "—")
        #expect(stat.unit == nil)
    }

    @Test func dateSpokenReadsDeparturePeriod() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 18))!
        #expect(EndCardFormatting.dateSpoken(departure: evening, calendar: calendar) == "12月7日傍晚出发")
    }
}
