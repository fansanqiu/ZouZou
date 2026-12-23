import Foundation

// MARK: - 文案

/// 结束卡片上的一条文案：标题与副句一起抽，不拆开组合。
struct EndCardLine: Hashable, Sendable {
    let title: EndCardMessage
    let subtitle: EndCardMessage
}

/// 抽取与去重使用固定标识，展示时再按当前语言解析。
struct EndCardMessage: Hashable, Sendable {
    let key: StaticString
    let fallback: String

    init(_ key: StaticString, _ fallback: String) {
        self.key = key
        self.fallback = fallback
    }

    func text(in language: AppLanguage) -> String {
        language.historyAndEndCard(key, String.LocalizationValue(fallback))
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key.description == rhs.key.description }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key.description)
    }
}

extension AppLanguage {
    func historyAndEndCard(_ key: StaticString, _ fallback: String.LocalizationValue) -> String {
        string(key, defaultValue: fallback, table: "HistoryAndEndCard")
    }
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
        EndCardLine(
            title: .init("endCard.success.01.title", "到了"),
            subtitle: .init("endCard.success.01.subtitle", "今天这一段，算数。")
        ),
        EndCardLine(
            title: .init("endCard.success.02.title", "走够了"),
            subtitle: .init("endCard.success.02.subtitle", "时间用完了，路也走完了。")
        ),
        EndCardLine(
            title: .init("endCard.success.03.title", "刚刚好"),
            subtitle: .init("endCard.success.03.subtitle", "不多不少，正好一趟。")
        ),
        EndCardLine(
            title: .init("endCard.success.04.title", "这一趟，完成"),
            subtitle: .init("endCard.success.04.subtitle", "就这样，回家。")
        ),
        EndCardLine(
            title: .init("endCard.success.05.title", "按点收工"),
            subtitle: .init("endCard.success.05.subtitle", "该干嘛干嘛去。")
        ),
        EndCardLine(
            title: .init("endCard.success.06.title", "路走完了"),
            subtitle: .init("endCard.success.06.subtitle", "明天同一时间，还走这条？")
        ),
        EndCardLine(
            title: .init("endCard.success.07.title", "收工"),
            subtitle: .init("endCard.success.07.subtitle", "脚底下这一段，是你自己的。")
        ),
        EndCardLine(
            title: .init("endCard.success.08.title", "走满"),
            subtitle: .init("endCard.success.08.subtitle", "过了那条线，就算一次。")
        ),
        EndCardLine(
            title: .init("endCard.success.09.title", "正好收尾"),
            subtitle: .init("endCard.success.09.subtitle", "不用更远，够了。")
        ),
        EndCardLine(
            title: .init("endCard.success.10.title", "一圈回来了"),
            subtitle: .init("endCard.success.10.subtitle", "起点还是那个起点。")
        ),
        EndCardLine(
            title: .init("endCard.success.11.title", "到家了"),
            subtitle: .init("endCard.success.11.subtitle", "门口了，今天到这儿。")
        ),
        EndCardLine(
            title: .init("endCard.success.12.title", "走成一段"),
            subtitle: .init("endCard.success.12.subtitle", "出门时想走的那段，走完了。")
        ),
        EndCardLine(
            title: .init("endCard.success.13.title", "说到做到"),
            subtitle: .init("endCard.success.13.subtitle", "定的时间，你走完了。")
        ),
        EndCardLine(
            title: .init("endCard.success.14.title", "走的都算"),
            subtitle: .init("endCard.success.14.subtitle", "一步没白走。")
        ),
        EndCardLine(
            title: .init("endCard.success.15.title", "这一圈，圆了"),
            subtitle: .init("endCard.success.15.subtitle", "出发的地方，又见到了。")
        ),
        EndCardLine(
            title: .init("endCard.success.16.title", "一分不多"),
            subtitle: .init("endCard.success.16.subtitle", "该停就停，正好。")
        ),
        EndCardLine(
            title: .init("endCard.success.17.title", "任务完成"),
            subtitle: .init("endCard.success.17.subtitle", "现在可以安心回家了。")
        ),
        EndCardLine(
            title: .init("endCard.success.18.title", "收线"),
            subtitle: .init("endCard.success.18.subtitle", "脚一停，今天这段就算完。")
        ),
        EndCardLine(
            title: .init("endCard.success.19.title", "正好用完"),
            subtitle: .init("endCard.success.19.subtitle", "没多花，也没少走。")
        ),
        EndCardLine(
            title: .init("endCard.success.20.title", "到这里为止"),
            subtitle: .init("endCard.success.20.subtitle", "前面是家，后面是路。")
        ),
        EndCardLine(
            title: .init("endCard.success.21.title", "交差了"),
            subtitle: .init("endCard.success.21.subtitle", "跟自己定的时间，对上账了。")
        ),
        EndCardLine(
            title: .init("endCard.success.22.title", "这一段归你"),
            subtitle: .init("endCard.success.22.subtitle", "谁也拿不走。")
        ),
        EndCardLine(
            title: .init("endCard.success.23.title", "落地收工"),
            subtitle: .init("endCard.success.23.subtitle", "腿是自己的，路也是。")
        ),
        EndCardLine(
            title: .init("endCard.success.24.title", "刚好一整段"),
            subtitle: .init("endCard.success.24.subtitle", "不长不短，正合适。")
        ),
        EndCardLine(
            title: .init("endCard.success.25.title", "走透了"),
            subtitle: .init("endCard.success.25.subtitle", "身上热了，脑子也空了。")
        ),
        EndCardLine(
            title: .init("endCard.success.26.title", "该停就停"),
            subtitle: .init("endCard.success.26.subtitle", "多一步都不走。")
        ),
        EndCardLine(
            title: .init("endCard.success.27.title", "达标"),
            subtitle: .init("endCard.success.27.subtitle", "你自己定的时间，你自己走完。")
        ),
        EndCardLine(
            title: .init("endCard.success.28.title", "走完就回家"),
            subtitle: .init("endCard.success.28.subtitle", "剩下的时间留给别的。")
        ),
        EndCardLine(
            title: .init("endCard.success.29.title", "里程收好"),
            subtitle: .init("endCard.success.29.subtitle", "今天到这儿，够了。")
        ),
        EndCardLine(
            title: .init("endCard.success.30.title", "停在这儿"),
            subtitle: .init("endCard.success.30.subtitle", "剩下的路，明天再说。")
        )
    ]

    /// 未成功 · 常驻 30 条。
    static let unsuccessfulLines: [EndCardLine] = [
        EndCardLine(
            title: .init("endCard.short.01.title", "这次短了点"),
            subtitle: .init("endCard.short.01.subtitle", "满 5 分钟才算一次，下次多走两步。")
        ),
        EndCardLine(
            title: .init("endCard.short.02.title", "不到 5 分钟"),
            subtitle: .init("endCard.short.02.subtitle", "不着急，从 5 分钟开始也行。")
        ),
        EndCardLine(
            title: .init("endCard.short.03.title", "差一点点"),
            subtitle: .init("endCard.short.03.subtitle", "再走一会儿就到线了。")
        ),
        EndCardLine(
            title: .init("endCard.short.04.title", "刚出门就回来了？"),
            subtitle: .init("endCard.short.04.subtitle", "时间还早，路还长。")
        ),
        EndCardLine(
            title: .init("endCard.short.05.title", "没走满"),
            subtitle: .init("endCard.short.05.subtitle", "下次把时间调长一点再出发。")
        ),
        EndCardLine(
            title: .init("endCard.short.06.title", "这一趟有点短"),
            subtitle: .init("endCard.short.06.subtitle", "下次出门前，多留一点时间。")
        ),
        EndCardLine(
            title: .init("endCard.short.07.title", "提前收的工"),
            subtitle: .init("endCard.short.07.subtitle", "这次先到这儿，下次再走长一点。")
        ),
        EndCardLine(
            title: .init("endCard.short.08.title", "5 分钟是个门槛"),
            subtitle: .init("endCard.short.08.subtitle", "到了就算，没到就不算。")
        ),
        EndCardLine(
            title: .init("endCard.short.09.title", "还没开始就结束了"),
            subtitle: .init("endCard.short.09.subtitle", "换个长一点的时间试试。")
        ),
        EndCardLine(
            title: .init("endCard.short.10.title", "手滑了？"),
            subtitle: .init("endCard.short.10.subtitle", "没关系，点下面的按钮接着走。")
        ),
        EndCardLine(
            title: .init("endCard.short.11.title", "半路回头了"),
            subtitle: .init("endCard.short.11.subtitle", "这次不算，下次走完。")
        ),
        EndCardLine(
            title: .init("endCard.short.12.title", "表停了"),
            subtitle: .init("endCard.short.12.subtitle", "时间没走够，这趟不作数。")
        ),
        EndCardLine(
            title: .init("endCard.short.13.title", "起得太急"),
            subtitle: .init("endCard.short.13.subtitle", "定个长一点的时间，心里有底。")
        ),
        EndCardLine(
            title: .init("endCard.short.14.title", "这次不算数"),
            subtitle: .init("endCard.short.14.subtitle", "走到 5 分钟再结束就算。")
        ),
        EndCardLine(
            title: .init("endCard.short.15.title", "没到线"),
            subtitle: .init("endCard.short.15.subtitle", "只差几分钟，下次别急着点结束。")
        ),
        EndCardLine(
            title: .init("endCard.short.16.title", "早了"),
            subtitle: .init("endCard.short.16.subtitle", "该走的时间还没到，路上再待会儿。")
        ),
        EndCardLine(
            title: .init("endCard.short.17.title", "匆匆一趟"),
            subtitle: .init("endCard.short.17.subtitle", "下次让自己多待一会儿。")
        ),
        EndCardLine(
            title: .init("endCard.short.18.title", "一分钟也是走"),
            subtitle: .init("endCard.short.18.subtitle", "但今天这次不算。")
        ),
        EndCardLine(
            title: .init("endCard.short.19.title", "这趟先这样"),
            subtitle: .init("endCard.short.19.subtitle", "下次凑够时间再来。")
        ),
        EndCardLine(
            title: .init("endCard.short.20.title", "停早了"),
            subtitle: .init("endCard.short.20.subtitle", "时间还够，路还没走完。")
        ),
        EndCardLine(
            title: .init("endCard.short.21.title", "没走开"),
            subtitle: .init("endCard.short.21.subtitle", "出门几步就回来了，下次走远点。")
        ),
        EndCardLine(
            title: .init("endCard.short.22.title", "时间没花完"),
            subtitle: .init("endCard.short.22.subtitle", "定的时间还在，路也可以继续。")
        ),
        EndCardLine(
            title: .init("endCard.short.23.title", "差一口气"),
            subtitle: .init("endCard.short.23.subtitle", "下次别在门口停下。")
        ),
        EndCardLine(
            title: .init("endCard.short.24.title", "没到 5 分钟"),
            subtitle: .init("endCard.short.24.subtitle", "这条线不难，慢慢来。")
        ),
        EndCardLine(
            title: .init("endCard.short.25.title", "今天这趟，不算"),
            subtitle: .init("endCard.short.25.subtitle", "满 5 分钟才算一次。")
        ),
        EndCardLine(
            title: .init("endCard.short.26.title", "短了一点"),
            subtitle: .init("endCard.short.26.subtitle", "下次把转盘多转一格。")
        ),
        EndCardLine(
            title: .init("endCard.short.27.title", "收得太快"),
            subtitle: .init("endCard.short.27.subtitle", "脚还能走，时间还在。")
        ),
        EndCardLine(
            title: .init("endCard.short.28.title", "提前关门"),
            subtitle: .init("endCard.short.28.subtitle", "下次让它自己走到点。")
        ),
        EndCardLine(
            title: .init("endCard.short.29.title", "这一趟，不算"),
            subtitle: .init("endCard.short.29.subtitle", "没关系，下一趟算数。")
        ),
        EndCardLine(
            title: .init("endCard.short.30.title", "出门就结束"),
            subtitle: .init("endCard.short.30.subtitle", "下次先走两步再说。")
        )
    ]

    /// 节日标题：成功卡当天命中节日时只换标题，副句仍从常驻池取。
    static let holidayTitles: [EndCardHoliday: [EndCardMessage]] = [
        .yuanDan: [
            .init("endCard.holiday.newYear.1", "新的一年，先走一段"),
            .init("endCard.holiday.newYear.2", "元旦第一程"),
            .init("endCard.holiday.newYear.3", "开年第一步")
        ],
        .chunJie: [
            .init("endCard.holiday.lunarNewYear.1", "过年也要走一走"),
            .init("endCard.holiday.lunarNewYear.2", "年里的一段路"),
            .init("endCard.holiday.lunarNewYear.3", "走完再去拜年")
        ],
        .yuanXiao: [
            .init("endCard.holiday.lanternFestival.1", "月亮圆，路也圆"),
            .init("endCard.holiday.lanternFestival.2", "元宵走一圈"),
            .init("endCard.holiday.lanternFestival.3", "灯笼底下走一段")
        ],
        .qingMing: [
            .init("endCard.holiday.qingming.1", "春光正好，走一段"),
            .init("endCard.holiday.qingming.2", "清明踏青一程"),
            .init("endCard.holiday.qingming.3", "出门看看春天")
        ],
        .laoDong: [
            .init("endCard.holiday.laborDay.1", "假期第一段路"),
            .init("endCard.holiday.laborDay.2", "劳动节，先歇再走"),
            .init("endCard.holiday.laborDay.3", "放假了，走远点")
        ],
        .duanWu: [
            .init("endCard.holiday.dragonBoat.1", "吃了粽子，出来走走"),
            .init("endCard.holiday.dragonBoat.2", "端午一程"),
            .init("endCard.holiday.dragonBoat.3", "河边走一段")
        ],
        .zhongQiu: [
            .init("endCard.holiday.midAutumn.1", "月圆，路也圆"),
            .init("endCard.holiday.midAutumn.2", "中秋走一段"),
            .init("endCard.holiday.midAutumn.3", "月亮底下走")
        ],
        .guoQing: [
            .init("endCard.holiday.nationalDay.1", "长假里的一小段"),
            .init("endCard.holiday.nationalDay.2", "国庆第一程"),
            .init("endCard.holiday.nationalDay.3", "假期路上见")
        ],
        .chuXi: [
            .init("endCard.holiday.lunarNewYearEve.1", "年前最后一段"),
            .init("endCard.holiday.lunarNewYearEve.2", "除夕走完就吃"),
            .init("endCard.holiday.lunarNewYearEve.3", "年三十，走一程")
        ]
    ]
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
    func dateLine(calendar: Calendar = .current, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        EndCardFormatting.dateLine(departure: summary.startedAt, calendar: calendar, language: language, locale: locale)
    }

    /// 旁白读的日期行：「12月7日傍晚出发」。
    func dateSpoken(calendar: Calendar = .current, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        EndCardFormatting.dateSpoken(departure: summary.startedAt, calendar: calendar, language: language, locale: locale)
    }
}

// MARK: - 数据格式

enum EndCardFormatting {

    /// 「12月7日 清晨」：出发那天的日期加时段，不写年份、星期和钟点。
    static func dateLine(departure: Date, calendar: Calendar = .current, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        let date = formattedDate(departure, calendar: calendar, locale: locale ?? language.locale)
        let timeOfDay = period(hour: calendar.component(.hour, from: departure), language: language)
        return language.historyAndEndCard("endCard.date.line", "\(date) \(timeOfDay)")
    }

    /// 旁白读的日期行包含「出发」。
    static func dateSpoken(departure: Date, calendar: Calendar = .current, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        let date = formattedDate(departure, calendar: calendar, locale: locale ?? language.locale)
        let timeOfDay = period(hour: calendar.component(.hour, from: departure), language: language)
        return language.historyAndEndCard("endCard.date.spoken", "\(date)\(timeOfDay)出发")
    }

    private static func formattedDate(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .month(.abbreviated).day())
    }

    /// 清晨 5–8 点，上午 9–11，下午 12–16，傍晚 17–19，夜里 20 点到次日 4 点。
    static func period(hour: Int, language: AppLanguage = .simplifiedChinese) -> String {
        switch hour {
        case 5...8: language.historyAndEndCard("endCard.period.earlyMorning", "清晨")
        case 9...11: language.historyAndEndCard("endCard.period.morning", "上午")
        case 12...16: language.historyAndEndCard("endCard.period.afternoon", "下午")
        case 17...19: language.historyAndEndCard("endCard.period.evening", "傍晚")
        default: language.historyAndEndCard("endCard.period.night", "夜里")
        }
    }

    /// 成功显示整分钟，未成功显示分秒。
    static func duration(seconds: TimeInterval, variant: EndCardVariant, language: AppLanguage = .simplifiedChinese) -> String {
        let total = max(0, Int(seconds))
        let minutes = total / 60
        if variant == .success {
            return language.historyAndEndCard("duration.minutes", "\(minutes) 分钟")
        }
        let seconds = total % 60
        if minutes == 0 {
            return language.historyAndEndCard("duration.shortSeconds", "\(seconds) 秒")
        }
        return language.historyAndEndCard("duration.shortMinutesSeconds", "\(minutes) 分 \(seconds) 秒")
    }

    static func durationSpoken(seconds: TimeInterval, variant: EndCardVariant, language: AppLanguage) -> String {
        if variant == .success {
            return duration(seconds: seconds, variant: variant, language: language)
        }
        return Duration.seconds(max(0, Int(seconds)))
            .formatted(.units(allowed: [.minutes, .seconds], width: .wide).locale(language.locale))
    }

    /// 「3.7 公里」，一位小数。
    static func distance(meters: Double, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        distanceStat(meters: meters, language: language, locale: locale).text
    }

    /// 「7.4 公里/时」：这一次的距离除以用时，一位小数；距离不到 50 米时不算。
    static func speed(seconds: TimeInterval, meters: Double, language: AppLanguage = .simplifiedChinese) -> String {
        speed(kilometersPerHour: kilometersPerHour(seconds: seconds, meters: meters), language: language)
    }

    /// 历史记录直接使用存下来的平均速度。
    static func speed(kilometersPerHour: Double?, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        speedStat(kilometersPerHour: kilometersPerHour, language: language, locale: locale).text
    }

    /// 数据卡上的一格：数值和单位分开，放不下时换行。
    struct Stat: Equatable {
        var value: String
        var unit: String?

        var text: String {
            guard let unit else { return value }
            return "\(value) \(unit)"
        }
    }

    static func distanceStat(meters: Double, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> Stat {
        Stat(value: decimal(max(0, meters) / 1_000, locale: locale ?? language.locale), unit: language.historyAndEndCard("unit.kilometers", "公里"))
    }

    static func durationStat(seconds: TimeInterval, variant: EndCardVariant, language: AppLanguage = .simplifiedChinese) -> Stat {
        if variant == .unsuccessful {
            return Stat(value: duration(seconds: seconds, variant: variant, language: language), unit: nil)
        }
        let minutes = max(0, Int(seconds)) / 60
        return Stat(
            value: minutes.formatted(.number.grouping(.never).locale(language.locale)),
            unit: language.historyAndEndCard("unit.minutes", "分钟")
        )
    }

    static func speedStat(seconds: TimeInterval, meters: Double, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> Stat {
        speedStat(kilometersPerHour: kilometersPerHour(seconds: seconds, meters: meters), language: language, locale: locale)
    }

    private static func speedStat(kilometersPerHour: Double?, language: AppLanguage, locale: Locale?) -> Stat {
        guard let kilometersPerHour else { return Stat(value: "—", unit: nil) }
        return Stat(value: decimal(kilometersPerHour, locale: locale ?? language.locale), unit: language.historyAndEndCard("unit.speed", "公里/时"))
    }

    static func speedSpoken(seconds: TimeInterval, meters: Double, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        speedSpoken(kilometersPerHour: kilometersPerHour(seconds: seconds, meters: meters), language: language, locale: locale)
    }

    static func speedSpoken(kilometersPerHour: Double?, language: AppLanguage, locale: Locale? = nil) -> String {
        guard let kilometersPerHour else { return language.historyAndEndCard("speed.unavailable", "暂无数据") }
        let speed = decimal(kilometersPerHour, locale: locale ?? language.locale)
        return language.historyAndEndCard("speed.spoken", "\(speed) 公里每小时")
    }

    private static func decimal(_ value: Double, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(locale))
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
