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

    /// 面板一屏放下所需的高度（不含底部安全区）：标题 46 + 方式 44 + 转盘 212 + 说明 + 配速 + 可达说明 + "好"。
    static let contentHeight: CGFloat = 554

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
            Text("拖动转盘或按 − ＋ · \(TargetDuration.minimum) 到 \(TargetDuration.maximum) 分钟")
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

/// 时长转盘（v25 健康 App 式）：外径 212 的刻度环 + 中央 130 的内容区。
/// 10 分钟固定在 12 点，顺时针转到 90 分钟正好一整圈；拖拽时整环旋转、中央数字不转，
/// 12 点有一根不动的 tint 指示针指着当前刻度。松手吸附到最近的 5 分钟档。
struct DurationDial: View {
    let minutes: Int
    let kilometers: Double
    let onChange: (Int) -> Void
    /// 拖动开始 / 结束：期间可达圈呼吸暂停（v25 §4）。
    var onDraggingChange: (Bool) -> Void = { _ in }

    static let diameter: CGFloat = 212
    /// 中央内容区直径（刻度内沿再留一点空隙）。
    static let contentDiameter: CGFloat = 130
    /// 10→90 分钟对应的整圈角度。
    private static let fullTurnMinutes: Double = Double(TargetDuration.maximum - TargetDuration.minimum)

    @State private var isDragging = false
    /// 拖动中的连续角度（度，0 = 12 点，顺时针为正）：松手吸附后置 nil，环动画回到档位角度。
    @State private var dragDegrees: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 刻度环当前旋转角：拖动时跟手，静止时由分钟档位决定。
    private var ringDegrees: Double {
        dragDegrees ?? (Double(minutes - TargetDuration.minimum) / Self.fullTurnMinutes) * 360
    }

    var body: some View {
        ZStack {
            tickRing
                .rotationEffect(.degrees(ringDegrees))
                .animation(isDragging ? nil : .easeOut(duration: reduceMotion ? 0.05 : 0.15), value: ringDegrees)
            indicator
            centerLabel
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .contentShape(.circle)
        .gesture(dragGesture)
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

    // MARK: - 刻度环

    /// 80 根分钟短刻度 + 17 根 5 分钟主刻度（主刻度位置不重复画短刻度）。
    /// 颜色按当前值分界：之前（含）= tint，之后 = 填充色。无底环、无外描边。
    private var tickRing: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let tint = Color.accentColor
            let fill = Color(.secondarySystemFill)
            for minute in 0..<80 {
                let a = Double(minute) / 80 * 2 * .pi - .pi / 2
                let isMajor = minute % TargetDuration.step == 0
                // 主刻度：长 14、宽 3，半径 92–106；短刻度：长 7、宽 2，半径 99–106。
                let inner = isMajor ? CGFloat(92) : CGFloat(99)
                let outer = CGFloat(106)
                var path = Path()
                path.move(to: CGPoint(x: center.x + inner * cos(a), y: center.y + inner * sin(a)))
                path.addLine(to: CGPoint(x: center.x + outer * cos(a), y: center.y + outer * sin(a)))
                let before = Double(minute) <= Double(minutes - TargetDuration.minimum) + 0.0001
                let color = isMajor
                    ? (before ? tint : fill)
                    : (before ? tint.opacity(0.6) : fill)
                context.stroke(
                    path,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: isMajor ? 3 : 2, lineCap: .round)
                )
            }
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .allowsHitTesting(false)
    }

    /// 12 点位置的固定指示针：高 24、宽 4、圆角 2，顶在半径 110 处垂直向下，不随环转。
    private var indicator: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.accentColor)
            .frame(width: 4, height: 24)
            .offset(y: -Self.diameter / 2 + 12 + 2) // 半径 110 顶部向下 24pt
            .allowsHitTesting(false)
    }

    // MARK: - 中央内容（不旋转）

    private var centerLabel: some View {
        VStack(spacing: 3) {
            Text("\(minutes)")
                .font(.system(size: 44, weight: .bold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(minutes)))
            Text("分钟")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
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
        .frame(width: Self.contentDiameter)
        .allowsHitTesting(false)
    }

    // MARK: - 拖拽

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                    onDraggingChange(true)
                }
                drag(to: value.location)
            }
            .onEnded { _ in
                isDragging = false
                onDraggingChange(false)
                // 松手吸附最近的 5 分钟档：清掉连续角度，环动画回到档位刻度。
                dragDegrees = nil
            }
    }

    /// 按手指角度换算分钟：正上方 = 10 分钟，顺时针增加；到 10/90 停住，跨过 12 点不绕圈跳变。
    private func drag(to location: CGPoint) {
        let center = Self.diameter / 2
        let dx = location.x - center
        let dy = location.y - center
        var turn = atan2(dy, dx) + .pi / 2
        if turn < 0 { turn += 2 * .pi }
        let degrees = turn / (2 * .pi) * 360
        let raw = Double(TargetDuration.minimum) + degrees / 360 * Self.fullTurnMinutes
        // 端点滞回：已经贴在 90 时往上过 12 点停在 90，贴在 10 时往回过 12 点停在 10。
        let clamped: Double
        if minutes >= TargetDuration.maximum, degrees < 90 {
            clamped = Double(TargetDuration.maximum)
        } else if minutes <= TargetDuration.minimum, degrees > 270 {
            clamped = Double(TargetDuration.minimum)
        } else {
            clamped = min(Double(TargetDuration.maximum), max(Double(TargetDuration.minimum), raw))
        }
        dragDegrees = (clamped - Double(TargetDuration.minimum)) / Self.fullTurnMinutes * 360
        let stepped = TargetDuration.sanitized(Int(clamped.rounded()))
        if stepped != minutes { onChange(stepped) }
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
