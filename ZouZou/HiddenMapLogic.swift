import Foundation

/// 隐藏地图的纯逻辑：到点提醒时刻与文案。
/// 不依赖 SwiftUI / CoreLocation，命令行工具链下也能直接跑测试。
enum HiddenMapReminder {
    /// 最晚不早于开始后 10 分钟提醒。
    static let minimumLeadSeconds: TimeInterval = 600
    /// 最晚不晚于结束前 3 分钟提醒。
    static let endBufferSeconds: TimeInterval = 180
    /// 提示条主句 / 通知标题。
    static let bannerTitle = "该往回走了"

    /// 提醒时刻（自导航开始起算的秒数）：设置时长的一半，夹在 [10 分钟, 时长 − 3 分钟]。
    /// 上下界冲突（时长不足 13 分钟）时取上界，保证总在结束前提醒；时长非正时为 0。
    static func deadlineSeconds(durationSeconds: TimeInterval) -> TimeInterval {
        guard durationSeconds > 0 else { return 0 }
        let half = durationSeconds / 2
        let lower = minimumLeadSeconds
        let upper = durationSeconds - endBufferSeconds
        // 上界低过下限：短时长的上下界没法同时满足，取上界（结束前 3 分钟）。
        guard upper > lower else { return max(0, upper) }
        return min(max(half, lower), upper)
    }

    /// 到点时的已走分钟数（到点 ≈ 提醒时刻）。
    static func elapsedMinutes(deadlineSeconds: TimeInterval) -> Int {
        max(0, Int((deadlineSeconds / 60).rounded()))
    }

    /// 回到出发点约几分钟：按剩余计划时间估算，最少 0 分钟。
    static func returnMinutes(durationSeconds: TimeInterval, deadlineSeconds: TimeInterval) -> Int {
        max(0, Int(((durationSeconds - deadlineSeconds) / 60).rounded()))
    }

    /// 提示条 / 通知正文：「已走 X 分钟，回到出发点约 Y 分钟。」不写位置。
    static func bannerBody(durationSeconds: TimeInterval) -> String {
        let deadline = deadlineSeconds(durationSeconds: durationSeconds)
        let elapsed = elapsedMinutes(deadlineSeconds: deadline)
        let back = returnMinutes(durationSeconds: durationSeconds, deadlineSeconds: deadline)
        return "已走 \(elapsed) 分钟，回到出发点约 \(back) 分钟。"
    }
}

/// 粒子画布的一个点：位置、速度系数、横摆相位。
struct HiddenMapParticle: Equatable, Sendable {
    let index: Int
    /// 横向位置（0…1，相对画布宽）。
    let x: Double
    /// 纵向起始位置（0…1）。
    let y: Double
    /// 6 秒一轮的速度系数（0.7…1.3）。
    let speedFactor: Double
    /// 正弦横摆相位（0…2π）。
    let phase: Double
}

/// 隐藏地图粒子：40 个点、6 秒一轮、30fps 封顶；减少动态或低电量时不生成。
enum HiddenMapScene {
    static let pointCount = 40
    /// 每个点从下往上飘一轮的时长。
    static let cycleSeconds: TimeInterval = 6
    static let particleDiameter: Double = 4
    static let peakOpacity: Double = 0.5
    static let canvasSide: Double = 320
    static let canvasBackgroundOpacity: Double = 0.06
    /// 30fps 封顶：最小帧间隔。
    static let minimumFrameInterval: TimeInterval = 1.0 / 30.0

    /// 减少动态或低电量：不画粒子，到点直接出静态箭头。
    static func animates(reduceMotion: Bool, lowPower: Bool) -> Bool {
        !reduceMotion && !lowPower
    }

    /// 按给定随机源生成一组固定的粒子；不画粒子时返回空数组。
    /// 进入隐藏地图时生成一次并记住，不每帧重算。
    static func particles<G: RandomNumberGenerator>(
        reduceMotion: Bool,
        lowPower: Bool,
        using generator: inout G
    ) -> [HiddenMapParticle] {
        guard animates(reduceMotion: reduceMotion, lowPower: lowPower) else { return [] }
        return (0..<pointCount).map { index in
            HiddenMapParticle(
                index: index,
                x: Double.random(in: 0...1, using: &generator),
                y: Double.random(in: 0...1, using: &generator),
                speedFactor: Double.random(in: 0.7...1.3, using: &generator),
                phase: Double.random(in: 0...(2 * .pi), using: &generator)
            )
        }
    }
}

/// 隐藏地图的几何：从当前位置指向出发点的方位角，供静态指针使用。
enum HiddenMapGeometry {
    /// 方位角（0°…360°，正北为 0，顺时针）。两点的经纬度用球面公式，避免长距离误差。
    static func bearing(
        fromLatitude: Double, fromLongitude: Double,
        toLatitude: Double, toLongitude: Double
    ) -> Double {
        let lat1 = fromLatitude * .pi / 180
        let lat2 = toLatitude * .pi / 180
        let deltaLon = (toLongitude - fromLongitude) * .pi / 180
        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// 指针旋转角：箭头（朝上=正北）要指向方位角，抵消手机朝向。
    /// 方位角与朝向都按顺时针度数，结果规整到 0°…360°。
    static func pointerRotation(bearing: Double, heading: Double) -> Double {
        (bearing - heading).truncatingRemainder(dividingBy: 360)
    }
}
