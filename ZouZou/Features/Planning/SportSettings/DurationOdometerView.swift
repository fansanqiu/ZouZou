import SwiftUI

/// 运动设置页上方大号读数的按位里程表解算器：固定 `*小时**分钟`（满 10 小时展开十位），按混合进制齿轮联动进位。
struct DurationOdometer: Equatable {
    /// 小时十位滚轮连续相位（基数 10；在 599...600 分钟与低位同步进位）。
    let hourTens: Double
    /// 小时十位槽位水平展开进度（0 = 收起隐藏，1 = 一字符宽；599...600 分钟平滑过渡）。
    let hourTensExpansion: Double
    /// 小时个位滚轮连续相位（基数 10；每小时末 59...60 分钟与分钟位同步进位）。
    let hourOnes: Double
    /// 分钟十位滚轮连续相位（基数 6，显示 0...5；每 10 分钟末 9...10 分钟与个位同步进位）。
    let minuteTens: Double
    /// 分钟个位滚轮连续相位（基数 10，显示 0...9）。
    let minuteOnes: Double

    init(minutes rawValue: Double) {
        let v = max(0, rawValue)

        let k600 = floor(v / 600)
        let rem600 = v - k600 * 600
        self.hourTens = k600 + max(0, rem600 - 599)
        self.hourTensExpansion = min(1, max(0, v - 599))

        let k60 = floor(v / 60)
        let rem60 = v - k60 * 60
        self.hourOnes = k60 + max(0, rem60 - 59)

        let k10 = floor(v / 10)
        let rem10 = v - k10 * 10
        self.minuteTens = k10 + max(0, rem10 - 9)

        self.minuteOnes = v
    }

    /// 静止态格式化文本：「0小时30分钟」「1小时05分钟」「10小时00分钟」。
    static func formatted(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        return String(format: "%d小时%02d分钟", clamped / 60, clamped % 60)
    }

    /// 给定滚轮整数刻度与循环基数对应的单个数字（0..<radix）。
    static func digit(for index: Int, radix: Int) -> Int {
        let m = index % radix
        return m >= 0 ? m : m + radix
    }

    /// 按单列滚轮的转速（数字格/秒）映射拖影半径（pt）：慢拨清晰，快滚拉长拖影。
    static func trailRadius(for digitsPerSecond: Double) -> Double {
        let speed = abs(digitsPerSecond)
        guard speed > 3.5 else { return 0 }
        let normalized = (speed - 3.5) / 48.0
        return 10.0 * (1 - exp(-normalized))
    }
}

struct DurationOdometerView: View {
    let targetMinutes: Double
    let numberFont: Font

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var language
    @State private var smoothedMinutes: Double
    @State private var velocity: Double = 0
    @State private var minuteOnesSpeed: Double = 0
    @State private var lastTick: Date?
    /// 高位三列（小时十位/个位、分钟十位）各自带一层短弹簧跟随：进位时也能完整滚一格并带上拖影。
    @State private var lagged: LaggedColumns

    init(targetMinutes: Double, numberFont: Font) {
        self.targetMinutes = targetMinutes
        self.numberFont = numberFont
        self._smoothedMinutes = State(initialValue: targetMinutes)
        self._lagged = State(initialValue: LaggedColumns(DurationOdometer(minutes: targetMinutes)))
    }

    private var isSettled: Bool {
        abs(smoothedMinutes - targetMinutes) < 0.0004
            && abs(velocity) < 0.004
            && minuteOnesSpeed < 0.2
            && lagged.isSettled(DurationOdometer(minutes: smoothedMinutes))
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || isSettled)) { timeline in
            let activeMinutes = reduceMotion ? targetMinutes.rounded() : smoothedMinutes
            let odometer = DurationOdometer(minutes: activeMinutes)
            let shown = reduceMotion ? odometer : odometer.replacingHigherColumns(with: lagged)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    CollapsibleDigitSlotLayout(progress: odometer.hourTensExpansion) {
                        OdometerDigitWheel(
                            position: shown.hourTens,
                            radix: 10,
                            speed: reduceMotion ? 0 : lagged.hourTensSpeed,
                            font: numberFont,
                            hidesZero: true
                        )
                        .opacity(odometer.hourTensExpansion)
                    }
                    OdometerDigitWheel(
                        position: shown.hourOnes,
                        radix: 10,
                        speed: reduceMotion ? 0 : lagged.hourOnesSpeed,
                        font: numberFont
                    )
                }
                unitText(language.string("sport.odometer_hour", defaultValue: "小时", table: "Planning"))
                    .padding(.trailing, 5)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    OdometerDigitWheel(
                        position: shown.minuteTens,
                        radix: 6,
                        speed: reduceMotion ? 0 : lagged.minuteTensSpeed,
                        font: numberFont
                    )
                    OdometerDigitWheel(
                        position: odometer.minuteOnes,
                        radix: 10,
                        speed: reduceMotion ? 0 : minuteOnesSpeed,
                        font: numberFont
                    )
                }
                unitText(language.string("sport.odometer_minute", defaultValue: "分钟", table: "Planning"))
            }
            .onChange(of: timeline.date) { _, now in
                stepSpring(at: now)
            }
        }
        .onChange(of: targetMinutes) { _, next in
            if reduceMotion {
                smoothedMinutes = next.rounded()
                velocity = 0
                resetSpeeds()
            }
        }
    }

    private func unitText(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func resetSpeeds() {
        minuteOnesSpeed = 0
        lagged = LaggedColumns(DurationOdometer(minutes: targetMinutes.rounded()))
        lastTick = nil
    }

    private func stepSpring(at now: Date) {
        guard !reduceMotion else {
            smoothedMinutes = targetMinutes.rounded()
            velocity = 0
            resetSpeeds()
            return
        }

        let rawDt = lastTick.map { now.timeIntervalSince($0) } ?? (1.0 / 60.0)
        let dt = min(max(rawDt, 1.0 / 240.0), 1.0 / 25.0)
        lastTick = now

        let previousOdometer = DurationOdometer(minutes: smoothedMinutes)

        // 临界阻尼弹簧（zeta = 1.0, omega = 28 rad/s）：顺滑跟随手指与惯性，且在 59↔60 等进位边界绝不反复过冲。
        let omega = 28.0
        let substeps = 4
        let h = dt / Double(substeps)
        var x = smoothedMinutes
        var v = velocity
        for _ in 0..<substeps {
            let accel = omega * omega * (targetMinutes - x) - 2.0 * omega * v
            v += accel * h
            x += v * h
        }

        let nextOdometer = DurationOdometer(minutes: x)
        let blend = 1.0 - exp(-dt / 0.036)
        lagged.step(toward: nextOdometer, dt: dt, blend: blend)
        minuteOnesSpeed += (abs(nextOdometer.minuteOnes - previousOdometer.minuteOnes) / dt - minuteOnesSpeed) * blend

        if abs(x - targetMinutes) < 0.0004 && abs(v) < 0.004 {
            smoothedMinutes = targetMinutes
            velocity = 0
            if minuteOnesSpeed < 0.2 { minuteOnesSpeed = 0 }
            let finalOdometer = DurationOdometer(minutes: targetMinutes)
            if lagged.isSettled(finalOdometer) { lagged.snap(to: finalOdometer) }
            if minuteOnesSpeed == 0 && lagged.isSettled(finalOdometer) {
                lastTick = nil
            }
        } else {
            smoothedMinutes = x
            velocity = v
        }
    }
}

/// 高位列的跟随状态：位置落后目标一小段，进位时显示完整的一格滚动。
private struct LaggedColumns {
    private static let omega = 22.0
    /// 高位列一次进位只滚一格，转速（格/秒）远低于个位列，放大后才能达到同等拖影强度。
    private static let speedBoost = 5.0

    var hourTens: Double
    var hourOnes: Double
    var minuteTens: Double
    private var velocities = [0.0, 0.0, 0.0]
    private(set) var hourTensSpeed = 0.0
    private(set) var hourOnesSpeed = 0.0
    private(set) var minuteTensSpeed = 0.0

    init(_ odometer: DurationOdometer) {
        hourTens = odometer.hourTens
        hourOnes = odometer.hourOnes
        minuteTens = odometer.minuteTens
    }

    mutating func step(toward target: DurationOdometer, dt: Double, blend: Double) {
        let goals = [target.hourTens, target.hourOnes, target.minuteTens]
        var positions = [hourTens, hourOnes, minuteTens]
        var speeds = [hourTensSpeed, hourOnesSpeed, minuteTensSpeed]
        let substeps = 4
        let h = dt / Double(substeps)
        for i in 0..<3 {
            let before = positions[i]
            var x = before
            var v = velocities[i]
            for _ in 0..<substeps {
                let accel = Self.omega * Self.omega * (goals[i] - x) - 2 * Self.omega * v
                v += accel * h
                x += v * h
            }
            positions[i] = x
            velocities[i] = v
            // 接近目标整格时提前收掉拖影速度，避免高位数字已经落稳后拖影/模糊才延迟消失。
            let landingEnvelope = min(1.0, max(0.0, (abs(goals[i] - x) - 0.04) / 0.22))
            let raw = abs(x - before) / dt * Self.speedBoost * landingEnvelope
            let speedBlend = raw < speeds[i] ? (1.0 - exp(-dt / 0.018)) : blend
            speeds[i] += (raw - speeds[i]) * speedBlend
        }
        hourTens = positions[0]; hourOnes = positions[1]; minuteTens = positions[2]
        hourTensSpeed = speeds[0]; hourOnesSpeed = speeds[1]; minuteTensSpeed = speeds[2]
    }

    func isSettled(_ target: DurationOdometer) -> Bool {
        abs(hourTens - target.hourTens) < 0.004 && abs(hourOnes - target.hourOnes) < 0.004
            && abs(minuteTens - target.minuteTens) < 0.004
            && velocities.allSatisfy { abs($0) < 0.02 }
            && hourTensSpeed < 0.2 && hourOnesSpeed < 0.2 && minuteTensSpeed < 0.2
    }

    mutating func snap(to target: DurationOdometer) {
        self = LaggedColumns(target)
    }
}

private extension DurationOdometer {
    init(hourTens: Double, hourTensExpansion: Double, hourOnes: Double, minuteTens: Double, minuteOnes: Double) {
        self.hourTens = hourTens
        self.hourTensExpansion = hourTensExpansion
        self.hourOnes = hourOnes
        self.minuteTens = minuteTens
        self.minuteOnes = minuteOnes
    }

    func replacingHigherColumns(with lagged: LaggedColumns) -> DurationOdometer {
        DurationOdometer(
            hourTens: lagged.hourTens,
            hourTensExpansion: hourTensExpansion,
            hourOnes: lagged.hourOnes,
            minuteTens: lagged.minuteTens,
            minuteOnes: minuteOnes
        )
    }
}

private struct OdometerDigitWheel: View {
    let position: Double
    let radix: Int
    let speed: Double
    let font: Font
    var hidesZero = false

    /// 拖影半径（pt）：静止为 0，快滚时把单列拉成纵向光带。
    private var trail: Double {
        DurationOdometer.trailRadius(for: speed)
    }

    var body: some View {
        // 以隐藏的等宽数字 "8" 锁定单列宽度与基线，任意数字滚动都不改变外框尺寸。
        Text("8")
            .font(font)
            .fixedSize()
            .hidden()
            .accessibilityHidden(true)
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    let step = size.height * 0.68
                    let bleed: CGFloat = 8
                    let base = Int(position.rounded())
                    let progress = min(1, trail / 10)
                    // 保持 5 层节点常驻（静止时副本格透明度为 0），避免结构增删引发上下边缘瞬闪。
                    ZStack {
                        ForEach([-2, -1, 0, 1, 2], id: \.self) { layer in
                            digitColumn(step: step, base: base)
                                .offset(y: CGFloat(layer) * trail * 0.8)
                                .opacity(Self.layerOpacity(layer, progress: progress))
                        }
                    }
                    .frame(width: size.width, height: size.height + bleed * 2)
                    // 拖影的缝靠一点模糊抹平；静止时不画。
                    .blur(radius: min(7, trail * 0.7))
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.18),
                                .init(color: .black, location: 0.82),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .position(x: size.width / 2, y: size.height / 2)
                }
            }
    }

    /// 单列此刻可见的数字：中间一格最亮，上下邻格随距离变淡并带滚筒透视。
    private func digitColumn(step: CGFloat, base: Int) -> some View {
        ZStack {
            ForEach((base - 1)...(base + 1), id: \.self) { index in
                let delta = Double(index) - position
                let digit = DurationOdometer.digit(for: index, radix: radix)
                let visible = abs(delta) < 0.995 && !(hidesZero && digit == 0)
                let normalized = min(1.0, abs(delta) / 0.995)
                Text("\(digit)")
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .scaleEffect(x: 1.0 - 0.08 * normalized * normalized, y: max(0.52, cos(normalized * 1.02)))
                    .opacity(visible ? (1 - pow(normalized, 2.0)) : 0)
                    .offset(y: CGFloat(delta) * step)
            }
        }
    }

    /// 越滚越淡：核心格从 1 降到 0.28，副本格随拖影进度从 0 平滑淡入淡出，停滚时不突兀消失。
    private static func layerOpacity(_ layer: Int, progress: Double) -> Double {
        let sideFade = min(1, max(0, progress) / 0.18)
        switch abs(layer) {
        case 0: return 1 - 0.72 * progress
        case 1: return 0.30 * (0.6 + 0.4 * progress) * sideFade
        default: return 0.14 * (0.6 + 0.4 * progress) * sideFade
        }
    }
}

private struct CollapsibleDigitSlotLayout: Layout {
    var progress: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let full = subview.sizeThatFits(.unspecified)
        return CGSize(width: full.width * progress, height: full.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let full = subview.sizeThatFits(.unspecified)
        subview.place(
            at: CGPoint(x: bounds.maxX - full.width, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(full)
        )
    }

    func explicitAlignment(
        of guide: VerticalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGFloat? {
        guard let subview = subviews.first else { return nil }
        let full = subview.sizeThatFits(.unspecified)
        let dimensions = subview.dimensions(in: ProposedViewSize(full))
        guard let value = dimensions[explicit: guide] else { return nil }
        return bounds.minY + value
    }
}
