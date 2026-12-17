import Foundation

/// 期望总耗时：刻度尺按 1 分钟一格拖动，10 分钟到 12 小时。
enum TargetDuration {
    static let initial = 30
    static let minimum = 10
    static let maximum = 720

    static func sanitized(_ minutes: Int) -> Int {
        min(maximum, max(minimum, minutes))
    }

    /// 时长下限：直达预计耗时向上取整到整分钟（不设上限），不低于 `minimum`。
    static func floor(directSeconds: TimeInterval) -> Int {
        // 减去极小量，避免 1440.0000001 秒这类浮点误差多进一分钟。
        max(minimum, Int((directSeconds / 60 - 1e-6).rounded(.up)))
    }

    /// 时长的数字与单位分段：「45 分钟」「1 小时 35 分」「2 小时」。
    static func parts(_ minutes: Int) -> [(value: Int, unit: String)] {
        guard minutes >= 60 else { return [(minutes, "分钟")] }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? [(hours, "小时")] : [(hours, "小时"), (rest, "分")]
    }

    static func label(_ minutes: Int) -> String {
        parts(minutes).map { "\($0.value) \($0.unit)" }.joined(separator: " ")
    }
}
