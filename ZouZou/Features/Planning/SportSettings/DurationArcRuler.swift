import SwiftUI

/// 弧形时长刻度尺：指针固定在顶部中央，左右拖动让刻度在指针下转动；松手带惯性并吸附到整分钟。
/// 每 1 分钟一格，每 5 分钟中长刻度，每 10 分钟长刻度并标数字：每小时内循环标 10–50，整点标 1h、2h 等。
struct DurationArcRuler: View {
    let minutes: Int
    let minimum: Int
    let maximum: Int
    let isEnabled: Bool
    let onPreview: (Double?) -> Void
    let onCommit: (Int) -> Void

    static let height: CGFloat = 112
    /// 每分钟沿弧的间距（pt）。
    private static let spacing: Double = 9
    /// 基准弧顶点距容器顶部的内边距（留出波峰向外隆起与指针露出的空间）。
    private static let topInset: CGFloat = 22
    /// 越界时橡皮筋最多拉出的分钟数。
    private static let rubberLimit: Double = 10
    /// 松手后每毫秒保留的速度比例，让轻拨易于停在相邻几格。
    private static let deceleration = 0.996

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    /// 拖动、惯性或过渡动画期间的实时值；为 nil 时跟随 `minutes`。
    @State private var live: Double?
    @State private var dragStart: Double?
    /// 这次触摸真的改动了时长（拖动过，或按停了惯性）：只有这时才记住新值。
    @State private var interacted = false
    @State private var isCoasting = false
    @State private var waveEnergy: Double = 0
    @State private var waveVelocity: Double = 0
    @State private var waveLastTick: Date?
    @State private var motion: Task<Void, Never>?
    @State private var minorTickCount = 0
    @State private var majorTickCount = 0
    @State private var edgeCount = 0
    /// 自己提交的值：模型随后更新 `minutes` 时不再做过渡动画。
    @State private var committed: Int?

    private var shown: Double { live ?? Double(minutes) }
    private var lower: Double { Double(minimum) }
    private var upper: Double { Double(max(minimum, maximum)) }
    private var targetWaveEnergy: Double {
        (!reduceMotion && (touching || dragStart != nil || isCoasting)) ? 1 : 0
    }
    private var isWaveSettled: Bool {
        abs(waveEnergy - targetWaveEnergy) < 0.004 && abs(waveVelocity) < 0.02
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || isWaveSettled)) { timeline in
            let activeWave = reduceMotion ? 0 : waveEnergy
            ZStack(alignment: .top) {
                ArcTicksCanvas(
                    value: shown,
                    minimum: minimum,
                    upper: upper,
                    topInset: Double(Self.topInset),
                    spacing: Self.spacing,
                    waveEnergy: activeWave,
                    reduceMotion: reduceMotion
                )
                .mask {
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                        startPoint: .leading, endPoint: .trailing
                    )
                }
                // 指针内端与刻度内弧齐平，仅向外侧高出刻度，按住/滑动时也只向外伸长。
                let pointerHeight = 32 + CGFloat(activeWave) * 2
                let pointerBottom = Self.topInset + CGFloat(DurationArcTickStyle.innerArcDepth) + 0.9
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3.5, height: pointerHeight)
                    .padding(.top, pointerBottom - pointerHeight)
                    .allowsHitTesting(false)
            }
            .onChange(of: timeline.date) { _, now in
                stepWave(at: now)
            }
        }
        // 临时调试背景：便于查看横向滚轮可交互区域
        .background(Color.red.opacity(0.25))
        .contentShape(Rectangle())
        .highPriorityGesture(drag, including: isEnabled ? .all : .none)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.75), trigger: minorTickCount)
        .sensoryFeedback(.impact(weight: .medium, intensity: 1.0), trigger: majorTickCount)
        .sensoryFeedback(.impact(weight: .heavy), trigger: edgeCount)
        .onChange(of: touching) { _, isTouching in
            // GestureState 在拖动被系统手势或视图变化取消时也会复位：就地吸附。
            if !isTouching, dragStart != nil {
                dragStart = nil
                settle(at: shown)
            }
        }
        .onChange(of: minutes) { old, new in
            if new == committed {
                committed = nil
                return
            }
            // 外部变化（最短时间回来后抬高下限）：不在交互中时以动画移过去，不触发反馈也不记住。
            guard dragStart == nil, motion == nil, !reduceMotion else { return }
            tween(from: Double(old), to: Double(new), preview: false) { live = nil }
        }
        .onDisappear { stopMotion() }
        .accessibilityElement()
        .accessibilityLabel("期望总耗时")
        .accessibilityValue(TargetDuration.label(Int(shown.rounded())))
        .accessibilityAdjustableAction { direction in adjust(direction) }
        .accessibilityIdentifier("duration-ruler")
    }

    // MARK: - 拖动

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if dragStart == nil {
                    // 按下即停住惯性；按停本身也算改动。
                    interacted = motion != nil
                    stopMotion()
                    dragStart = shown
                }
                guard let start = dragStart else { return }
                if abs(value.translation.width) >= 1 { interacted = true }
                update(to: draggedValue(from: start, gesture: value), haptics: true)
            }
            .onEnded { value in
                guard let start = dragStart else { return }
                dragStart = nil
                let current = draggedValue(from: start, gesture: value)
                update(to: current, haptics: true)
                guard interacted else {
                    clear()
                    return
                }
                coast(from: current, velocity: -value.velocity.width / Self.spacing)
            }
    }

    private func draggedValue(from start: Double, gesture: DragGesture.Value) -> Double {
        // 向左拖，刻度左移，时长变大。
        let translation = gesture.translation.width
        let raw = start - translation / Self.spacing
        guard translation != 0, (lower...upper).contains(raw) else { return rubberBanded(raw) }
        return Self.magnetizedValue(raw, velocity: gesture.velocity.width / Self.spacing)
    }

    /// 整分钟附近移动得慢，两格之间移动得快；快拖时逐渐恢复线性跟手。
    static func magnetizedValue(_ minute: Double, velocity: Double) -> Double {
        let strength = max(0, 1 - abs(velocity) / 12)
        let offset = minute - minute.rounded()
        return minute - sin(2 * .pi * offset) * 0.14 * strength
    }

    /// 越界部分按橡皮筋衰减，最多拉出 `rubberLimit` 分钟。
    private func rubberBanded(_ raw: Double) -> Double {
        func rubber(_ excess: Double) -> Double {
            (1 - 1 / (excess * 0.55 / Self.rubberLimit + 1)) * Self.rubberLimit
        }
        if raw < lower { return lower - rubber(lower - raw) }
        if raw > upper { return upper + rubber(raw - upper) }
        return raw
    }

    private func update(to value: Double, haptics: Bool) {
        let previous = shown
        live = value
        let inRange = { (v: Double) in v >= lower && v <= upper }
        if haptics {
            if inRange(previous), !inRange(value) {
                edgeCount += 1
            } else if inRange(value) {
                triggerTickFeedback(from: Int(previous.rounded()), to: Int(value.rounded()))
            }
        }
        onPreview(min(upper, max(lower, value)))
    }

    /// 区分 1 分钟与 10 分钟（整十）刻度的震动反馈；快速滑行单帧跨过多格时只要扫过整十也触发强震动。
    private func triggerTickFeedback(from previous: Int, to current: Int) {
        guard previous != current else { return }
        let crossed = current > previous ? (previous + 1)...current : current...(previous - 1)
        if crossed.contains(where: { $0.isMultiple(of: 10) }) {
            majorTickCount += 1
        } else {
            minorTickCount += 1
        }
    }

    /// 松手后的惯性：减速到停或碰到上下限，再吸附到整分钟。越界松手直接回弹。
    private func coast(from start: Double, velocity: Double) {
        stopMotion()
        guard start >= lower, start <= upper, abs(velocity) > 4 else {
            settle(at: start)
            return
        }
        isCoasting = true
        motion = Task { @MainActor in
            var value = start
            var speed = velocity
            var last = ContinuousClock.now
            while abs(speed) > 4 {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled else { return }
                let now = ContinuousClock.now
                let elapsed = (now - last) / .seconds(1)
                last = now
                speed *= pow(Self.deceleration, elapsed * 1000)
                value += speed * elapsed
                if value <= lower || value >= upper {
                    value = min(upper, max(lower, value))
                    update(to: value, haptics: false)
                    edgeCount += 1
                    break
                }
                update(to: value, haptics: true)
            }
            isCoasting = false
            motion = nil
            settle(at: value)
        }
    }

    /// 吸附到最近的整分钟并记住。
    private func settle(at value: Double) {
        let target = Int(min(upper, max(lower, value)).rounded())
        let commit = {
            if target != minutes { committed = target }
            onCommit(target)
            clear()
        }
        guard !reduceMotion, abs(Double(target) - value) > 0.01 else {
            commit()
            return
        }
        let duration = (lower...upper).contains(value) ? 0.16 : 0.25
        tween(from: value, to: Double(target), duration: duration, preview: true, then: commit)
    }

    /// 缓出过渡；期间不给触觉反馈。
    private func tween(from start: Double, to end: Double, duration: Double = 0.25, preview: Bool, then completion: @escaping () -> Void) {
        stopMotion()
        live = start
        motion = Task { @MainActor in
            let began = ContinuousClock.now
            while true {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled else { return }
                let t = min(1, ((ContinuousClock.now - began) / .seconds(1)) / duration)
                let eased = 1 - pow(1 - t, 3)
                let current = start + (end - start) * eased
                live = current
                if preview {
                    onPreview(min(upper, max(lower, current)))
                }
                if t >= 1 { break }
            }
            motion = nil
            completion()
        }
    }

    private func stopMotion() {
        motion?.cancel()
        motion = nil
        isCoasting = false
    }

    private func clear() {
        live = nil
        interacted = false
        onPreview(nil)
    }

    /// VoiceOver 上下轻扫：每次 ±5 分钟，受上下限约束。
    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        guard isEnabled else { return }
        stopMotion()
        let current = minutes
        let next: Int
        switch direction {
        case .increment: next = min(Int(upper), current + 5)
        case .decrement: next = max(minimum, current - 5)
        @unknown default: return
        }
        guard next != current else { return }
        triggerTickFeedback(from: current, to: next)
        committed = next
        onCommit(next)
        clear()
    }

    private func stepWave(at now: Date) {
        let target = targetWaveEnergy
        let rawDt = waveLastTick.map { now.timeIntervalSince($0) } ?? (1.0 / 60.0)
        let dt = min(max(rawDt, 1.0 / 240.0), 1.0 / 25.0)
        waveLastTick = now

        let omega = 24.0
        let damping = 0.82
        var x = waveEnergy
        var v = waveVelocity
        let accel = omega * omega * (target - x) - 2.0 * damping * omega * v
        v += accel * dt
        x += v * dt

        if abs(x - target) < 0.004 && abs(v) < 0.02 {
            waveEnergy = target
            waveVelocity = 0
            waveLastTick = nil
        } else {
            waveEnergy = min(1.2, max(0, x))
            waveVelocity = v
        }
    }
}

// MARK: - 弧形刻度波峰解算与绘制

/// 单根刻度在距离中心指针 `delta` 分钟处的几何与明暗形态：靠近指针呈高斯波峰向外隆起，已选侧（左）比未选侧（右）更亮。
struct DurationArcTickStyle: Equatable {
    /// 所有刻度共享的内弧深度（相对基准弧向内偏移，pt）：整条刻度尺沿内端齐平。
    static let innerArcDepth: Double = 14.0

    /// 刻度外端相对基准弧半径向外延伸的高度（pt）。
    let outerLift: Double
    /// 刻度内端相对基准弧半径向内延伸的深度（pt）；所有层级统一为 `innerArcDepth`。
    let innerDepth: Double
    /// 刻度线宽（pt）。
    let lineWidth: Double
    /// 刻度基于 `.label` 的不透明度（0...1）。
    let opacity: Double
    /// 整十刻度数字标签基于 `.label` 的不透明度（0...1）。
    let labelOpacity: Double

    /// 整十刻度的显示文案：整点标 `1h`、`2h`…，其余按当前小时内分钟数循环标 `10`–`50`。
    static func label(for minute: Int) -> String {
        if minute > 0, minute.isMultiple(of: 60) {
            return "\(minute / 60)h"
        }
        return "\(minute % 60)"
    }

    static func resolve(minute: Int, delta: Double, waveEnergy: Double, reduceMotion: Bool) -> DurationArcTickStyle {
        let isMajor = minute.isMultiple(of: 10)
        let isMiddle = !isMajor && minute.isMultiple(of: 5)

        let clampedEnergy = reduceMotion ? 0 : min(1, max(0, waveEnergy))
        let sigma = 3.8 + 0.7 * clampedEnergy
        let bell = exp(-0.5 * (delta * delta) / (sigma * sigma))
        let peakLift = reduceMotion ? 8.0 : (8.5 + 4.5 * clampedEnergy)

        // 内端统一落在同一条内弧（innerArcDepth）上，1/5/10 分钟层级与中心波峰全部向外侧生长。
        let baseLength = isMajor ? 15.5 : (isMiddle ? 11.0 : 7.0)
        let outerLift = (baseLength - innerArcDepth) + bell * peakLift
        let innerDepth = innerArcDepth

        let baseWidth = isMajor ? 1.9 : (isMiddle ? 1.45 : 1.05)
        let lineWidth = baseWidth + bell * 0.35

        // 指针左侧（delta < 0，已选区间）整体提亮，跨指针 [-0.5, 0.5] 平滑过渡，中心波峰处额外高光。
        let selectedSide = min(1.0, max(0.0, 0.5 - delta))
        let unselectedAlpha = isMajor ? 0.44 : (isMiddle ? 0.28 : 0.17)
        let selectedAlpha = isMajor ? 0.74 : (isMiddle ? 0.54 : 0.38)
        let baseAlpha = unselectedAlpha + (selectedAlpha - unselectedAlpha) * selectedSide
        let crestBoost = bell * (0.36 + 0.12 * clampedEnergy)
        let opacity = min(0.96, baseAlpha + crestBoost)

        let labelOpacity = min(0.95, 0.44 + 0.22 * selectedSide + bell * 0.30)

        return DurationArcTickStyle(
            outerLift: outerLift,
            innerDepth: innerDepth,
            lineWidth: lineWidth,
            opacity: opacity,
            labelOpacity: labelOpacity
        )
    }
}

private struct ArcTicksCanvas: View {
    let value: Double
    let minimum: Int
    let upper: Double
    let topInset: Double
    let spacing: Double
    let waveEnergy: Double
    let reduceMotion: Bool

    var body: some View {
        Canvas { context, size in
            let radius = max(Double(size.width) * 1.15, 360)
            let center = CGPoint(x: Double(size.width) / 2, y: topInset + radius)
            let anglePerMinute = spacing / radius
            let halfAngle = asin(min(1, (Double(size.width) / 2 + 24) / radius))
            let halfSpan = halfAngle / anglePerMinute
            let first = max(minimum, Int((value - halfSpan).rounded(.down)))
            let last = min(Int(upper), Int((value + halfSpan).rounded(.up)))
            guard first <= last else { return }

            let ink = Color(uiColor: .label)
            for minute in first...last {
                let delta = Double(minute) - value
                let angle = delta * anglePerMinute
                let style = DurationArcTickStyle.resolve(
                    minute: minute,
                    delta: delta,
                    waveEnergy: waveEnergy,
                    reduceMotion: reduceMotion
                )
                let outer = Self.point(center: center, radius: radius + style.outerLift, angle: angle)
                let inner = Self.point(center: center, radius: radius - style.innerDepth, angle: angle)
                var tick = Path()
                tick.move(to: outer)
                tick.addLine(to: inner)
                context.stroke(
                    tick,
                    with: .color(ink.opacity(style.opacity)),
                    style: StrokeStyle(lineWidth: style.lineWidth, lineCap: .round)
                )

                if minute.isMultiple(of: 10) {
                    let label = DurationArcTickStyle.label(for: minute)
                    let text = context.resolve(
                        Text(label)
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(ink.opacity(style.labelOpacity))
                    )
                    let anchor = Self.point(center: center, radius: radius - 28, angle: angle)
                    context.drawLayer { layer in
                        layer.translateBy(x: anchor.x, y: anchor.y)
                        layer.rotate(by: .radians(angle))
                        layer.draw(text, at: .zero)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private static func point(center: CGPoint, radius: Double, angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
    }
}
