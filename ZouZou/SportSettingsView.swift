import SwiftUI

/// 选点与绕圈共用的运动设置；「好」由调用方决定去路线页还是直接导航。
struct SportSettingsView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    let close: () -> Void
    /// 参数是「开始」按钮的屏幕坐标（全局），波浪过场从这里起卷（追加六）。
    let confirm: (CGRect?) -> Void
    var buttonDriver = LiquidGlassButtonDriver()
    var sweepCoordinator: LiquidGlassSweepCoordinator? = nil
    /// 标题行右侧 44×44 的空位：小屏放不下浮在地图上的「回到原位」时，按钮落到这里。
    var headerAccessory: AnyView? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var liveMinutes: Int?
    @State private var appearedAt = Date.distantPast
    @State private var panelWidth: CGFloat = 0
    @State private var confirmSource: CGRect?

    private var horizontalInset: CGFloat { panelWidth > 0 && panelWidth <= 320 ? 16 : 20 }

    private var displayedMinutes: Int { liveMinutes ?? model.settingsDuration }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 12) {
                    sports
                    durationControl
                }
                .padding(.horizontal, horizontalInset)
                .padding(.top, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            confirmButton
                .background(Color(uiColor: .systemBackground))
        }
        .background(Color(uiColor: .systemBackground))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .onAppear { appearedAt = .now }
    }

    private var header: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button {
                    close()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .liquidGlassSweepCancelSource(sweepCoordinator, id: LiquidGlassSweepID.settingsBackCancel)
                .accessibilityLabel("返回首页")
                Text("运动设置")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                if let headerAccessory {
                    headerAccessory
                } else {
                    Color.clear.frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            Text(model.settingsSubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 8)
    }

    private var confirmButton: some View {
        Button(action: confirmDurationSettings) {
            Text(buttonDriver.state.title)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.blue)
        .disabled(!model.canConfirmSettings)
        .liquidGlassSweepSource(sweepCoordinator, id: LiquidGlassSweepID.settingsStart)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { confirmSource = $0 }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .accessibilityHint(confirmHint)
    }

    private var confirmHint: LocalizedStringKey {
        if model.origin == nil { return "正在找你的位置" }
        if model.settingsFloor == .loading { return "正在算最短时间" }
        guard model.canConfirmSettings else { return "正在找你的位置" }
        return "按这些设置找路线"
    }

    private func confirmDurationSettings() {
        // Ignore a double tap from the previous panel.
        guard Date.now.timeIntervalSince(appearedAt) > 0.4 else { return }
        confirm(confirmSource)
    }

    /// 散步 / 跑步 / 骑行：系统分段控制器，等宽一行。最大字号下不另做回退形态，接受截断（1.3 有意收窄）。
    private var sports: some View {
        Picker("运动方式", selection: Binding(
            get: { model.activity },
            set: { model.chooseActivity($0) }
        )) {
            ForEach(Activity.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// 上方大数字，下方弧形刻度尺（参考 @rohitcreates_ 的「Select weight」），只能拖动调整。
    private var durationControl: some View {
        VStack(spacing: 8) {
            durationReadout
                .padding(.top, 20)
            DurationArcRuler(
                minutes: model.settingsDuration,
                minimum: model.settingsMinimum,
                // 最短时间超过 12 小时时刻度尺锁定在最短时间上，刻度仍要画到那里。
                maximum: max(TargetDuration.maximum, model.settingsMinimum),
                isEnabled: model.canAdjustDuration,
                onPreview: { liveMinutes = $0 },
                onCommit: { model.chooseDuration($0) }
            )
            .frame(height: DurationArcRuler.height)
            .padding(.horizontal, -horizontalInset)
            .opacity(model.canAdjustDuration ? 1 : 0.4)
            .animation(.easeOut(duration: 0.2), value: model.canAdjustDuration)
            HStack(spacing: 6) {
                if model.settingsFloor == .loading {
                    ProgressView().controlSize(.small)
                }
                Text(model.durationRangeText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
    }

    private var durationReadout: some View {
        let accessible = typeSize.isAccessibilitySize
        let numberFont = (accessible ? Font.largeTitle.bold() : .system(size: 52, weight: .bold)).monospacedDigit()
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            ForEach(Array(TargetDuration.parts(displayedMinutes).enumerated()), id: \.offset) { _, part in
                Text("\(part.value)")
                    .font(numberFont)
                    .contentTransition(.numericText(value: Double(part.value)))
                Text(part.unit)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(minHeight: 62)
        .accessibilityHidden(true)
    }
}

/// 弧形时长刻度尺：指针固定在顶部中央，左右拖动让刻度在指针下转动；松手带惯性并吸附到整分钟。
/// 每 1 分钟一格，每 5 分钟中长刻度，每 10 分钟长刻度并标数字，整点标「1 小时」等。
private struct DurationArcRuler: View {
    let minutes: Int
    let minimum: Int
    let maximum: Int
    let isEnabled: Bool
    let onPreview: (Int?) -> Void
    let onCommit: (Int) -> Void

    static let height: CGFloat = 112
    /// 每分钟沿弧的间距（pt）。
    private static let spacing: Double = 9
    /// 指针露在弧上方的高度。
    private static let topInset: CGFloat = 14
    /// 越界时橡皮筋最多拉出的分钟数。
    private static let rubberLimit: Double = 10
    /// 松手后的减速：与 UIScrollView 的 normal 一致，每毫秒保留 0.998。
    private static let deceleration = 0.998

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    /// 拖动、惯性或过渡动画期间的实时值；为 nil 时跟随 `minutes`。
    @State private var live: Double?
    @State private var dragStart: Double?
    /// 这次触摸真的改动了时长（拖动过，或按停了惯性）：只有这时才记住新值。
    @State private var interacted = false
    @State private var motion: Task<Void, Never>?
    @State private var tickCount = 0
    @State private var edgeCount = 0
    /// 自己提交的值：模型随后更新 `minutes` 时不再做过渡动画。
    @State private var committed: Int?

    private var shown: Double { live ?? Double(minutes) }
    private var lower: Double { Double(minimum) }
    private var upper: Double { Double(max(minimum, maximum)) }

    var body: some View {
        ZStack(alignment: .top) {
            ticks
                .mask {
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                        startPoint: .leading, endPoint: .trailing
                    )
                }
            Capsule()
                .fill(Color.accentColor)
                .frame(width: 4, height: 34)
                .padding(.top, Self.topInset - 10)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .highPriorityGesture(drag, including: isEnabled ? .all : .none)
        .sensoryFeedback(.selection, trigger: tickCount)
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
            tween(from: Double(old), to: Double(new)) { live = nil }
        }
        .onDisappear { stopMotion() }
        .accessibilityElement()
        .accessibilityLabel("期望总耗时")
        .accessibilityValue(TargetDuration.label(Int(shown.rounded())))
        .accessibilityAdjustableAction { direction in adjust(direction) }
        .accessibilityIdentifier("duration-ruler")
    }

    // MARK: - 绘制

    private var ticks: some View {
        Canvas { context, size in
            let radius = max(Double(size.width) * 1.15, 360)
            let center = CGPoint(x: size.width / 2, y: Self.topInset + radius)
            let anglePerMinute = Self.spacing / radius
            let halfAngle = asin(min(1, (Double(size.width) / 2 + 24) / radius))
            let halfSpan = halfAngle / anglePerMinute
            let value = shown
            let first = max(minimum, Int((value - halfSpan).rounded(.down)))
            let last = min(Int(upper), Int((value + halfSpan).rounded(.up)))
            guard first <= last else { return }
            var major = Path()
            var middle = Path()
            var minor = Path()
            for minute in first...last {
                let angle = (Double(minute) - value) * anglePerMinute
                let length: Double = minute.isMultiple(of: 10) ? 20 : minute.isMultiple(of: 5) ? 13 : 8
                let outer = Self.point(center: center, radius: radius, angle: angle)
                let inner = Self.point(center: center, radius: radius - length, angle: angle)
                if minute.isMultiple(of: 10) {
                    major.move(to: outer); major.addLine(to: inner)
                    let label = minute.isMultiple(of: 60) ? "\(minute / 60) 小时" : "\(minute)"
                    let text = context.resolve(
                        Text(label)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                    )
                    let anchor = Self.point(center: center, radius: radius - 34, angle: angle)
                    context.drawLayer { layer in
                        layer.translateBy(x: anchor.x, y: anchor.y)
                        layer.rotate(by: .radians(angle))
                        layer.draw(text, at: .zero)
                    }
                } else if minute.isMultiple(of: 5) {
                    middle.move(to: outer); middle.addLine(to: inner)
                } else {
                    minor.move(to: outer); minor.addLine(to: inner)
                }
            }
            context.stroke(major, with: .color(Color(uiColor: .label).opacity(0.75)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.stroke(middle, with: .color(Color(uiColor: .secondaryLabel)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            context.stroke(minor, with: .color(Color(uiColor: .tertiaryLabel)),
                           style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
        .accessibilityHidden(true)
    }

    private static func point(center: CGPoint, radius: Double, angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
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
                // 向左拖，刻度左移，时长变大。
                update(to: rubberBanded(start - value.translation.width / Self.spacing), haptics: true)
            }
            .onEnded { value in
                guard let start = dragStart else { return }
                dragStart = nil
                let current = rubberBanded(start - value.translation.width / Self.spacing)
                update(to: current, haptics: true)
                guard interacted else {
                    clear()
                    return
                }
                coast(from: current, velocity: -value.velocity.width / Self.spacing)
            }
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
            } else if inRange(value), Int(previous.rounded()) != Int(value.rounded()) {
                tickCount += 1
            }
        }
        onPreview(Int(min(upper, max(lower, value)).rounded()))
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
                try? await Task.sleep(for: .milliseconds(16))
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
        tween(from: value, to: Double(target), then: commit)
    }

    /// 0.25 秒缓出过渡；期间不给触觉反馈。
    private func tween(from start: Double, to end: Double, then completion: @escaping () -> Void) {
        stopMotion()
        live = start
        motion = Task { @MainActor in
            let duration = 0.25
            let began = ContinuousClock.now
            while true {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                let t = min(1, ((ContinuousClock.now - began) / .seconds(1)) / duration)
                let eased = 1 - pow(1 - t, 3)
                live = start + (end - start) * eased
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
        tickCount += 1
        committed = next
        onCommit(next)
        clear()
    }
}
