import Foundation

/// 期望总耗时：刻度尺按 1 分钟一格拖动，10 分钟到 4 小时。
enum TargetDuration {
    static let initial = 30
    static let minimum = 10
    static let maximum = 240

    static func sanitized(_ minutes: Int) -> Int {
        min(maximum, max(minimum, minutes))
    }

    /// 时长下限：直达预计耗时向上取整到整分钟（不设上限），不低于 `minimum`。
    static func floor(directSeconds: TimeInterval) -> Int {
        // 减去极小量，避免 1440.0000001 秒这类浮点误差多进一分钟。
        max(minimum, Int((directSeconds / 60 - 1e-6).rounded(.up)))
    }

    static func label(_ minutes: Int, language: AppLanguage = .simplifiedChinese) -> String {
        guard minutes >= 60 else { return Formatting.minutes(minutes, language: language) }
        let hours = Formatting.hours(minutes / 60, language: language)
        let remainingMinutes = minutes % 60
        guard remainingMinutes != 0 else { return hours }
        let remainder = language.string("format.remaining_minutes", defaultValue: "\(remainingMinutes) 分", table: "Planning")
        return language.string("format.hours_and_minutes", defaultValue: "\(hours) \(remainder)", table: "Planning")
    }
}
