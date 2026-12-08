import Foundation
import Observation
import Photos
import UIKit

// MARK: - 卡片变体

/// 结束卡片的两种样子：满 5 分钟算一次（成功），不满为未成功。
enum EndCardVariant: Equatable, Sendable {
    case success
    case unsuccessful

    /// 成功的最短时长：5:00 整算成功，4:59 不算。
    static let successThreshold: TimeInterval = 300

    init(elapsedSeconds: TimeInterval) {
        self = elapsedSeconds >= Self.successThreshold ? .success : .unsuccessful
    }
}

// MARK: - 文案抽取

/// 文案抽取：同一条不连续出现，也不在最近 5 次内重复。
struct EndCardPicker {
    /// 不重复的窗口大小。
    static let memory = 5
    private(set) var history: [EndCardLine] = []

    /// 成功卡当天命中节日时只换标题，副句仍从常驻池取；未成功卡忽略节日。
    mutating func draw<G: RandomNumberGenerator>(
        variant: EndCardVariant,
        holiday: EndCardHoliday?,
        using generator: inout G
    ) -> EndCardLine {
        let candidates: [EndCardLine]
        if variant == .success, let holiday, let titles = EndCardCopy.holidayTitles[holiday] {
            let lastTitle = history.last?.title
            let subtitles = EndCardCopy.successLines.map(\.subtitle)
            candidates = titles.flatMap { title in
                subtitles.map { EndCardLine(title: title, subtitle: $0) }
            }.filter { $0.title != lastTitle }
        } else {
            candidates = variant == .success ? EndCardCopy.successLines : EndCardCopy.unsuccessfulLines
        }
        let recent = Set(history.suffix(Self.memory))
        let fresh = candidates.filter { !recent.contains($0) && $0 != history.last }
        let line = (fresh.isEmpty ? candidates : fresh).randomElement(using: &generator) ?? candidates[0]
        history.append(line)
        if history.count > Self.memory { history.removeFirst(history.count - Self.memory) }
        return line
    }
}

// MARK: - 节日

/// 按结束那一刻所在的日历日判断节日；公历、农历日历由外面传入，方便固定时区测试。
enum EndCardHolidayDetector {
    static func holiday(on date: Date, gregorian: Calendar, lunar: Calendar) -> EndCardHoliday? {
        let day = gregorian.dateComponents([.year, .month, .day], from: date)
        if let year = day.year, let month = day.month, let dayOfMonth = day.day {
            switch (month, dayOfMonth) {
            case (1, 1): return .yuanDan
            case (5, 1): return .laoDong
            case (10, 1): return .guoQing
            case (4, qingMingDay(year: year)): return .qingMing
            default: break
            }
        }
        let lunarDay = lunar.dateComponents([.month, .day], from: date)
        if lunarDay.isLeapMonth != true, let month = lunarDay.month, let dayOfMonth = lunarDay.day {
            switch (month, dayOfMonth) {
            case (1, 1): return .chunJie
            case (1, 15): return .yuanXiao
            case (5, 5): return .duanWu
            case (8, 15): return .zhongQiu
            default: break
            }
        }
        // 除夕：第二天是农历正月初一。
        if let tomorrow = gregorian.date(byAdding: .day, value: 1, to: date) {
            let next = lunar.dateComponents([.month, .day], from: tomorrow)
            if next.isLeapMonth != true, next.month == 1, next.day == 1 { return .chuXi }
        }
        return nil
    }

    /// 清明的公历日（21 世纪常用公式）：4 月 4 日或 5 日。
    private static func qingMingDay(year: Int) -> Int {
        let y = year % 100
        return Int(Double(y) * 0.2422 + 4.81) - (y - 1) / 4
    }
}

// MARK: - 再来一次需要保留的出发数据

/// 未成功卡显示期间保留的出发数据：同样的运动方式、时长、配速、终点和出发点。
struct EndCardRetry: Equatable, Sendable {
    let mode: PlannerMode
    let activity: Activity
    let minutes: Int
    let paceValue: Double
    /// 去某地时的终点；绕圈 / 定时往返为 nil。
    let place: Place?
    let origin: Coordinate

    var departure: LastDeparture {
        LastDeparture(mode: mode, activity: activity, minutes: minutes, paceValue: paceValue, place: place)
    }
}

/// 「再来一次」从哪里出发：离原出发点 500 米内（含）从现在的位置，超过或拿不到现在的位置就从原出发点。
struct EndCardRetryStart: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case current
        case original
    }

    /// 用现在的位置的最大距离（米），恰好 500 米算在内。
    static let currentRadius: Double = 500

    let origin: Coordinate
    let source: Source
    /// 现在的位置没拿到（或坐标无效）而退回原出发点；离得远不算退回。静默处理，不提示。
    let fellBack: Bool

    static func resolve(original: Coordinate, current: Coordinate?) -> EndCardRetryStart {
        guard let current, isValid(current) else {
            return EndCardRetryStart(origin: original, source: .original, fellBack: true)
        }
        return source(forDistance: original.distance(to: current)) == .current
            ? EndCardRetryStart(origin: current, source: .current, fellBack: false)
            : EndCardRetryStart(origin: original, source: .original, fellBack: false)
    }

    /// 只看距离（米）：不超过 500 用现在的位置，其余用原出发点。
    static func source(forDistance meters: Double) -> Source {
        meters <= currentRadius ? .current : .original
    }

    private static func isValid(_ coordinate: Coordinate) -> Bool {
        coordinate.latitude.isFinite && coordinate.longitude.isFinite
            && (-90...90).contains(coordinate.latitude) && (-180...180).contains(coordinate.longitude)
    }
}

/// 一次结束卡片：小结、抽到的文案，以及只在未成功卡存在的出发数据。
struct EndCardSession: Equatable {
    let summary: WorkoutSummary
    let line: EndCardLine
    let variant: EndCardVariant
    /// 成功卡永远为 nil；未成功卡在完成 / 关闭后清空。
    private(set) var retry: EndCardRetry?

    init(summary: WorkoutSummary, line: EndCardLine, retry: EndCardRetry?) {
        self.summary = summary
        self.line = line
        let variant = EndCardVariant(elapsedSeconds: summary.elapsedSeconds)
        self.variant = variant
        self.retry = variant == .unsuccessful ? retry : nil
    }

    /// 点「完成」或卡片被关闭：清掉保留的出发数据。
    mutating func finish() { retry = nil }

    /// 卡片上的日期行：出发那天加时段，不按结束时间。
    func dateLine(calendar: Calendar = .current) -> String {
        EndCardFormatting.dateLine(departure: summary.startedAt, calendar: calendar)
    }

    /// 旁白读的日期行：「12月7日傍晚出发」。
    func dateSpoken(calendar: Calendar = .current) -> String {
        EndCardFormatting.dateSpoken(departure: summary.startedAt, calendar: calendar)
    }
}

// MARK: - 存图状态机

enum EndCardAuthorization: Equatable, Sendable {
    case notDetermined
    /// 已允许写入相册（含「仅添加」和完全访问）。
    case addOnly
    case denied
}

/// 相册的接缝：测试用假的，正式用 PHPhotoLibrary。
protocol EndCardPhotoLibrary: AnyObject {
    @MainActor var authorization: EndCardAuthorization { get }
    @MainActor func requestAddOnly() async -> EndCardAuthorization
    @MainActor func save(_ image: UIImage) async throws
}

enum EndCardSaveState: Equatable, Sendable {
    case idle
    case saving
    case saved
    case failed
    case denied
}

/// 存图：第一次点才请求「仅添加」权限；被拒后只显示一行说明，不再请求也不弹窗。
@MainActor
@Observable
final class EndCardSaveController {
    /// 提示条停留的秒数。
    static let toastDuration: TimeInterval = 2

    private(set) var state: EndCardSaveState = .idle
    /// 每出现一次提示加一；视图用它重置 2 秒计时，也用它触发触感。
    private(set) var toastID = 0
    /// 成功存入的次数：触感只在成功时给。
    private(set) var savedCount = 0
    @ObservationIgnored private var toastShownAt: Date?
    @ObservationIgnored private let library: any EndCardPhotoLibrary
    @ObservationIgnored private let now: () -> Date

    init(library: any EndCardPhotoLibrary, now: @escaping () -> Date = Date.init) {
        self.library = library
        self.now = now
    }

    var showsDeniedRow: Bool { state == .denied }

    func save(_ image: UIImage) async {
        guard state != .saving else { return }
        var authorization = library.authorization
        if authorization == .notDetermined {
            state = .saving
            authorization = await library.requestAddOnly()
        }
        guard authorization == .addOnly else {
            state = .denied
            return
        }
        state = .saving
        do {
            try await library.save(image)
            savedCount += 1
            show(.saved)
        } catch {
            show(.failed)
        }
    }

    /// 图渲染不出来：按没存上处理。
    func renderFailed() { show(.failed) }

    /// 回到前台时重新读权限：在设置里打开后，说明行消失。
    func refreshAuthorization() {
        if state == .denied, library.authorization == .addOnly { state = .idle }
    }

    /// 提示条文字：成功或失败后 2 秒内有，之后为 nil；被拒时不弹提示条，只有说明行。
    func toastText(at date: Date) -> String? {
        guard let shownAt = toastShownAt, date.timeIntervalSince(shownAt) < Self.toastDuration else { return nil }
        switch state {
        case .saved: return EndCardCopy.savedToast
        case .failed: return EndCardCopy.failedToast
        default: return nil
        }
    }

    private func show(_ result: EndCardSaveState) {
        state = result
        toastShownAt = now()
        toastID += 1
    }
}

/// 正式的相册：只请求添加权限，不读取照片。
@MainActor
final class SystemPhotoLibrary: EndCardPhotoLibrary {
    var authorization: EndCardAuthorization {
        Self.map(PHPhotoLibrary.authorizationStatus(for: .addOnly))
    }

    func requestAddOnly() async -> EndCardAuthorization {
        Self.map(await PHPhotoLibrary.requestAuthorization(for: .addOnly))
    }

    func save(_ image: UIImage) async throws {
        try await Self.write(image)
    }

    /// 不能写在 @MainActor 里：相册在自己的队列上调这个闭包，闭包带主线程隔离会直接崩溃。
    nonisolated private static func write(_ image: UIImage) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    private static func map(_ status: PHAuthorizationStatus) -> EndCardAuthorization {
        switch status {
        case .authorized, .limited: .addOnly
        case .notDetermined: .notDetermined
        default: .denied
        }
    }
}

// MARK: - 数据格式

enum EndCardFormatting {

    /// 「12月7日 清晨」：出发那天的日期加时段，不写年份、星期和钟点。日历由外面传入，方便测试。
    static func dateLine(departure: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour], from: departure)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日 \(period(hour: parts.hour ?? 0))"
    }

    /// 旁白读的日期行：日期和时段连读，后面加「出发」。
    static func dateSpoken(departure: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour], from: departure)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日\(period(hour: parts.hour ?? 0))出发"
    }

    /// 清晨 5–8 点，上午 9–11，下午 12–16，傍晚 17–19，夜里 20 点到次日 4 点。
    static func period(hour: Int) -> String {
        switch hour {
        case 5...8: "清晨"
        case 9...11: "上午"
        case 12...16: "下午"
        case 17...19: "傍晚"
        default: "夜里"
        }
    }

    /// 成功卡写整分钟；未成功卡写分秒，让 4:59 看得出差在哪。
    static func duration(seconds: TimeInterval, variant: EndCardVariant) -> String {
        let total = max(0, Int(seconds))
        switch variant {
        case .success:
            return "\(total / 60) 分钟"
        case .unsuccessful:
            return total < 60 ? "\(total) 秒" : "\(total / 60) 分 \(total % 60) 秒"
        }
    }

    /// 「3.7 公里」，一位小数。
    static func distance(meters: Double) -> String {
        String(format: "%.1f \(EndCardCopy.kilometersUnit)", max(0, meters) / 1_000)
    }

    /// 「7.4 公里/时」：这一次的距离除以用时，一位小数；距离不到 50 米时不算。
    static func speed(seconds: TimeInterval, meters: Double) -> String {
        speed(kilometersPerHour: kilometersPerHour(seconds: seconds, meters: meters))
    }

    /// 已经算好的平均速度（历史记录存的就是这个数），一位小数；算不出时为「—」。
    static func speed(kilometersPerHour: Double?) -> String {
        guard let kilometersPerHour else { return "—" }
        return String(format: "%.1f \(EndCardCopy.speedUnit)", kilometersPerHour)
    }

    /// 数据卡上的一格：数值和单位分开，单位 15pt 紧跟数字，放不下时换到数字下面。
    struct Stat: Equatable {
        var value: String
        var unit: String?
    }

    /// 「3.7」+「公里」。
    static func distanceStat(meters: Double) -> Stat {
        Stat(value: String(format: "%.1f", max(0, meters) / 1_000), unit: EndCardCopy.kilometersUnit)
    }

    /// 成功「30」+「分钟」；未成功整句「4 分 59 秒」，不带单位。
    static func durationStat(seconds: TimeInterval, variant: EndCardVariant) -> Stat {
        let total = max(0, Int(seconds))
        switch variant {
        case .success:
            return Stat(value: "\(total / 60)", unit: EndCardCopy.minutesUnit)
        case .unsuccessful:
            return Stat(value: total < 60 ? "\(total) 秒" : "\(total / 60) 分 \(total % 60) 秒", unit: nil)
        }
    }

    /// 「7.4」+「公里/时」；距离不到 50 米时只有「—」。
    static func speedStat(seconds: TimeInterval, meters: Double) -> Stat {
        guard let kilometersPerHour = kilometersPerHour(seconds: seconds, meters: meters) else {
            return Stat(value: "—", unit: nil)
        }
        return Stat(value: String(format: "%.1f", kilometersPerHour), unit: EndCardCopy.speedUnit)
    }

    /// 旁白读的平均速度：单位读「公里每小时」。
    static func speedSpoken(seconds: TimeInterval, meters: Double) -> String {
        guard let kilometersPerHour = kilometersPerHour(seconds: seconds, meters: meters) else { return EndCardCopy.speedUnavailableSpoken }
        return String(format: "%.1f \(EndCardCopy.speedSpokenUnit)", kilometersPerHour)
    }

    /// 平均速度（公里/时）；距离不到 50 米时算不出。历史记录也按这条规则存。
    static func kilometersPerHour(seconds: TimeInterval, meters: Double) -> Double? {
        guard meters >= 50, seconds >= 1 else { return nil }
        return meters * 3.6 / seconds
    }
}
