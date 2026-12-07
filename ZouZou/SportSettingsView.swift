import SwiftUI

/// 选点与定时往返共用的运动设置；「好」由调用方决定去路线页还是直接导航。
struct SportSettingsView: View {
    let model: PlannerModel
    let isWideLayout: Bool
    let close: () -> Void
    let confirm: () -> Void
    var onDurationEditingChange: (Bool) -> Void = { _ in }

    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isDurationFocused: Bool
    @State private var isEditingDuration = false
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var liveMinutes: Int?
    @State private var appearedAt = Date.distantPast
    @State private var panelWidth: CGFloat = 0

    private enum ScrollTarget: Hashable { case duration }
    private var horizontalInset: CGFloat { panelWidth > 0 && panelWidth <= 320 ? 16 : 20 }
    /// 辅助功能字号起，胶囊内改图标在上、文字在下。
    private var stackedCapsule: Bool { typeSize >= .accessibility1 }
    /// 辅助功能字号起改为圆角矩形；普通字号保持胶囊。
    private var sportShape: AnyShape {
        stackedCapsule ? AnyShape(RoundedRectangle(cornerRadius: 20)) : AnyShape(Capsule())
    }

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
                        if model.isTimedSettings {
                            reminderNote
                        }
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
                Button("开始", action: confirmDurationSettings)
                    .disabled(!model.canConfirmSettings)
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
                .accessibilityLabel("返回首页")
                Text("运动设置")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                Color.clear.frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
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
            Text("开始")
                .font(.headline)
                .foregroundStyle(Color.onAccent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Color.accentColor, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(!model.canConfirmSettings)
        .opacity(model.canConfirmSettings ? 1 : 0.35)
        .padding(.horizontal, horizontalInset)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .accessibilityHint(confirmHint)
    }

    private var confirmHint: LocalizedStringKey {
        guard model.canConfirmSettings else { return "正在找你的位置" }
        return model.isTimedSettings ? "开始定时往返" : "按这些设置找路线"
    }

    private func confirmDurationSettings() {
        // Commit the typed duration before confirming; ignore a double tap from the previous panel.
        finishDurationEditing()
        guard Date.now.timeIntervalSince(appearedAt) > 0.4 else { return }
        confirm()
    }

    @ViewBuilder
    private var sports: some View {
        // 三档始终保持一行、等宽；窄屏也不再退回竖排。
        HStack(spacing: 8) {
            ForEach(Activity.allCases) { sportCapsule($0) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("运动方式")
    }

    /// 散步 / 跑步 / 骑行：等宽三档一行，选中为主色底；普通字号是胶囊，辅助功能字号是圆角矩形。
    private func sportCapsule(_ activity: Activity) -> some View {
        let selected = model.activity == activity
        return Button {
            finishDurationEditing()
            model.chooseActivity(activity)
        } label: {
            Group {
                if stackedCapsule {
                    VStack(spacing: 4) {
                        glyph(activity)
                        title(activity)
                    }
                } else {
                    HStack(spacing: 6) {
                        glyph(activity)
                        title(activity)
                    }
                }
            }
            // 图标与文字共用同一套字体；辅助功能字号也按此比例放大。
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .multilineTextAlignment(.center)
            .padding(.vertical, stackedCapsule ? 12 : 0)
            .padding(.horizontal, stackedCapsule ? 8 : 0)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
            .foregroundStyle(selected ? Self.selectedPillForeground : Color(.label))
            .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: sportShape)
            .contentShape(sportShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 选中胶囊上的文字与图标：浅色白，深色黑（浅绿底 #5BC08E）。
    private static let selectedPillForeground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : .white
    })

    private func glyph(_ activity: Activity) -> some View {
        Image(systemName: activity.symbol)
            .imageScale(.medium)
            .accessibilityHidden(true)
    }

    private func title(_ activity: Activity) -> some View {
        Text(activity.title)
            .lineLimit(1)
            // 辅助功能字号不缩小，只在行内布局里允许略微收缩。
            .minimumScaleFactor(stackedCapsule ? 1 : 0.8)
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
            .frame(width: 176)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var durationEntry: some View {
        let accessible = typeSize.isAccessibilitySize
        let kilometers = model.pace.distance(for: TimeInterval(displayedMinutes * 60)) / 1_000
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
            if kilometers.isFinite && kilometers > 0 {
                // Third line of the dial centre; kept small so it clears the arc and tick labels.
                Text("约 \(kilometers, format: .number.precision(.fractionLength(1))) 公里")
                    .font(accessible ? .footnote : .caption2)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                    // Stay inside the inner circle, clear of the tick labels.
                    .frame(maxWidth: accessible ? nil : 54)
                    // Inside the dial the text must fit between tick labels; accessibility sizes stack below instead.
                    .dynamicTypeSize(accessible ? .large ... .accessibility5 : .xSmall ... .xLarge)
                    .accessibilitySortPriority(1)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: accessible ? nil : 120)
        // Lift the centre text so the distance line clears the 「3 小时」 tick label row.
        .offset(y: accessible ? 0 : -9)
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

    private var reminderNote: some View {
        Label("走到大约一半时间会提醒你往回走。", systemImage: "timer")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

private struct DurationDial: View {
    let minutes: Int
    let finishEditing: () -> Int
    let onPreview: (Int?) -> Void
    let onChange: (Int) -> Void

    nonisolated private static let diameter: CGFloat = 212
    nonisolated private static let radius: CGFloat = 84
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
                    major.move(to: Self.point(at: degrees, radius: 65))
                    major.addLine(to: Self.point(at: degrees, radius: 72))
                } else {
                    minor.move(to: Self.point(at: degrees, radius: 71))
                    minor.addLine(to: Self.point(at: degrees, radius: 75))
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
                context.draw(text, at: Self.point(at: degrees, radius: 57))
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
                .foregroundStyle(Self.rgb(0x23704F))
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
