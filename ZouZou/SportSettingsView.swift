import SwiftUI

/// 选点与绕圈共用的运动设置；「好」由调用方决定去路线页还是直接导航。
struct SportSettingsView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    let close: () -> Void
    /// 参数是「开始」按钮的屏幕坐标（全局），波浪过场从这里起卷（追加六）。
    let confirm: (CGRect?) -> Void
    var buttonDriver = LiquidGlassButtonDriver()
    var transitionSurface: StartTransitionSurfaceController? = nil
    var onDurationEditingChange: (Bool) -> Void = { _ in }
    /// 标题行右侧 44×44 的空位：小屏放不下浮在地图上的「回到原位」时，按钮落到这里。
    var headerAccessory: AnyView? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isDurationFocused: Bool
    @State private var isEditingDuration = false
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var liveMinutes: Int?
    @State private var appearedAt = Date.distantPast
    @State private var panelWidth: CGFloat = 0
    @State private var confirmSource: CGRect?

    private enum ScrollTarget: Hashable { case duration }
    private var horizontalInset: CGFloat { panelWidth > 0 && panelWidth <= 320 ? 16 : 20 }

    private var displayedMinutes: Int {
        isEditingDuration ? model.rememberedDuration : (liveMinutes ?? model.rememberedDuration)
    }

    var body: some View {
        // The compact sheet has no enclosing navigation stack to host a keyboard toolbar.
        if isWideLayout {
            settings
        } else {
            NavigationStack {
                settings.toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        sports
                        durationControl
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, 12)
                    .background(alignment: .center) { blankTapArea }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.never)
                .background { blankTapArea }
                .onChange(of: isEditingDuration) { _, editing in
                    if editing { proxy.scrollTo(ScrollTarget.duration, anchor: .center) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                    // The keyboard and the parent sheet detent can resize the viewport after focus.
                    if isEditingDuration { proxy.scrollTo(ScrollTarget.duration, anchor: .center) }
                }
                .onChange(of: typeSize) {
                    if isEditingDuration { proxy.scrollTo(ScrollTarget.duration, anchor: .center) }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The native keyboard toolbar can cover the footer in the compact sheet.
            if !isEditingDuration {
                confirmButton
                    .background { blankTapArea.background(Color(uiColor: .systemBackground)) }
            }
        }
        .background { blankTapArea.background(Color(uiColor: .systemBackground)) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Button("开始") {
                    buttonDriver.flashCenter(size: buttonDriver.lastKnownSize, at: .now)
                    confirmDurationSettings()
                }
                .disabled(!model.canConfirmSettings || buttonDriver.state != .idle)
                .accessibilityHint(confirmHint)
                Spacer()
                Button("完成") { finishDurationEditing() }
            }
        }
        .onAppear { appearedAt = .now }
        .onChange(of: isDurationFocused) { _, focused in
            if focused {
                beginDurationEditing(selectAll: true)
            } else {
                finishDurationEditing()
            }
        }
        .onDisappear {
            finishDurationEditing()
        }
    }

    private var blankTapArea: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { finishDurationEditing() }
            .accessibilityHidden(true)
    }

    private var header: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Button {
                    finishDurationEditing()
                    close()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .background {
                    if let transitionSurface {
                        StartTransitionSurface(controller: transitionSurface, role: .backCancel)
                    }
                }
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
        LiquidGlassActionButton(
            driver: buttonDriver,
            isEnabled: model.canConfirmSettings,
            interactive: true,
            action: confirmDurationSettings
        )
        .background {
            if let transitionSurface {
                StartTransitionSurface(controller: transitionSurface, role: .source)
            }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { confirmSource = $0 }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .accessibilityHint(confirmHint)
    }

    private var confirmHint: LocalizedStringKey {
        guard model.canConfirmSettings else { return "正在找你的位置" }
        return "按这些设置找路线"
    }

    private func confirmDurationSettings() {
        // Commit the typed duration before confirming; ignore a double tap from the previous panel.
        finishDurationEditing()
        guard Date.now.timeIntervalSince(appearedAt) > 0.4 else { return }
        confirm(confirmSource)
    }

    /// 散步 / 跑步 / 骑行：系统分段控制器，等宽一行。最大字号下不另做回退形态，接受截断（1.3 有意收窄）。
    private var sports: some View {
        Picker("运动方式", selection: Binding(
            get: { model.activity },
            set: { activity in
                finishDurationEditing()
                model.chooseActivity(activity)
            }
        )) {
            ForEach(Activity.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private var durationControl: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(ZStackLayout())
        return VStack(spacing: 0) {
            layout {
                durationEntry.zIndex(1)
                DurationDial(
                    minutes: model.rememberedDuration,
                    finishEditing: finishDurationEditing,
                    onPreview: { liveMinutes = $0 },
                    onChange: { model.chooseDuration($0) }
                )
            }
            HStack {
                Text("10 分钟")
                Spacer(minLength: 8)
                Text("4 小时")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: DurationDial.endLabelsWidth)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var durationEntry: some View {
        let accessible = typeSize.isAccessibilitySize
        return VStack(spacing: 4) {
            TextField("时长", text: Binding(
                get: { isEditingDuration ? draft : String(displayedMinutes) },
                set: { text in
                    // A hardware key can arrive before the focus observer runs.
                    if isDurationFocused { beginDurationEditing(selectAll: false) }
                    draft = DurationDialScale.digits(in: text)
                }
            ), selection: $selection, prompt: Text(" "))
            .keyboardType(.numberPad)
            .submitLabel(.done)
            .onSubmit { finishDurationEditing() }
            .focused($isDurationFocused)
            .multilineTextAlignment(.center)
            .font((accessible ? Font.largeTitle.bold() : .system(size: 48, weight: .bold)).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: accessible ? nil : 90)
            .frame(minHeight: 54)
            .overlay {
                if isDurationFocused {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                if !isDurationFocused {
                    Image(systemName: "pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.accentColor)
                        .alignmentGuide(.trailing) { $0[.leading] - 4 }
                        .offset(x: accessible ? 0 : 7)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel("时长（分钟）")
            .accessibilityIdentifier("duration-field")
            .accessibilitySortPriority(3)
            Text("分钟")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                .padding(.bottom, -2)
        }
        .frame(width: accessible ? nil : 120)
        .id(ScrollTarget.duration)
    }

    private func beginDurationEditing(selectAll: Bool) {
        guard !isEditingDuration else { return }
        draft = String(model.rememberedDuration)
        isEditingDuration = true
        if selectAll { selection = TextSelection(range: draft.startIndex..<draft.endIndex) }
        onDurationEditingChange(true)
    }

    /// Commit before closing, confirming, or using the handle, not on a later focus update.
    @discardableResult
    private func finishDurationEditing() -> Int {
        let previous = model.rememberedDuration
        guard isEditingDuration else {
            isDurationFocused = false
            return previous
        }
        let minutes = DurationDialScale.commit(draft, previous: previous)
        model.chooseDuration(minutes)
        isEditingDuration = false
        isDurationFocused = false
        selection = nil
        onDurationEditingChange(false)
        return minutes
    }
}

private struct DurationDial: View {
    let minutes: Int
    let finishEditing: () -> Int
    let onPreview: (Int?) -> Void
    let onChange: (Int) -> Void

    nonisolated private static let diameter: CGFloat = 340
    /// The 44pt handle stays inside the frame.
    nonisolated private static let radius: CGFloat = diameter / 2 - 22
    /// 「10 分钟」「4 小时」 sit under the two ends of the arc, as they did on the 212pt dial (176pt).
    nonisolated static let endLabelsWidth: CGFloat = diameter * 176 / 212
    nonisolated private static let start = 210.0
    nonisolated private static let end = 510.0
    private static let coordinateSpace = "duration-dial-ring"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState private var touchingHandle = false
    @State private var drag: DragSession?
    @State private var feedbackCount = 0

    private struct DragSession {
        var angle: Double
        var previousTouch: Double?
        var slot: Int
        var changedAngle = false
    }

    private var angle: Double { drag?.angle ?? DurationDialScale.angle(for: Double(minutes)) }

    private var trackColor: Color {
        colorScheme == .dark ? Self.rgb(0x353539) : Self.rgb(0xE8E8ED)
    }

    var body: some View {
        ZStack {
            ZStack {
                if contrast == .increased {
                    DialArc(end: Self.end)
                        .stroke(.secondary, style: StrokeStyle(lineWidth: 22, lineCap: .round))
                }
                DialArc(end: Self.end)
                    .stroke(trackColor, style: StrokeStyle(lineWidth: 20, lineCap: .round))
                DialArc(end: angle)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 20, lineCap: .round))
                ticks
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            handle
                .rotationEffect(.degrees(-angle))
                .offset(y: -Self.radius)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .coordinateSpace(name: Self.coordinateSpace)
        .sensoryFeedback(.selection, trigger: feedbackCount)
        .onChange(of: touchingHandle) { _, touching in
            // GestureState also resets if a scroll, system gesture, or a view change cancels the drag.
            if !touching, drag != nil { clearDrag() }
        }
    }

    private var ticks: some View {
        let color = colorScheme == .dark ? Self.rgb(0xB5B5BB) : Self.rgb(0x696970)
        return Canvas { context, _ in
            var major = Path()
            var minor = Path()
            for stop in DurationDialScale.stops {
                let degrees = DurationDialScale.angle(for: Double(stop))
                if stop.isMultiple(of: 10) {
                    major.move(to: Self.point(at: degrees, radius: Self.radius - 19))
                    major.addLine(to: Self.point(at: degrees, radius: Self.radius - 12))
                } else {
                    minor.move(to: Self.point(at: degrees, radius: Self.radius - 13))
                    minor.addLine(to: Self.point(at: degrees, radius: Self.radius - 9))
                }
            }
            context.stroke(major, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            context.stroke(minor, with: .color(color), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            let labels: [(Int, LocalizedStringKey)] = [(30, "30"), (60, "60"), (120, "2 小时"), (180, "3 小时")]
            for (minutes, label) in labels {
                let degrees = DurationDialScale.angle(for: Double(minutes))
                let text = Text(label)
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(color)
                context.draw(text, at: Self.point(at: degrees, radius: Self.radius - 27))
            }
        }
    }

    private static func rgb(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xff) / 255,
              green: Double((value >> 8) & 0xff) / 255,
              blue: Double(value & 0xff) / 255)
    }

    private var handle: some View {
        Circle()
            .fill(.white)
            .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 2) }
            .overlay {
                HStack(spacing: 3.4) {
                    Capsule().frame(width: 1.6, height: 6)
                    Capsule().frame(width: 1.6, height: 6)
                }
                .foregroundStyle(Color.accentColor)
            }
            .frame(width: 28, height: 28)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(handleDrag)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("调整时长")
            .accessibilityValue("\(drag.map { Int(DurationDialScale.minutes(at: $0.angle).rounded()) } ?? minutes) 分钟")
            .accessibilitySortPriority(2)
            .accessibilityAdjustableAction { direction in adjust(direction) }
            .accessibilityIdentifier("duration-dial")
    }

    private var handleDrag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.coordinateSpace))
            .updating($touchingHandle) { _, touching, _ in touching = true }
            .onChanged { value in
                guard var session = drag else {
                    drag = beginDrag(at: value.location)
                    return
                }
                update(&session, at: value.location)
                drag = session
            }
            .onEnded { value in
                guard var session = drag else { return }
                update(&session, at: value.location)
                if session.changedAngle {
                    settle(at: session.slot)
                } else {
                    clearDrag()
                }
            }
    }

    private func beginDrag(at point: CGPoint) -> DragSession {
        let committed = finishEditing()
        return DragSession(angle: DurationDialScale.angle(for: Double(committed)),
                           previousTouch: touchAngle(at: point),
                           slot: DurationDialScale.nearest(to: Double(committed)))
    }

    private func update(_ session: inout DragSession, at point: CGPoint) {
        let previous = session.previousTouch
        let touch = touchAngle(at: point)
        // Passing close to the center invalidates angular tracking until we get a new baseline.
        session.previousTouch = touch
        guard let previous, let touch else { return }
        let delta = (touch - previous).remainder(dividingBy: 360)
        // Accumulate from the clamped value so reversing at an endpoint takes effect immediately.
        let nextAngle = min(Self.end, max(Self.start, session.angle + delta))
        guard nextAngle != session.angle else { return }
        session.angle = nextAngle
        session.changedAngle = true
        let live = DurationDialScale.minutes(at: nextAngle)
        onPreview(Int(live.rounded()))
        let slot = DurationDialScale.nearest(to: live)
        if slot != session.slot {
            session.slot = slot
            feedbackCount += 1
        }
    }

    private func clearDrag() {
        drag = nil
        onPreview(nil)
    }

    private func settle(at slot: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            onChange(slot)
            clearDrag()
        }
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        let committed = finishEditing()
        let stops = DurationDialScale.stops
        let next: Int?
        switch direction {
        case .increment: next = stops.first { $0 > committed }
        case .decrement: next = stops.last { $0 < committed }
        @unknown default: next = nil
        }
        if let next {
            feedbackCount += 1
            settle(at: next)
        }
    }

    private func touchAngle(at point: CGPoint) -> Double? {
        let dx = point.x - Self.diameter / 2
        let dy = point.y - Self.diameter / 2
        guard hypot(dx, dy) >= 25 else { return nil }
        return Double(atan2(dx, -dy)) * 180 / .pi
    }

    nonisolated private static func point(at degrees: Double, radius: CGFloat) -> CGPoint {
        let radians = degrees * .pi / 180
        return CGPoint(x: diameter / 2 + radius * CGFloat(sin(radians)),
                       y: diameter / 2 - radius * CGFloat(cos(radians)))
    }

    private struct DialArc: Shape {
        var end: Double

        var animatableData: Double {
            get { end }
            set { end = newValue }
        }

        func path(in rect: CGRect) -> Path {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            var path = Path()
            guard end > DurationDial.start else { return path }
            path.addArc(center: center, radius: DurationDial.radius,
                        startAngle: .degrees(DurationDial.start - 90),
                        endAngle: .degrees(end - 90), clockwise: false)
            return path
        }
    }
}
