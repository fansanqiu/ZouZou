import SwiftUI

/// 选点与绕圈共用的运动设置；「好」由调用方决定去路线页还是直接导航。
/// 版面与「设置」sheet 一致：不铺底色，露出 sheet 自带的玻璃；左上角只有关闭。
struct SportSettingsView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    let close: () -> Void
    /// 参数是「开始」按钮的屏幕坐标（全局），波浪过场从这里起卷（追加六）。
    let confirm: (CGRect?) -> Void
    var sweepCoordinator: LiquidGlassSweepCoordinator? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var liveMinutes: Double?
    @State private var appearedAt = Date.distantPast
    @State private var panelWidth: CGFloat = 0
    @State private var confirmSource: CGRect?

    private var horizontalInset: CGFloat { panelWidth > 0 && panelWidth <= 320 ? 16 : 20 }

    private var targetMinutes: Double { liveMinutes ?? Double(model.settingsDuration) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 8) {
                    sports
                    durationControl
                }
                .padding(.horizontal, horizontalInset)
                .padding(.top, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            confirmButton
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .onAppear { appearedAt = .now }
    }

    /// 与「设置」sheet 一致：左上角只有关闭，标题居中，没有状态小字时不留空行。
    private var header: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button(role: .close) {
                    close()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .liquidGlassSweepCancelSource(sweepCoordinator, id: LiquidGlassSweepID.settingsBackCancel)
                .accessibilityLabel("关闭运动设置")
                Text("运动设置")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                Color.clear.frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            if let status = model.settingsSubtitle {
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 8)
    }

    private var confirmButton: some View {
        // 系统 primary 按钮：与其它页的主操作同一个样式，过场仍从这颗按钮起卷。
        Button(action: confirmDurationSettings) {
            Text("开始")
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!model.canConfirmSettings)
        .liquidGlassSweepSource(sweepCoordinator, id: LiquidGlassSweepID.settingsStart)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { confirmSource = $0 }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 12)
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
        VStack(spacing: 4) {
            durationReadout
                .padding(.top, 8)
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
            if let rangeText = model.durationRangeText {
                HStack(spacing: 6) {
                    if model.settingsFloor == .loading {
                        ProgressView().controlSize(.small)
                    }
                    Text(rangeText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var durationReadout: some View {
        let accessible = typeSize.isAccessibilitySize
        let numberFont = (accessible ? Font.largeTitle.bold() : .system(size: 52, weight: .bold)).monospacedDigit()
        return DurationOdometerView(targetMinutes: targetMinutes, numberFont: numberFont)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(minHeight: 62)
            .accessibilityHidden(true)
    }
}

// MARK: - 里程表式时长滚轮读数（*小时**分钟）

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
    @State private var smoothedMinutes: Double
    @State private var velocity: Double = 0
    @State private var hourTensSpeed: Double = 0
    @State private var hourOnesSpeed: Double = 0
    @State private var minuteTensSpeed: Double = 0
    @State private var minuteOnesSpeed: Double = 0
    @State private var lastTick: Date?

    init(targetMinutes: Double, numberFont: Font) {
        self.targetMinutes = targetMinutes
        self.numberFont = numberFont
        self._smoothedMinutes = State(initialValue: targetMinutes)
    }

    private var isSettled: Bool {
        abs(smoothedMinutes - targetMinutes) < 0.0004
            && abs(velocity) < 0.004
            && hourTensSpeed < 0.2
            && hourOnesSpeed < 0.2
            && minuteTensSpeed < 0.2
            && minuteOnesSpeed < 0.2
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || isSettled)) { timeline in
            let activeMinutes = reduceMotion ? targetMinutes.rounded() : smoothedMinutes
            let odometer = DurationOdometer(minutes: activeMinutes)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    CollapsibleDigitSlotLayout(progress: odometer.hourTensExpansion) {
                        OdometerDigitWheel(
                            position: odometer.hourTens,
                            radix: 10,
                            speed: reduceMotion ? 0 : hourTensSpeed,
                            font: numberFont,
                            hidesZero: true
                        )
                        .opacity(odometer.hourTensExpansion)
                    }
                    OdometerDigitWheel(
                        position: odometer.hourOnes,
                        radix: 10,
                        speed: reduceMotion ? 0 : hourOnesSpeed,
                        font: numberFont
                    )
                }
                unitText("小时")
                    .padding(.trailing, 5)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    OdometerDigitWheel(
                        position: odometer.minuteTens,
                        radix: 6,
                        speed: reduceMotion ? 0 : minuteTensSpeed,
                        font: numberFont
                    )
                    OdometerDigitWheel(
                        position: odometer.minuteOnes,
                        radix: 10,
                        speed: reduceMotion ? 0 : minuteOnesSpeed,
                        font: numberFont
                    )
                }
                unitText("分钟")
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
    }

    private func resetSpeeds() {
        hourTensSpeed = 0
        hourOnesSpeed = 0
        minuteTensSpeed = 0
        minuteOnesSpeed = 0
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
        hourTensSpeed += (abs(nextOdometer.hourTens - previousOdometer.hourTens) / dt - hourTensSpeed) * blend
        hourOnesSpeed += (abs(nextOdometer.hourOnes - previousOdometer.hourOnes) / dt - hourOnesSpeed) * blend
        minuteTensSpeed += (abs(nextOdometer.minuteTens - previousOdometer.minuteTens) / dt - minuteTensSpeed) * blend
        minuteOnesSpeed += (abs(nextOdometer.minuteOnes - previousOdometer.minuteOnes) / dt - minuteOnesSpeed) * blend

        if abs(x - targetMinutes) < 0.0004 && abs(v) < 0.004 {
            smoothedMinutes = targetMinutes
            velocity = 0
            if hourTensSpeed < 0.2 { hourTensSpeed = 0 }
            if hourOnesSpeed < 0.2 { hourOnesSpeed = 0 }
            if minuteTensSpeed < 0.2 { minuteTensSpeed = 0 }
            if minuteOnesSpeed < 0.2 { minuteOnesSpeed = 0 }
            if hourTensSpeed == 0 && hourOnesSpeed == 0 && minuteTensSpeed == 0 && minuteOnesSpeed == 0 {
                lastTick = nil
            }
        } else {
            smoothedMinutes = x
            velocity = v
        }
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
            .hidden()
            .accessibilityHidden(true)
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    let step = size.height * 0.68
                    let bleed: CGFloat = 2
                    let base = Int(position.rounded())
                    // 滚动时上下各叠两层同字副本做纵向拖影；静止时只留清晰的一层。
                    let layers: [Int] = trail < 0.3 ? [0] : [-2, -1, 0, 1, 2]
                    let progress = min(1, trail / 10)
                    ZStack {
                        ForEach(layers, id: \.self) { layer in
                            digitColumn(step: step, base: base)
                                .offset(y: CGFloat(layer) * trail * 0.5)
                                .opacity(Self.layerOpacity(layer, progress: progress))
                        }
                    }
                    .frame(width: size.width, height: size.height + bleed * 2)
                    // 拖影的缝靠一点模糊抹平；静止时不画。
                    .blur(radius: min(1.5, trail * 0.15))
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
                if abs(delta) < 0.995 && !(hidesZero && digit == 0) {
                    let normalized = min(1.0, abs(delta) / 0.995)
                    Text("\(digit)")
                        .font(font)
                        .lineLimit(1)
                        .fixedSize()
                        .scaleEffect(x: 1.0 - 0.08 * normalized * normalized, y: max(0.52, cos(normalized * 1.02)))
                        .opacity(1 - pow(normalized, 2.0))
                        .offset(y: CGFloat(delta) * step)
                }
            }
        }
    }

    /// 越滚越淡：核心格从 1 降到 0.45，副本格保持低透明度，整列读作一条灰带。
    private static func layerOpacity(_ layer: Int, progress: Double) -> Double {
        switch abs(layer) {
        case 0: return 1 - 0.55 * progress
        case 1: return 0.24 * (0.6 + 0.4 * progress)
        default: return 0.10 * (0.6 + 0.4 * progress)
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
}
