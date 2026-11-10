import Foundation

/// 界面共用的时长与距离文案。
enum Formatting {
    /// 预计耗时：四舍五入到整分钟。
    static func duration(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / 60).rounded())) 分钟"
    }

    /// 不到 1 公里显示整数米，否则显示一位小数的公里。
    static func distance(_ meters: Double) -> String {
        meters < 1_000
            ? "\(Int(meters.rounded())) 米"
            : String(format: "%.1f 公里", meters / 1_000)
    }

    /// 已运动时长：不到一小时为 mm:ss，否则为 h:mm:ss。
    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }
}
