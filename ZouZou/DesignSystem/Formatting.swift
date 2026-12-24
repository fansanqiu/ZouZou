import SwiftUI
import UIKit

/// 界面共用的时长与距离文案：数值格式只在这里实现一份，别处的同名格式都是它的薄包装。
enum Formatting {
    /// 整分钟：「32 分钟」。
    static func minutes(_ value: Int, language: AppLanguage = .simplifiedChinese) -> String {
        language.string("format.minutes", defaultValue: "\(value) 分钟", table: "Planning")
    }

    static func hours(_ value: Int, language: AppLanguage) -> String {
        language.string("format.hours", defaultValue: "\(value) 小时", table: "Planning")
    }

    /// 预计耗时：四舍五入到整分钟。
    static func duration(_ seconds: TimeInterval, language: AppLanguage = .simplifiedChinese) -> String {
        minutes(Int((seconds / 60).rounded()), language: language)
    }

    /// 一位小数的公里数，不带单位：「3.7」。不足一米按 0 算。
    static func kilometers(meters: Double, language: AppLanguage = .simplifiedChinese, locale: Locale? = nil) -> String {
        (max(0, meters) / 1_000).formatted(.number.precision(.fractionLength(1)).locale(locale ?? language.locale))
    }

    /// 不到 1 公里显示整数米，否则显示一位小数的公里。
    static func distance(_ meters: Double) -> String {
        distance(meters, language: .simplifiedChinese)
    }

    static func distance(_ meters: Double, language: AppLanguage, locale: Locale? = nil) -> String {
        if meters < 1_000 {
            let value = Int(meters.rounded())
            return language.string("format.meters", defaultValue: "\(value) 米", table: "Planning")
        }
        let value = kilometers(meters: meters, language: language, locale: locale)
        return language.string("format.kilometers", defaultValue: "\(value) 公里", table: "Planning")
    }

    /// 坐标文字：四位小数，用于大头针查不到地址时显示。
    static func coordinate(_ point: Coordinate) -> String {
        String(format: "%.4f, %.4f", point.latitude, point.longitude)
    }

    /// 旁白读的坐标：两位小数。
    static func spokenCoordinate(_ point: Coordinate) -> String {
        String(format: "%.2f, %.2f", point.latitude, point.longitude)
    }

    /// 已运动时长：不到一小时为 mm:ss，否则为 h:mm:ss。
    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// 秒/公里 → 「6:01」（分:秒）。
    static func pace(secondsPerKilometer: Double) -> String {
        let perKilometer = Int(secondsPerKilometer.rounded())
        return String(format: "%d:%02d", perKilometer / 60, perKilometer % 60)
    }

    /// 平均配速：跑步与骑行都是「6:01」（分:秒/公里）。距离不到 10 米或用时不到 1 秒时为「--」，绝不显示「0:00」。
    static func averagePace(meters: Double, seconds: TimeInterval, activity: Activity) -> String {
        guard meters >= 10, seconds >= 1 else { return "--" }
        return pace(secondsPerKilometer: seconds / (meters / 1_000))
    }

    /// 分:秒。骑行配速（公里/时）也换算成骑一公里用多少分钟，如 20 公里/时 = 「3:00」。
    static func paceMinutesPerKilometer(_ pace: Pace) -> String {
        self.pace(secondsPerKilometer: pace.duration(for: 1_000))
    }

}

/// 主题：现在只有内置一套（系统蓝主色）。收拢成 struct 以便后续扩展多主题；
/// 色值用系统语义色（随深浅自动适配），不写死自定义 hex。
struct AppTheme {
    /// 主色：系统蓝，浅 #007AFF / 深 #0A84FF（Assets 里的 AccentColor）。
    var accent: UIColor
    /// 主色上的文字：蓝底白字，深浅都是白。
    var onAccentUIColor: UIColor
    /// 备选路线：灰蓝 #8A9BA8。
    var alternateRoute: UIColor
    /// 起点：青蓝 systemCyan，浅 #32ADE6 / 深 #64D2FF。
    var origin: UIColor

    /// 内置主题：系统蓝。
    static let system = AppTheme(
        accent: UIColor(named: "AccentColor") ?? .systemBlue,
        onAccentUIColor: .white,
        alternateRoute: UIColor(red: 138 / 255, green: 155 / 255, blue: 168 / 255, alpha: 1),
        origin: .systemCyan
    )
}

enum Theme {
    /// 当前主题。以后加主题是换这个 `current`，引用面不用改。
    /// 用 let（现只内置一套、不露切换入口）；真要做切换再改成 nonisolated(unsafe) var。
    static let current: AppTheme = .system

    static var accent: UIColor { current.accent }
    static var onAccentUIColor: UIColor { current.onAccentUIColor }
    static var alternateRoute: UIColor { current.alternateRoute }
    static var origin: UIColor { current.origin }

    /// 选点大头针与运动设置页的终点针：主色圆（直径 20，白边 3，投影）+ 3×20 细杆，杆底就是落点。
    static let centerPinImage: UIImage = {
        let circle: CGFloat = 20, border: CGFloat = 3, stem = CGSize(width: 3, height: 20), pad: CGFloat = 4
        let outer = circle + border * 2
        let size = CGSize(width: outer + pad * 2, height: pad + outer + stem.height - border)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let head = CGRect(x: pad, y: pad, width: outer, height: outer)
            let stemRect = CGRect(x: size.width / 2 - stem.width / 2, y: head.maxY - border, width: stem.width, height: stem.height)
            UIColor.white.setFill()
            UIBezierPath(roundedRect: stemRect.insetBy(dx: -0.5, dy: 0), cornerRadius: 1.5).fill()
            accent.setFill()
            UIBezierPath(roundedRect: stemRect, cornerRadius: 1.5).fill()
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.3).cgColor)
            UIColor.white.setFill()
            UIBezierPath(ovalIn: head).fill()
            cg.restoreGState()
            accent.setFill()
            UIBezierPath(ovalIn: head.insetBy(dx: border, dy: border)).fill()
        }
    }()
}

extension Animation {
    /// 默认临界阻尼；用户开启"减弱动态效果"时改为短暂的淡入淡出。
    static func standard(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.35)
    }
}

extension Color {
    static let onAccent = Color(uiColor: Theme.onAccentUIColor)
    /// 主色浅底：浅色 12%，深色 18%。
    static let accentSoft = Color(uiColor: UIColor { traits in
        Theme.accent.resolvedColor(with: traits).withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.18 : 0.12)
    })
    static let originBlue = Color(uiColor: Theme.origin)
    static let translucentSheetBackground = Color(uiColor: UIColor { traits in
        let gray: CGFloat = 43.0 / 255.0
        return traits.userInterfaceStyle == .dark
            ? UIColor.black.withAlphaComponent(0.08)
            : UIColor(red: gray, green: gray, blue: gray, alpha: 0.18)
    })
    /// 面板底：实底而不是毛玻璃，避免背后的路网颜色透上来（浅色 96%，深色 94%）。
    static let panelBackground = Color(uiColor: UIColor { traits in
        UIColor.systemGroupedBackground
            .resolvedColor(with: traits)
            .withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.94 : 0.96)
    })
    /// 面板里的卡片：白浅色半透明，玻璃面板里透出层次（浅色 white 0.6、深色 white 0.17 0.6，Colo 规格四）；
    /// 开启「减弱透明度」时退回不透明，保住可读性。
    static func cardBackground(reduceTransparency: Bool) -> Color {
        Color(uiColor: UIColor { traits in
            if reduceTransparency {
                return traits.userInterfaceStyle == .dark ? UIColor(white: 0.17, alpha: 1) : .white
            }
            return traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.17, alpha: 0.6)
                : UIColor.white.withAlphaComponent(0.6)
        })
    }
    /// 玻璃弹窗内的列表背景色：浅色 #2B2B2B 10%，深色 #FFFFFF 8%；
    /// 开启「减弱透明度」时退回不透明的系统分组卡片底色，保住可读性。
    static func listCardBackground(reduceTransparency: Bool) -> Color {
        Color(uiColor: UIColor { traits in
            if reduceTransparency {
                return UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            }
            let gray: CGFloat = 43.0 / 255.0
            return traits.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.08)
                : UIColor(red: gray, green: gray, blue: gray, alpha: 0.10)
        })
    }
    /// 地图页顶部渐变遮罩的起色：85% 的窗口底色。
    static let statusBarScrim = Color(uiColor: UIColor { traits in
        UIColor.systemBackground
            .resolvedColor(with: traits)
            .withAlphaComponent(0.85)
    })
    /// 路线小图底：浅灰，深色 #2A2C2B。
    static let thumbnailBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 42 / 255, green: 44 / 255, blue: 43 / 255, alpha: 1)
            : UIColor(red: 0.93, green: 0.94, blue: 0.935, alpha: 1)
    })
    /// 只用于「结束」的红色：浅色 #E5483C，深色 #FF5E52。
    static let danger = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 255 / 255, green: 94 / 255, blue: 82 / 255, alpha: 1)
            : UIColor(red: 229 / 255, green: 72 / 255, blue: 60 / 255, alpha: 1)
    })
}

