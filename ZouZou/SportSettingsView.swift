import SwiftUI

/// 运动设置（选完地点后弹出的半屏面板）：跑步/骑行、拖转盘定时长、点一个配速，点"好"进路线页。
/// 内容一屏放下不滚动；只有放不下（小屏、大字号）时才退回可滚动。
struct SportSettingsView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    /// 点 ✕：回到选点页。
    let close: () -> Void
    /// 点"好"：进路线页开始算路（定时往返由调用方直接进导航）。
    let confirm: () -> Void
    /// 拨转盘或按 −/＋ 期间为 true：可达圈呼吸暂停（v25 §4）。
    var onAdjustingChange: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 面板出现的时间：刚弹出时落在"好"上的连点不算数，避免点完地点直接跳到路线页。
    @State private var appearedAt = Date.distantPast

    /// 面板一屏放下所需的高度（不含底部安全区）：标题 46 + 方式 44 + 转盘 188 + 说明 + 配速 + 可达说明 + "好"。
    static let contentHeight: CGFloat = 530

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }
    private var verb: String { model.activity == .running ? "跑" : "骑" }

    var body: some View {
        VStack(spacing: 0) {
            header
            ViewThatFits(in: .vertical) {
                controls
                ScrollView { controls }
                    .scrollBounceBehavior(.basedOnSize)
            }
            Spacer(minLength: 0)
            Button {
                guard Date.now.timeIntervalSince(appearedAt) > 0.4 else { return }
                confirm()
            } label: {
                Text("好")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!model.canConfirmSettings)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .accessibilityHint(model.canConfirmSettings ? "按这些设置找路线" : "正在找你的位置")
        }
        .onAppear { appearedAt = .now }
        .animation(motion, value: model.activity)
        .animation(motion, value: model.pace)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            modeButtons
                .padding(.top, 10)
            dialRow
                .padding(.top, 12)
            Text("拖动圆点或按 − ＋ · \(TargetDuration.minimum) 到 \(TargetDuration.maximum) 分钟")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            if model.isTimedSettings {
                reminderNote
                    .padding(.top, 14)
            } else {
                paceChips
                    .padding(.top, 10)
                reachLine
                    .padding(.top, 12)
            }
        }
        .padding(.horizontal, 20)
    }

    /// 转盘与左右 −/＋ 粗调（v25 §2）：点击 ±5 分钟，长按 0.4 秒后每 0.15 秒连发。
    private var dialRow: some View {
        HStack(spacing: 12) {
            DurationStepper(symbol: "minus", label: "减 5 分钟", minutes: model.rememberedDuration,
                            step: -TargetDuration.step, adjust: stepDuration, onHoldChange: setAdjusting)
            DurationDial(
                minutes: model.rememberedDuration,
                kilometers: model.reachMeters / 1_000,
                onChange: { model.chooseDuration($0) },
                onDraggingChange: setAdjusting
            )
            .frame(width: DurationDial.diameter, height: DurationDial.diameter)
            DurationStepper(symbol: "plus", label: "加 5 分钟", minutes: model.rememberedDuration,
                            step: TargetDuration.step, adjust: stepDuration, onHoldChange: setAdjusting)
        }
        .frame(maxWidth: .infinity)
    }

    /// ± 一步：到边界停下。
    private func stepDuration(_ step: Int) {
        model.chooseDuration(min(TargetDuration.maximum, max(TargetDuration.minimum, model.rememberedDuration + step)))
    }

    private func setAdjusting(_ adjusting: Bool) {
        onAdjustingChange(adjusting)
    }

    /// 定时往返提醒说明：提醒时机固定在总时长一半（v25 §6③）。
    private var reminderNote: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "timer")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text("走到大约一半时间（\(Text("\(model.rememberedDuration / 2)").bold()) 分钟）会提醒你往回走。")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.accentSoft, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    /// 标题与地点同一行：「运动设置」headline + 「去人民公园 · 1.2 公里」13pt secondary。
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("运动设置")
                .font(.headline)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color(.tertiarySystemFill), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭，回到选点")
        }
        .accessibilityElement(children: .contain)
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .padding(.top, isWideLayout ? 6 : 12)
        .padding(.bottom, 0)
    }

    private var subtitle: String { model.settingsSubtitle }

    /// 跑步/骑行：两个等宽胶囊，高 44，间距 8。
    private var modeButtons: some View {
        // 不用 ForEach：深色/浅色切换时 SwiftUI 会在后台渲染线程里懒执行 ForEach 的行闭包，
        // 闭包读主线程的 model 会触发隔离检查直接闪退。按钮固定三个，直接在 body 里铺开。
        HStack(spacing: 8) {
            modeButton(.walking, isOn: model.activity == .walking)
            modeButton(.running, isOn: model.activity == .running)
            modeButton(.cycling, isOn: model.activity == .cycling)
        }
        .sensoryFeedback(.selection, trigger: model.activity)
    }

    private func modeButton(_ activity: Activity, isOn: Bool) -> some View {
                Button { model.chooseActivity(activity) } label: {
                    Label(activity.title, systemImage: activity.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(isOn ? Color.onAccent : .primary)
                        .background(isOn ? Color.accentColor : Color(.tertiarySystemFill), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 配速三块：上行分:秒/公里（骑行也是），下行名字。选中 tintSoft 底 + 1.5pt 主色内描边。
    private var paceChips: some View {
        // 同上，不用 ForEach；每种运动固定三档。
        let presets = Pace.presets(for: model.activity)
        let current = model.pace
        return HStack(spacing: 8) {
            paceChip(presets[0], isOn: current == presets[0])
            paceChip(presets[1], isOn: current == presets[1])
            paceChip(presets[2], isOn: current == presets[2])
        }
        .sensoryFeedback(.selection, trigger: model.pace)
    }

    private func paceChip(_ pace: Pace, isOn: Bool) -> some View {
                Button { model.choosePace(pace) } label: {
                    VStack(spacing: 2) {
                        Text(pace.shortLabel)
                            .font(.system(size: 17, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Text(pace.presetName ?? "")
                            .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? Color.accentColor : .secondary)
                    }
                    .padding(.top, 11)
                    .padding(.bottom, 9)
                    .frame(maxWidth: .infinity)
                    .background(isOn ? Color.accentSoft : Color(.tertiarySystemFill), in: .rect(cornerRadius: 14))
                    .overlay {
                        if isOn {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                    .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("配速 \(pace.presetName ?? "")，每公里 \(pace.shortLabel)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 可达说明：圈里 / 圈外 / 绕圈三种说法，公里数加粗。
    private var reachLine: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "scope")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            reachText
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.accentSoft, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private var reachText: Text {
        if model.isLoop {
            return Text("浅绿圈是这段时间能\(verb)到的最远范围，\(verb)一圈回到起点。")
        }
        let kilometers = Text(Formatting.wholeKilometers(model.reachMeters)).bold()
        let name = model.selectedPlace?.name ?? "终点"
        let tail = model.isDestinationReachable
            ? "，\(name)在圈里。"
            : "，\(name)在圈外，会按直达时长规划。"
        return Text("浅绿圈是这段时间单程 \(kilometers) 公里内\(verb)得到的范围\(tail)")
    }
}

/// 时长转盘：直径 188，环宽 18，17 根刻度；拖动圆点在 10–90 分钟之间每 5 分钟吸附一档，拖到两端停住。
struct DurationDial: View {
    let minutes: Int
    let kilometers: Double
    let onChange: (Int) -> Void
    /// 拖动开始 / 结束：期间可达圈呼吸暂停（v25 §4）。
    var onDraggingChange: (Bool) -> Void = { _ in }

    static let diameter: CGFloat = 188
    private let lineWidth: CGFloat = 18
    private let handleSize: CGFloat = 28
    @State private var isDragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var range: Double { Double(TargetDuration.maximum - TargetDuration.minimum) }
    private var fraction: Double { Double(minutes - TargetDuration.minimum) / range }
    private var tickCount: Int { TargetDuration.options.count }

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            // 环的中线半径：外沿正好是直径 188。
            let radius = (size - lineWidth) / 2
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            let angle = fraction * 2 * .pi - .pi / 2
            ZStack {
                Circle()
                    .stroke(Color(.tertiarySystemFill), lineWidth: lineWidth)
                    .frame(width: radius * 2, height: radius * 2)
                Circle()
                    .trim(from: 0, to: max(0.001, fraction))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: radius * 2, height: radius * 2)
                ticks(center: center, radius: radius)
                Circle()
                    .fill(.white)
                    .frame(width: handleSize, height: handleSize)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .position(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                centerLabel
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(.circle)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            onDraggingChange(true)
                        }
                        drag(to: value.location, center: center)
                    }
                    .onEnded { _ in
                        isDragging = false
                        onDraggingChange(false)
                    }
            )
        }
        .sensoryFeedback(.selection, trigger: minutes)
        .sensoryFeedback(.impact(weight: .light), trigger: minutes) { _, new in
            new == TargetDuration.minimum || new == TargetDuration.maximum
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("时长")
        .accessibilityValue("\(minutes) 分钟，大约 \(Formatting.wholeKilometers(kilometers * 1_000)) 公里")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(min(TargetDuration.maximum, minutes + TargetDuration.step))
            case .decrement: onChange(max(TargetDuration.minimum, minutes - TargetDuration.step))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("duration-dial")
    }

    /// 每 5 分钟一根刻度（长 7、宽 2，在环内侧）；被进度弧盖住的变成白色 45%。
    private func ticks(center: CGPoint, radius: CGFloat) -> some View {
        Canvas { context, _ in
            let inner = radius - lineWidth / 2 + 2
            for index in 0..<tickCount {
                let tickFraction = Double(index) / Double(tickCount - 1)
                let a = tickFraction * 2 * .pi - .pi / 2
                var path = Path()
                path.move(to: CGPoint(x: center.x + inner * cos(a), y: center.y + inner * sin(a)))
                path.addLine(to: CGPoint(x: center.x + (inner + 7) * cos(a), y: center.y + (inner + 7) * sin(a)))
                let covered = tickFraction <= fraction + 0.0001
                context.stroke(
                    path,
                    with: .color(covered ? Color.white.opacity(0.45) : Color(.tertiaryLabel)),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
            }
        }
        .allowsHitTesting(false)
    }

    private var centerLabel: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(minutes)")
                    .font(.system(size: 40, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(minutes)))
                Text("分钟")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text("大约 \(Text(String(format: "%.1f", kilometers)).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)) 公里")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text("松手就定下来")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
                .opacity(isDragging ? 1 : 0)
                .animation(.easeOut(duration: reduceMotion ? 0.1 : 0.25), value: isDragging)
        }
        .padding(.top, 14)
    }

    /// 按手指角度换算成分钟：正上方为 0，顺时针增加；跨过 12 点时贴在端点，不绕圈跳变。
    private func drag(to location: CGPoint, center: CGPoint) {
        let dx = location.x - center.x
        let dy = location.y - center.y
        var turn = atan2(dy, dx) + .pi / 2
        if turn < 0 { turn += 2 * .pi }
        var f = turn / (2 * .pi)
        if fraction > 0.75, f < 0.25 { f = 1 }
        if fraction < 0.25, f > 0.75 { f = 0 }
        let steps = (f * range / Double(TargetDuration.step)).rounded()
        let value = TargetDuration.minimum + Int(steps) * TargetDuration.step
        let clamped = min(TargetDuration.maximum, max(TargetDuration.minimum, value))
        if clamped != minutes { onChange(clamped) }
    }
}

/// −/＋ 粗调按钮（v25 §2）：44×44 圆形，点击 ±5 分钟，按住 0.4 秒后每 0.15 秒连发，松手停。
struct DurationStepper: View {
    let symbol: String
    let label: String
    let minutes: Int
    let step: Int
    let adjust: (Int) -> Void
    /// 按住期间为 true：可达圈呼吸暂停。
    var onHoldChange: (Bool) -> Void = { _ in }
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        Button {
            adjust(step)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemFill), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(step < 0 ? minutes <= TargetDuration.minimum : minutes >= TargetDuration.maximum)
        .sensoryFeedback(.selection, trigger: minutes)
        .sensoryFeedback(.impact(weight: .light), trigger: minutes) { _, new in
            new == TargetDuration.minimum || new == TargetDuration.maximum
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.4)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    if case .second = value { startRepeating() }
                }
                .onEnded { _ in stopRepeating() }
        )
        .accessibilityLabel(label)
    }

    private func startRepeating() {
        guard repeatTask == nil else { return }
        onHoldChange(true)
        adjust(step)
        repeatTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.15))
                if Task.isCancelled { break }
                adjust(step)
            }
        }
    }

    private func stopRepeating() {
        guard repeatTask != nil else { return }
        repeatTask?.cancel()
        repeatTask = nil
        onHoldChange(false)
    }
}
