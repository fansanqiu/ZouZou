import Foundation

// MARK: - 文案

/// 结束卡片上的一条文案：标题与副句一起抽，不拆开组合。
struct EndCardLine: Hashable, Sendable {
    let title: String
    let subtitle: String
}

/// 九个节日：五个农历、四个公历（文案池 §节日标题）。
enum EndCardHoliday: String, CaseIterable, Sendable {
    case yuanDan = "元旦"
    case chunJie = "春节"
    case yuanXiao = "元宵"
    case qingMing = "清明"
    case laoDong = "劳动节"
    case duanWu = "端午"
    case zhongQiu = "中秋"
    case guoQing = "国庆"
    case chuXi = "除夕"
}

/// 所有新加的界面文字集中在这里，方便整份替换（R5 结束卡片）。
enum EndCardCopy {
    // MARK: - 文案池

    /// 成功 · 常驻 30 条。
    static let successLines: [EndCardLine] = [
        EndCardLine(title: "到了", subtitle: "今天这一段，算数。"),
        EndCardLine(title: "走够了", subtitle: "时间用完了，路也走完了。"),
        EndCardLine(title: "刚刚好", subtitle: "不多不少，正好一趟。"),
        EndCardLine(title: "这一趟，完成", subtitle: "就这样，回家。"),
        EndCardLine(title: "按点收工", subtitle: "该干嘛干嘛去。"),
        EndCardLine(title: "路走完了", subtitle: "明天同一时间，还走这条？"),
        EndCardLine(title: "收工", subtitle: "脚底下这一段，是你自己的。"),
        EndCardLine(title: "走满", subtitle: "过了那条线，就算一次。"),
        EndCardLine(title: "正好收尾", subtitle: "不用更远，够了。"),
        EndCardLine(title: "一圈回来了", subtitle: "起点还是那个起点。"),
        EndCardLine(title: "到家了", subtitle: "门口了，今天到这儿。"),
        EndCardLine(title: "走成一段", subtitle: "出门时想走的那段，走完了。"),
        EndCardLine(title: "说到做到", subtitle: "定的时间，你走完了。"),
        EndCardLine(title: "走的都算", subtitle: "一步没白走。"),
        EndCardLine(title: "这一圈，圆了", subtitle: "出发的地方，又见到了。"),
        EndCardLine(title: "一分不多", subtitle: "该停就停，正好。"),
        EndCardLine(title: "任务完成", subtitle: "现在可以安心回家了。"),
        EndCardLine(title: "收线", subtitle: "脚一停，今天这段就算完。"),
        EndCardLine(title: "正好用完", subtitle: "没多花，也没少走。"),
        EndCardLine(title: "到这里为止", subtitle: "前面是家，后面是路。"),
        EndCardLine(title: "交差了", subtitle: "跟自己定的时间，对上账了。"),
        EndCardLine(title: "这一段归你", subtitle: "谁也拿不走。"),
        EndCardLine(title: "落地收工", subtitle: "腿是自己的，路也是。"),
        EndCardLine(title: "刚好一整段", subtitle: "不长不短，正合适。"),
        EndCardLine(title: "走透了", subtitle: "身上热了，脑子也空了。"),
        EndCardLine(title: "该停就停", subtitle: "多一步都不走。"),
        EndCardLine(title: "达标", subtitle: "你自己定的时间，你自己走完。"),
        EndCardLine(title: "走完就回家", subtitle: "剩下的时间留给别的。"),
        EndCardLine(title: "里程收好", subtitle: "今天到这儿，够了。"),
        EndCardLine(title: "停在这儿", subtitle: "剩下的路，明天再说。")
    ]

    /// 未成功 · 常驻 30 条。
    static let unsuccessfulLines: [EndCardLine] = [
        EndCardLine(title: "这次短了点", subtitle: "满 5 分钟才算一次，下次多走两步。"),
        EndCardLine(title: "不到 5 分钟", subtitle: "不着急，从 5 分钟开始也行。"),
        EndCardLine(title: "差一点点", subtitle: "再走一会儿就到线了。"),
        EndCardLine(title: "刚出门就回来了？", subtitle: "时间还早，路还长。"),
        EndCardLine(title: "没走满", subtitle: "下次把时间调长一点再出发。"),
        EndCardLine(title: "这一趟有点短", subtitle: "下次出门前，多留一点时间。"),
        EndCardLine(title: "提前收的工", subtitle: "这次先到这儿，下次再走长一点。"),
        EndCardLine(title: "5 分钟是个门槛", subtitle: "到了就算，没到就不算。"),
        EndCardLine(title: "还没开始就结束了", subtitle: "换个长一点的时间试试。"),
        EndCardLine(title: "手滑了？", subtitle: "没关系，点下面的按钮接着走。"),
        EndCardLine(title: "半路回头了", subtitle: "这次不算，下次走完。"),
        EndCardLine(title: "表停了", subtitle: "时间没走够，这趟不作数。"),
        EndCardLine(title: "起得太急", subtitle: "定个长一点的时间，心里有底。"),
        EndCardLine(title: "这次不算数", subtitle: "走到 5 分钟再结束就算。"),
        EndCardLine(title: "没到线", subtitle: "只差几分钟，下次别急着点结束。"),
        EndCardLine(title: "早了", subtitle: "该走的时间还没到，路上再待会儿。"),
        EndCardLine(title: "匆匆一趟", subtitle: "下次让自己多待一会儿。"),
        EndCardLine(title: "一分钟也是走", subtitle: "但今天这次不算。"),
        EndCardLine(title: "这趟先这样", subtitle: "下次凑够时间再来。"),
        EndCardLine(title: "停早了", subtitle: "时间还够，路还没走完。"),
        EndCardLine(title: "没走开", subtitle: "出门几步就回来了，下次走远点。"),
        EndCardLine(title: "时间没花完", subtitle: "定的时间还在，路也可以继续。"),
        EndCardLine(title: "差一口气", subtitle: "下次别在门口停下。"),
        EndCardLine(title: "没到 5 分钟", subtitle: "这条线不难，慢慢来。"),
        EndCardLine(title: "今天这趟，不算", subtitle: "满 5 分钟才算一次。"),
        EndCardLine(title: "短了一点", subtitle: "下次把转盘多转一格。"),
        EndCardLine(title: "收得太快", subtitle: "脚还能走，时间还在。"),
        EndCardLine(title: "提前关门", subtitle: "下次让它自己走到点。"),
        EndCardLine(title: "这一趟，不算", subtitle: "没关系，下一趟算数。"),
        EndCardLine(title: "出门就结束", subtitle: "下次先走两步再说。")
    ]

    /// 节日标题：成功卡当天命中节日时只换标题，副句仍从常驻池取。
    static let holidayTitles: [EndCardHoliday: [String]] = [
        .yuanDan: ["新的一年，先走一段", "元旦第一程", "开年第一步"],
        .chunJie: ["过年也要走一走", "年里的一段路", "走完再去拜年"],
        .yuanXiao: ["月亮圆，路也圆", "元宵走一圈", "灯笼底下走一段"],
        .qingMing: ["春光正好，走一段", "清明踏青一程", "出门看看春天"],
        .laoDong: ["假期第一段路", "劳动节，先歇再走", "放假了，走远点"],
        .duanWu: ["吃了粽子，出来走走", "端午一程", "河边走一段"],
        .zhongQiu: ["月圆，路也圆", "中秋走一段", "月亮底下走"],
        .guoQing: ["长假里的一小段", "国庆第一程", "假期路上见"],
        .chuXi: ["年前最后一段", "除夕走完就吃", "年三十，走一程"]
    ]

    // MARK: - 按钮

    static let doneButton = "完成"

    // MARK: - 读屏

    static let doneAccessibilityLabel = "完成，回到首页"

    // MARK: - 数据标签

    static let distanceLabel = "距离"
    static let durationLabel = "时长"
    static let speedLabel = "平均速度"
    static let kilometersUnit = "公里"
    static let minutesUnit = "分钟"
    /// 平均速度的单位：屏幕上写「公里/时」，旁白读「公里每小时」。
    static let speedUnit = "公里/时"
    static let speedSpokenUnit = "公里每小时"
    /// 距离不到 50 米时那格屏幕上是「—」，旁白不念破折号，念「平均速度，暂无数据」（label 是「平均速度」）。
    static let speedUnavailableSpoken = "暂无数据"
}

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

// MARK: - 一次结束卡片

/// 一次结束卡片：小结和抽到的文案。小结就是那一趟的记录，卡片与历史共用同一份数据、同一个 id。
struct EndCardSession: Equatable {
    let summary: HistoryRecord
    let line: EndCardLine
    let variant: EndCardVariant

    init(summary: HistoryRecord, line: EndCardLine) {
        self.summary = summary
        self.line = line
        self.variant = EndCardVariant(elapsedSeconds: summary.elapsedSeconds)
    }

    /// 卡片上的日期行：出发那天加时段，不按结束时间。
    func dateLine(calendar: Calendar = .current) -> String {
        EndCardFormatting.dateLine(departure: summary.startedAt, calendar: calendar)
    }

    /// 旁白读的日期行：「12月7日傍晚出发」。
    func dateSpoken(calendar: Calendar = .current) -> String {
        EndCardFormatting.dateSpoken(departure: summary.startedAt, calendar: calendar)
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
            return Formatting.minutes(total / 60)
        case .unsuccessful:
            return total < 60 ? "\(total) 秒" : "\(total / 60) 分 \(total % 60) 秒"
        }
    }

    /// 「3.7 公里」，一位小数。
    static func distance(meters: Double) -> String {
        "\(Formatting.kilometers(meters: meters)) \(EndCardCopy.kilometersUnit)"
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
        Stat(value: Formatting.kilometers(meters: meters), unit: EndCardCopy.kilometersUnit)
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

// MARK: - 小结文案

extension HistoryRecord {
    /// 绕圈：没有终点名。
    var isLoop: Bool { destinationName == nil }

    /// 「跑完了」/「骑完了」/「走完了」；提前结束「这次先到这里」。
    var title: String {
        if endedEarly { return "这次先到这里" }
        return "\(activity.verb)完了"
    }

    /// 「目标 30 分钟，用时 30:42」。
    var subtitle: String {
        "目标 \(targetMinutes) 分钟，用时 \(Formatting.elapsed(elapsedSeconds))"
    }

    /// 平均配速：跑步、骑行都写分:秒/公里。
    var averagePace: String {
        Formatting.averagePace(meters: meters, seconds: elapsedSeconds, activity: activity)
    }

    /// 即时点评（v25 §5）：只由本次数据算出，不存储不比较历史；一条命中即止。
    var comment: String? {
        let elapsedMinutes = Int((elapsedSeconds / 60).rounded())
        // 提前结束：只陈述长短。
        if endedEarly {
            let short = targetMinutes - elapsedMinutes
            guard short > 0 else { return nil }
            return String(format: "这次 %d 分钟，比目标短了 %d 分钟。", elapsedMinutes, short)
        }
        // 用时在目标 ±10%（压线）：达成，配速点评在它后面（v25 §5）。
        if elapsedSeconds >= TimeInterval(targetMinutes) * 60 * 0.9,
           elapsedSeconds <= TimeInterval(targetMinutes) * 60 * 1.1 {
            return String(format: "目标 %d 分钟，用时 %@，压线。", targetMinutes, Formatting.elapsed(elapsedSeconds))
        }
        // 配速比较：平均配速换算成分:秒/公里。
        if targetPaceSecondsPerKilometer > 0, meters >= 10 {
            let actual = Formatting.pace(secondsPerKilometer: elapsedSeconds / (meters / 1_000))
            let target = String(
                format: "%d:%02d",
                Int(targetPaceSecondsPerKilometer) / 60,
                Int(targetPaceSecondsPerKilometer) % 60
            )
            let difference = Int(targetPaceSecondsPerKilometer) - Int((elapsedSeconds / (meters / 1_000)).rounded())
            if difference > 0 {
                return String(format: "平均配速 %@，比目标 %@ 快了 %d 秒。", actual, target, difference)
            }
            if difference < 0 {
                return String(format: "配速 %@，比目标慢了 %d 秒。", actual, -difference)
            }
        }
        // 绕圈完成：只陈述距离。
        if isLoop {
            return String(format: "绕了一圈回到起点，距离 %@。", Formatting.distance(meters))
        }
        return nil
    }
}
