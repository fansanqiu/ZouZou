import Foundation

/// 隐藏地图的纯逻辑：到点提醒时刻与文案。
/// 不依赖 SwiftUI / CoreLocation，命令行工具链下也能直接跑测试。
enum HiddenMapReminder {
    /// 最晚不早于开始后 10 分钟提醒。
    static let minimumLeadSeconds: TimeInterval = 600
    /// 最晚不晚于结束前 3 分钟提醒。
    static let endBufferSeconds: TimeInterval = 180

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
    static func bannerBody(durationSeconds: TimeInterval, language: AppLanguage) -> String {
        let deadline = deadlineSeconds(durationSeconds: durationSeconds)
        let format = Measurement<UnitDuration>.FormatStyle(width: .wide, usage: .asProvided, numberFormatStyle: .number)
            .locale(language.locale)
        let elapsed = Measurement(value: Double(elapsedMinutes(deadlineSeconds: deadline)), unit: UnitDuration.minutes)
        let back = Measurement(
            value: Double(returnMinutes(durationSeconds: durationSeconds, deadlineSeconds: deadline)),
            unit: UnitDuration.minutes
        )
        return language.string(
            "hiddenMap.reminder.body",
            defaultValue: "已走 \(elapsed.formatted(format))，回到出发点约 \(back.formatted(format))。",
            table: "HiddenMap"
        )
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

    /// 一个点在某一时刻的飘移位置（0…1，相对画布宽高）与渐隐后的透明度。
    /// 画布每帧和到点聚拢的起手都用这一个公式，交接时不跳。
    static func drift(
        of particle: HiddenMapParticle, elapsed: TimeInterval
    ) -> (position: HiddenMapConvergence.Point, opacity: Double) {
        let cycles = elapsed / cycleSeconds * particle.speedFactor
        let progress = (cycles + particle.y).truncatingRemainder(dividingBy: 1)
        let wobble = sin(progress * 2 * .pi + particle.phase) * 8 / canvasSide
        // 两端各 1/6 行程线性降到 0。
        let edge = min(progress, 1 - progress) / (1.0 / 6.0)
        return (
            HiddenMapConvergence.Point(x: particle.x + wobble, y: 1 - progress),
            peakOpacity * max(0, min(1, edge))
        )
    }
}

/// 到点聚拢：40 个点从当前飘移位置沿一条尖朝上的箭头轮廓重排，0.6 秒 easeOut，
/// 透明度 0.5 → 0.9，半径 2 → 3。聚完才订阅朝向、让箭头跟随旋转。
enum HiddenMapConvergence {
    /// 画布上的一点（0…1，y 向下）。
    struct Point: Equatable, Sendable {
        let x: Double
        let y: Double
    }

    static let duration: TimeInterval = 0.6
    static let startOpacity: Double = HiddenMapScene.peakOpacity
    static let endOpacity: Double = 0.9
    static let startRadius: Double = HiddenMapScene.particleDiameter / 2
    static let endRadius: Double = 3
    /// 箭尖的纵向位置（归一化）：全组最高的点。
    static let tipY: Double = 0.08

    /// 箭头轮廓的顶点（归一化 0…1，尖朝上，y 向下），首尾相连。
    static let outline: [Point] = [
        Point(x: 0.5, y: tipY),    // 箭尖
        Point(x: 0.16, y: 0.40),   // 左翼
        Point(x: 0.37, y: 0.40),   // 左颈
        Point(x: 0.37, y: 0.90),   // 左杆底
        Point(x: 0.63, y: 0.90),   // 右杆底
        Point(x: 0.63, y: 0.40),   // 右颈
        Point(x: 0.84, y: 0.40),   // 右翼
    ]

    /// 40 个目标点：沿轮廓周长均分，点 0 落在箭尖。等于最远一档的轮廓。
    static var targets: [Point] { targets(for: .far) }

    /// 某一档箭头轮廓上的 40 个目标点：沿周长均分，点 0 落在箭尖。
    static func targets(for stage: HiddenMapProximity.Stage) -> [Point] {
        let outline = HiddenMapProximity.outline(for: stage)
        let count = HiddenMapScene.pointCount
        let edges = (0..<outline.count).map { index -> (start: Point, end: Point, length: Double) in
            let start = outline[index]
            let end = outline[(index + 1) % outline.count]
            return (start, end, hypot(end.x - start.x, end.y - start.y))
        }
        let perimeter = edges.reduce(0) { $0 + $1.length }
        let step = perimeter / Double(count)
        return (0..<count).map { index in
            var remaining = Double(index) * step
            for edge in edges {
                if remaining <= edge.length, edge.length > 0 {
                    let t = remaining / edge.length
                    return Point(
                        x: edge.start.x + (edge.end.x - edge.start.x) * t,
                        y: edge.start.y + (edge.end.y - edge.start.y) * t
                    )
                }
                remaining -= edge.length
            }
            return outline[0]
        }
    }

    /// 聚拢的起点：每个粒子在 `elapsed` 时刻的飘移位置。
    static func starts(for particles: [HiddenMapParticle], at elapsed: TimeInterval) -> [Point] {
        particles.map { HiddenMapScene.drift(of: $0, elapsed: elapsed).position }
    }

    /// 0…1 的三次 easeOut：起手快、收尾慢。
    static func easeOut(_ t: Double) -> Double {
        1 - pow(1 - min(1, max(0, t)), 3)
    }

    static func opacity(at progress: Double) -> Double {
        startOpacity + (endOpacity - startOpacity) * easeOut(progress)
    }

    static func radius(at progress: Double) -> Double {
        startRadius + (endRadius - startRadius) * easeOut(progress)
    }

    static func point(from start: Point, to end: Point, at progress: Double) -> Point {
        let eased = easeOut(progress)
        return Point(
            x: start.x + (end.x - start.x) * eased,
            y: start.y + (end.y - start.y) * eased
        )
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

/// 到点后「越靠近出发点越明确」的分档：只看离出发点的直线距离，不依赖时间或路线。
/// 纯函数，供画面（正常 / 减少动态）共用；不产生数字、不引入绿色。
enum HiddenMapProximity {
    /// 由远到近。
    enum Stage: Int, CaseIterable, Equatable, Sendable {
        case far
        case approaching
        case near
        case close
    }

    /// 刻度环的格数：越近越密。
    static func tickCount(for stage: Stage) -> Int {
        switch stage {
        case .far: 12
        case .approaching: 24
        case .near: 36
        case .close: 72
        }
    }

    /// 箭头两翼的横向保留比例：1 是 1.2 原样，越小两翼越收、箭尖越锐。
    /// 最近一档 0.5 时两翼半宽 0.17，仍比箭杆半宽 0.13 宽。
    static func wingScale(for stage: Stage) -> Double {
        switch stage {
        case .far: 1
        case .approaching: 0.85
        case .near: 0.68
        case .close: 0.5
        }
    }

    /// 某一档的箭头轮廓：箭尖、箭杆不动，只把两翼朝中线收。
    static func outline(for stage: Stage) -> [HiddenMapConvergence.Point] {
        let scale = wingScale(for: stage)
        let base = HiddenMapConvergence.outline
        guard scale != 1 else { return base }
        return base.enumerated().map { index, point in
            // 1 = 左翼，6 = 右翼。
            guard index == 1 || index == 6 else { return point }
            return HiddenMapConvergence.Point(x: 0.5 + (point.x - 0.5) * scale, y: point.y)
        }
    }

    /// 小于 1 公里开始收紧；400 米内明显变清；150 米内最清楚。
    static let approachingDistance: Double = 1_000
    static let nearDistance: Double = 400
    static let closeDistance: Double = 150

    /// 距离未知（还没定位到出发点）时按最远一档；距离非正、非数也按最远一档。
    static func stage(distanceMeters: Double?) -> Stage {
        guard let distance = distanceMeters, distance.isFinite, distance >= 0 else { return .far }
        if distance < closeDistance { return .close }
        if distance < nearDistance { return .near }
        if distance < approachingDistance { return .approaching }
        return .far
    }
}
