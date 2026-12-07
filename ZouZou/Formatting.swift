import SwiftUI
import UIKit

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

    /// 平均配速：跑步与骑行都是「6:01」（分:秒/公里）。距离不到 10 米或用时不到 1 秒时为「--」，绝不显示「0:00」。
    static func averagePace(meters: Double, seconds: TimeInterval, activity: Activity) -> String {
        guard meters >= 10, seconds >= 1 else { return "--" }
        let perKilometer = Int((seconds / (meters / 1_000)).rounded())
        return String(format: "%d:%02d", perKilometer / 60, perKilometer % 60)
    }

    /// 分:秒。骑行配速（公里/时）也换算成骑一公里用多少分钟，如 20 公里/时 = 「3:00」。
    static func paceMinutesPerKilometer(_ pace: Pace) -> String {
        let secondsPerKilometer = Int((pace.duration(for: 1_000)).rounded())
        return String(format: "%d:%02d", secondsPerKilometer / 60, secondsPerKilometer % 60)
    }

    /// 圈里那句「5 公里」里的公里数：整公里不带小数，其余一位小数。
    static func wholeKilometers(_ meters: Double) -> String {
        let kilometers = (meters / 100).rounded() / 10
        return kilometers == kilometers.rounded()
            ? String(format: "%.0f", kilometers)
            : String(format: "%.1f", kilometers)
    }

    /// 公里数，一位小数，如「5.1」。
    static func kilometers(_ meters: Double) -> String {
        String(format: "%.1f", meters / 1_000)
    }
}

/// 主色：浅色 #23704F，深色 #5BC08E（Assets 里的 AccentColor）。
enum Theme {
    static let accent = UIColor(named: "AccentColor") ?? UIColor(red: 35 / 255, green: 112 / 255, blue: 79 / 255, alpha: 1)
    /// 主色上的文字：浅色为白，深色为深绿 #06281A。
    static let onAccentUIColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 6 / 255, green: 40 / 255, blue: 26 / 255, alpha: 1) : .white
    }
    /// 首页头像里的人形：浅色白（深绿底约 6:1），深色改用系统背景色（近黑，浅绿底约 9:1）。
    /// 只给 `HomeAvatar` 用；用户中心的无图头像用 secondaryLabel 叠 tertiarySystemFill，不走这里。
    static let avatarGlyphUIColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.systemBackground.resolvedColor(with: traits)
            : .white
    }
    /// 备选路线：灰绿 #8FA79A。
    static let alternateRoute = UIColor(red: 143 / 255, green: 167 / 255, blue: 154 / 255, alpha: 1)
    /// 起点：蓝色 #0A84FF。
    static let origin = UIColor(red: 10 / 255, green: 132 / 255, blue: 1, alpha: 1)

    /// 选点大头针与运动设置页的终点针：主色圆（直径 20，白边 3，投影）+ 3×14 细杆，杆底就是落点。
    static let centerPinImage: UIImage = {
        let circle: CGFloat = 20, border: CGFloat = 3, stem = CGSize(width: 3, height: 14), pad: CGFloat = 4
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

extension Color {
    static let onAccent = Color(uiColor: Theme.onAccentUIColor)
    /// 主色浅底：浅色 12%，深色 18%。
    static let accentSoft = Color(uiColor: UIColor { traits in
        Theme.accent.resolvedColor(with: traits).withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.18 : 0.12)
    })
    static let originBlue = Color(uiColor: Theme.origin)
    /// 面板底：实底而不是毛玻璃，避免背后的路网颜色透上来（浅色 96%，深色 94%）。
    static let panelBackground = Color(uiColor: UIColor { traits in
        UIColor.systemGroupedBackground
            .resolvedColor(with: traits)
            .withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.94 : 0.96)
    })
    /// 面板里的卡片：浅色纯白，深色系统深灰，都不透明。
    static let cardBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.17, alpha: 1) : .white
    })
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

