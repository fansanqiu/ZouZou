import Foundation
import SwiftUI
import UIKit

/// 水平透镜时长刻度尺：指针固定在中央，左右拖动让刻度在指针下转动；松手带惯性并吸附到整分钟。
/// 每 1 分钟一格，每 5 分钟中长刻度，每 10 分钟长刻度并标数字：每小时内循环标 10–50，整点标 1h、2h 等。
struct DurationArcRuler: View {
    let minutes: Int
    let minimum: Int
    let maximum: Int
    let isEnabled: Bool
    let onPreview: (Double?) -> Void
    let onCommit: (Int) -> Void

    /// 滚动容器（辅助功能大字号）下使用的默认高度。
    static let height: CGFloat = 160
    /// 占满剩余高度时的最小保底高度（整组视觉内容总高约 68pt）。
    static let minHeight: CGFloat = 88
    /// 拖动映射间距（pt/分），匹配中心透镜放大后的视觉步幅以保持跟手。
    private static let spacing: Double = 11.5
    /// 越界时橡皮筋最多拉出的分钟数。
    private static let rubberLimit: Double = DurationRulerTickLayout.overscrollLimit
    /// 松手后每毫秒保留的速度比例，让轻拨易于停在相邻几格。
    private static let deceleration = 0.996

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appLanguage) private var language
    /// 拖动、惯性或过渡动画期间的实时值；为 nil 时跟随 `minutes`。
    @State private var live: Double?
    @State private var dragStart: Double?
    /// 这次触摸真的改动了时长（拖动过，或按停了惯性）：只有这时才记住新值。
    @State private var interacted = false
    @State private var motion: Task<Void, Never>?
    @State private var hapticThrottle = DurationRulerHapticThrottle()
    @State private var haptics = DurationRulerHapticPlayer()
    /// 自己提交的值：模型随后更新 `minutes` 时不再做过渡动画。
    @State private var committed: Int?

    private var shown: Double { live ?? Double(minutes) }
    private var lower: Double { Double(minimum) }
    private var upper: Double { Double(max(minimum, maximum)) }
    /// 指针所在位置显示的值：始终夹在上下限内，边界刻度停在指针下。
    private var displayed: Double { Self.displayedValue(shown, minimum: minimum, maximum: maximum) }
    /// 越界拖拽量（分钟）：正为超过上限、负为低于下限，只用于另一侧刻度的弹性拉伸。
    private var overscroll: Double { shown - displayed }

    /// 把显示值夹在上下限内；拖过边界时指针停在边界刻度上。
    static func displayedValue(_ shown: Double, minimum: Int, maximum: Int) -> Double {
        let lower = Double(minimum)
        let upper = Double(max(minimum, maximum))
        return min(upper, max(lower, shown))
    }

    var body: some View {
        ZStack {
            LinearLensTicksCanvas(
                value: displayed,
                overscroll: overscroll,
                minimum: minimum,
                upper: upper
            )
            .mask {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                            .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            // 深色高对比中性指针，上下两端均略微超出相邻刻度与基线，随整组刻度垂直居中。
            Capsule()
                .fill(Color(uiColor: .label))
                .frame(width: 3, height: 44)
                .offset(y: -12)
                .allowsHitTesting(false)
        }
        .overlay {
            // 使用 UIKit 独占拖动手势，阻止外层 Sheet 下拉回弹与 ScrollView 纵向抢占，避免横向拖拽时窗口大小抖动。
            RulerDragSurface(
                isEnabled: isEnabled,
                onTouchDown: handleTouchDown,
                onDragChanged: handleDragChanged,
                onDragEnded: handleDragEnded,
                onDragCancelled: handleDragCancelled
            )
        }
        .onAppear { haptics.prepare() }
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
        .accessibilityLabel(language.string("sport.target_duration", defaultValue: "期望总耗时", table: "Planning"))
        .accessibilityValue(TargetDuration.label(Int(displayed.rounded()), language: language))
        .accessibilityAdjustableAction { direction in adjust(direction) }
        .accessibilityIdentifier("duration-ruler")
    }

    // MARK: - 拖动

    private func handleTouchDown() {
        guard isEnabled else { return }
        haptics.prepare()
        if dragStart == nil {
            // 按下即停住惯性；按停本身也算改动。
            interacted = motion != nil
            stopMotion()
            dragStart = shown
        }
    }

    private func handleDragChanged(translationX: CGFloat, velocityX: CGFloat) {
        if dragStart == nil {
            interacted = motion != nil
            stopMotion()
            dragStart = shown
        }
        guard let start = dragStart else { return }
        if abs(translationX) >= 1 { interacted = true }
        update(
            to: draggedValue(from: start, translationX: translationX, velocityX: velocityX),
            haptics: true,
            speed: -Double(velocityX) / Self.spacing
        )
    }

    private func handleDragEnded(translationX: CGFloat, velocityX: CGFloat) {
        guard let start = dragStart else { return }
        dragStart = nil
        let current = draggedValue(from: start, translationX: translationX, velocityX: velocityX)
        update(to: current, haptics: true, speed: -Double(velocityX) / Self.spacing)
        guard interacted else {
            clear()
            return
        }
        coast(from: current, velocity: -velocityX / Self.spacing)
    }

    private func handleDragCancelled() {
        guard dragStart != nil else { return }
        dragStart = nil
        if interacted {
            settle(at: shown)
        } else {
            clear()
        }
    }

    private func draggedValue(from start: Double, translationX: CGFloat, velocityX: CGFloat) -> Double {
        // 向左拖，刻度左移，时长变大。
        let raw = start - translationX / Self.spacing
        guard translationX != 0, (lower...upper).contains(raw) else { return rubberBanded(raw) }
        return Self.magnetizedValue(raw, velocity: velocityX / Self.spacing)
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

    private func update(to value: Double, haptics: Bool, speed: Double = 0) {
        let previous = shown
        live = value
        let inRange = { (v: Double) in v >= lower && v <= upper }
        if haptics {
            if inRange(previous), !inRange(value) {
                fireHaptic(.boundary)
            } else if inRange(value) {
                triggerTickFeedback(from: Int(previous.rounded()), to: Int(value.rounded()), speed: speed)
            }
        }
        onPreview(min(upper, max(lower, value)))
    }

    /// 单帧跨过多格时按跨过的最高档位触发一次；普通刻度受最短间隔限制。
    private func triggerTickFeedback(from previous: Int, to current: Int, speed: Double) {
        guard let tier = DurationRulerHapticScore.highestTier(from: previous, to: current) else { return }
        fireHaptic(tier, speed: speed, throttled: true)
    }

    private func fireHaptic(_ tier: DurationRulerHapticTier, speed: Double = 0, throttled: Bool = false) {
        if throttled {
            hapticThrottle.minimumInterval = DurationRulerHapticScore.minimumTickInterval
            let now = ProcessInfo.processInfo.systemUptime
            guard hapticThrottle.admit(tier, at: now) else { return }
        }
        haptics.play(tier, speed: speed)
    }

    /// 松手后的惯性：减速到停或碰到上下限，再吸附到整分钟。越界松手直接回弹。
    private func coast(from start: Double, velocity: Double) {
        stopMotion()
        guard start >= lower, start <= upper, abs(velocity) > 4 else {
            settle(at: start)
            return
        }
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
                    fireHaptic(.boundary)
                    break
                }
                update(to: value, haptics: true, speed: speed)
            }
            motion = nil
            settle(at: value)
        }
    }

    /// 吸附到最近的整分钟并记住。
    private func settle(at value: Double) {
        let target = Int(min(upper, max(lower, value)).rounded())
        let snappedDistance = abs(Double(target) - value)
        let commit = {
            if target != minutes { committed = target }
            onCommit(target)
            clear()
        }
        guard !reduceMotion, snappedDistance > 0.01 else {
            commit()
            return
        }
        let duration = (lower...upper).contains(value) ? 0.16 : 0.25
        tween(from: value, to: Double(target), duration: duration, preview: true) {
            if snappedDistance > 0.05 {
                // 松手落位与单数档保持一致，不按最终落点区分档位。
                fireHaptic(.minute)
            }
            commit()
        }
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
        triggerTickFeedback(from: current, to: next, speed: 0)
        committed = next
        onCommit(next)
        clear()
    }
}

// MARK: - 水平直线 + 中心透镜式间距拉伸 + 对称降噪

/// 单根刻度视觉解算：左右完全对称，远离中心极轻极淡，靠近中心呈锐利聚焦山峰。
struct DurationLinearTickStyle: Equatable {
    let height: Double
    let lineWidth: Double
    let opacity: Double
    let labelOpacity: Double

    /// 整十刻度的显示文案：整点标 `1h`、`2h`…，其余按当前小时内分钟数循环标 `10`–`50`。
    static func label(for minute: Int, language: AppLanguage = .simplifiedChinese) -> String {
        if minute > 0, minute.isMultiple(of: 60) {
            return language.string("sport.ruler_hour", defaultValue: "\(minute / 60)h", table: "Planning")
        }
        return "\(minute % 60)"
    }

    static func resolve(minute: Int, delta: Double) -> DurationLinearTickStyle {
        let isMajor = minute.isMultiple(of: 10)
        let isMiddle = !isMajor && minute.isMultiple(of: 5)

        // 收束的中心聚焦钟形曲线（仅指针旁 2–4 格明显隆起，静止与拖动形态一致）。
        let sigma = 2.4
        let bell = exp(-0.5 * (delta * delta) / (sigma * sigma))

        let baseHeight = isMajor ? 22.0 : (isMiddle ? 13.5 : 8.5)
        let heightBoost = isMajor ? 18.0 : (isMiddle ? 21.0 : 23.0)
        let height = baseHeight + bell * heightBoost

        let baseWidth = isMajor ? 1.8 : (isMiddle ? 1.35 : 1.15)
        let lineWidth = baseWidth + bell * 0.65

        let baseAlpha = isMajor ? 0.36 : (isMiddle ? 0.22 : 0.13)
        let alphaBoost = isMajor ? 0.56 : 0.64
        let opacity = min(0.92, baseAlpha + bell * alphaBoost)

        // 下方标签对准中心时高亮深黑，移开后迅速退成浅灰。
        let labelBell = exp(-0.5 * (delta * delta) / (3.2 * 3.2))
        let labelOpacity = 0.22 + 0.74 * labelBell

        return DurationLinearTickStyle(
            height: height,
            lineWidth: lineWidth,
            opacity: opacity,
            labelOpacity: labelOpacity
        )
    }
}

/// 刻度水平布局：中心高斯透镜间距，以及越界时对另一侧剩余刻度的弹性拉伸。
enum DurationRulerTickLayout {
    /// 远离中心时的紧凑基础间距（pt/分）。
    static let baseSpacing: Double = 7.5
    /// 中心透镜处额外撑开的局部间距增量（中心处总间距约 16pt/分）。
    static let lensBoost: Double = 8.5
    /// 透镜水平影响半径（分钟）。
    static let lensSigma: Double = 2.6
    /// 越界拖拽量上限（分钟），与橡皮筋最大拉出量一致。
    static let overscrollLimit: Double = 10
    /// 越界达到上限时，远端每 1 分钟相对指针额外增加的间距（占基础间距的比例）。
    static let overscrollGain: Double = 0.6

    /// 中心高斯透镜积分：严格单调平滑，中心附近间距放大、两侧自然收紧。
    /// `overscroll` 为越界分钟数（正：超过上限；负：低于下限），只向另一侧剩余刻度施加拉伸：
    /// 边界刻度（delta == 0）留在指针下，离指针越远额外拉开的间距越多。
    static func xOffset(for delta: Double, overscroll: Double = 0) -> Double {
        let base = baseSpacing * delta
            + lensBoost * lensSigma * sqrt(.pi / 2.0) * erf(delta / (lensSigma * sqrt(2.0)))
        guard overscroll != 0, delta != 0 else { return base }
        let progress = min(1, abs(overscroll) / overscrollLimit)
        // 超过上限时剩余刻度都在左侧，向左拉；低于下限时都在右侧，向右拉。
        let outward: Double = overscroll > 0 ? -1 : 1
        let stretch = outward * baseSpacing * overscrollGain * progress * abs(delta)
        return base + stretch
    }
}

private struct LinearLensTicksCanvas: View {
    let value: Double
    let overscroll: Double
    let minimum: Int
    let upper: Double
    @Environment(\.appLanguage) private var language

    /// 刻度底线相对容器垂直中心的偏移（指针 + 刻度 + 标签视觉总高约 68pt，整体垂直居中）。
    private static let baselineOffsetFromCenter: Double = 7
    /// 下方水平正立标签相对刻度底线的垂直偏移。
    private static let labelOffsetFromBaseline: Double = 20

    var body: some View {
        let language = language
        Canvas { context, size in
            let centerX = Double(size.width) / 2
            let baselineY = Double(size.height) / 2 + Self.baselineOffsetFromCenter
            let labelY = baselineY + Self.labelOffsetFromBaseline
            let halfSpan = (Double(size.width) / 2 + 28) / DurationRulerTickLayout.baseSpacing
            let first = max(minimum, Int((value - halfSpan).rounded(.down)))
            let last = min(Int(upper), Int((value + halfSpan).rounded(.up)))
            guard first <= last else { return }

            let ink = Color(uiColor: .label)
            for minute in first...last {
                let delta = Double(minute) - value
                let x = centerX + DurationRulerTickLayout.xOffset(for: delta, overscroll: overscroll)
                guard x >= -24, x <= Double(size.width) + 24 else { continue }

                let style = DurationLinearTickStyle.resolve(minute: minute, delta: delta)
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: baselineY))
                tick.addLine(to: CGPoint(x: x, y: baselineY - style.height))
                context.stroke(
                    tick,
                    with: .color(ink.opacity(style.opacity)),
                    style: StrokeStyle(lineWidth: style.lineWidth, lineCap: .round)
                )

                if minute.isMultiple(of: 10) {
                    let label = DurationLinearTickStyle.label(for: minute, language: language)
                    let text = context.resolve(
                        Text(label)
                            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(ink.opacity(style.labelOpacity))
                    )
                    context.draw(text, at: CGPoint(x: x, y: labelY))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - UIKit 独占拖动热区（阻止 Sheet 下拉回弹与窗口抖动）

private struct RulerDragSurface: UIViewRepresentable {
    let isEnabled: Bool
    let onTouchDown: () -> Void
    let onDragChanged: (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void
    let onDragEnded: (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void
    let onDragCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onTouchDown: onTouchDown,
            onDragChanged: onDragChanged,
            onDragEnded: onDragEnded,
            onDragCancelled: onDragCancelled
        )
    }

    func makeUIView(context: Context) -> RulerDragUIView {
        let view = RulerDragUIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = false
        view.isUserInteractionEnabled = isEnabled
        view.coordinator = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: RulerDragUIView, context: Context) {
        uiView.isUserInteractionEnabled = isEnabled
        context.coordinator.onTouchDown = onTouchDown
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
        context.coordinator.onDragCancelled = onDragCancelled
        context.coordinator.pan.isEnabled = isEnabled
    }

    final class RulerDragUIView: UIView {
        weak var coordinator: Coordinator?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            coordinator?.onTouchDown()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            if let state = coordinator?.pan.state, state == .possible || state == .failed {
                coordinator?.onDragCancelled()
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            if let state = coordinator?.pan.state, state == .possible || state == .failed {
                coordinator?.onDragCancelled()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTouchDown: () -> Void
        var onDragChanged: (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void
        var onDragEnded: (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void
        var onDragCancelled: () -> Void
        lazy var pan: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            recognizer.maximumNumberOfTouches = 1
            recognizer.cancelsTouchesInView = true
            recognizer.delegate = self
            return recognizer
        }()

        init(
            onTouchDown: @escaping () -> Void,
            onDragChanged: @escaping (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void,
            onDragEnded: @escaping (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void,
            onDragCancelled: @escaping () -> Void
        ) {
            self.onTouchDown = onTouchDown
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
            self.onDragCancelled = onDragCancelled
        }

        func attach(to view: UIView) {
            view.addGestureRecognizer(pan)
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translationX = recognizer.translation(in: recognizer.view).x
            let velocityX = recognizer.velocity(in: recognizer.view).x
            switch recognizer.state {
            case .began, .changed:
                onDragChanged(translationX, velocityX)
            case .ended:
                onDragEnded(translationX, velocityX)
            case .cancelled, .failed:
                onDragCancelled()
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let ownView = gestureRecognizer.view,
                  let otherView = otherGestureRecognizer.view,
                  !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer) else {
                return false
            }
            // 在滚轮热区内，让所有挂在祖先视图上的手势（Sheet 拖拽回弹、ScrollView 纵向滚动）等待本手势失败后再响应。
            return ownView.isDescendant(of: otherView) && ownView !== otherView
        }
    }
}
