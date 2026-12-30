import CoreLocation
import Observation
import SwiftUI
import UIKit

/// 引导页视觉方案：方案 A 为经典版（`OnboardingView`），方案 B 为玻璃棱镜版（`OnboardingGlassView`）。
/// 默认展示方案 B；需要回看方案 A 时，用启动参数 `-ZZOnboardingVariant A` 或环境变量 `ZZ_ONBOARDING_VARIANT=A`。
enum OnboardingVariant: Equatable {
    /// 方案 A：原生破框动态构图。
    case classic
    /// 方案 B：海报级大字、玻璃质感、棱镜色散与涟漪。
    case glass

    static var current: OnboardingVariant {
        resolve(
            ProcessInfo.processInfo.environment["ZZ_ONBOARDING_VARIANT"]
                ?? UserDefaults.standard.string(forKey: "ZZOnboardingVariant")
        )
    }

    static func resolve(_ rawValue: String?) -> OnboardingVariant {
        switch rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "A", "CLASSIC": .classic
        default: .glass
        }
    }
}

/// 方案 B 引导页：首启三屏「走进走 → 规划走 → 自由走」。
/// 海报级紧字距大标题 + 手绘圈注关键词、玻璃胶囊与手机舱、棱镜色散光环、涟漪与扫光。
struct OnboardingGlassView: View {
    let onboarding: OnboardingState

    @State private var page = 0
    @State private var isMovingForward = true
    @State private var location = LocationService()
    @State private var notifications = UserNotificationScheduler()
    @State private var showDeniedHint = false
    /// 翻页时从底部按钮扩散出的棱镜波光。
    @State private var waveProgress: CGFloat = 1

    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page {
        static let intro = 0
        static let plan = 1
        static let free = 2
        static let count = 3
    }

    var body: some View {
        ZStack {
            GlassBackdrop(page: page, colorScheme: colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                glassTopBar
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        glassPageContent(for: page)
                            .id(page)
                            .transition(glassPageTransition)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
                }
                .defaultScrollAnchor(.center, for: .alignment)
            }
        }
        .overlay {
            if waveProgress < 1 {
                GlassTransitionWave(progress: waveProgress, colorScheme: colorScheme)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            glassBottomActionBar
        }
        .alert(localized("onboarding.location.required", "需要开启定位"), isPresented: $showDeniedHint) {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Text(localized("onboarding.location.settings", "去设置"))
            }
            Button(role: .cancel) {} label: {
                Text(localized("onboarding.location.cancel", "以后再说"))
            }
        } message: {
            Text(localized("onboarding.location.message", "定位是规划路线的前提。请到系统设置里允许走走访问位置，才能继续。"))
        }
        .onChange(of: location.authorizationStatus) { _, status in
            deniedAwareAdvance(status: status)
        }
    }

    // MARK: - 顶部玻璃栏（品牌胶囊 + 三段进度）

    private var glassTopBar: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.2))
                        .frame(width: 18, height: 18)
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                }
                Text(localized("onboarding.intro.label", "走走"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [.white.opacity(0.45), .white.opacity(0.06)]
                                : [.white.opacity(0.95), .white.opacity(0.35)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                ForEach(0..<Page.count, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(
                            index == page
                                ? AnyShapeStyle(
                                    LinearGradient(
                                        colors: [Color.accentColor, Color.cyan],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                : AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        )
                        .frame(width: index == page ? 26 : 8, height: 7)
                        .animation(
                            reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8),
                            value: page
                        )
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [.white.opacity(0.45), .white.opacity(0.06)]
                                : [.white.opacity(0.95), .white.opacity(0.35)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(page + 1) / \(Page.count)")
        }
    }

    // MARK: - 单屏内容

    @ViewBuilder
    private func glassPageContent(for currentPage: Int) -> some View {
        VStack(spacing: 0) {
            glassEyebrow
                .padding(.top, 6)
                .padding(.bottom, 10)

            GlassTitle(
                title: title,
                highlight: titleAccent,
                language: language,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                reduceMotion: reduceMotion
            )

            GlassRouteDivider(page: currentPage, colorScheme: colorScheme, reduceMotion: reduceMotion)
                .frame(height: 30)
                .padding(.top, 2)
                .padding(.bottom, 2)

            glassHero(for: currentPage)
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 210 : 312)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(illustrationLabel)
                .padding(.bottom, 8)

            Text(bodyText)
                .font(.body)
                .foregroundStyle(Color(.secondaryLabel))
                .lineSpacing(4)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 330)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private var glassEyebrow: some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", page + 1))
                .font(.caption2.weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(Color.accentColor)
            Rectangle()
                .fill(Color.accentColor.opacity(0.35))
                .frame(width: 1, height: 12)
            Text(topLabel)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [.white.opacity(0.5), Color.accentColor.opacity(0.35)]
                            : [.white.opacity(0.95), Color.accentColor.opacity(0.3)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .rotationEffect(.degrees(page == 1 ? -3 : (page == 2 ? 2.5 : -2)))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.1), radius: 8, x: 0, y: 4)
    }

    @ViewBuilder
    private func glassHero(for currentPage: Int) -> some View {
        switch currentPage {
        case Page.plan:
            GlassPlannerHero(colorScheme: colorScheme, reduceMotion: reduceMotion)
        case Page.free:
            GlassReminderHero(colorScheme: colorScheme, reduceMotion: reduceMotion)
        default:
            GlassPortalHero(colorScheme: colorScheme, reduceMotion: reduceMotion)
        }
    }

    // MARK: - 底部玻璃主按钮

    private var glassBottomActionBar: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [
                    Color(.systemBackground).opacity(0),
                    Color(.systemBackground).opacity(0.92),
                    Color(.systemBackground),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 24)
            .allowsHitTesting(false)

            Button(action: primaryAction) {
                Text(primaryButtonTitle)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background {
                        GlassActionButtonSurface(colorScheme: colorScheme)
                    }
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.55), .white.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.18), radius: 12, x: 0, y: 6)
            }
            .buttonStyle(GlassActionButtonStyle())
            .accessibilityIdentifier("onboarding-primary")
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(Color(.systemBackground))
        }
    }

    // MARK: - 翻页转场

    private var glassPageTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let insertionEdge: Edge = isMovingForward ? .trailing : .leading
        let removalEdge: Edge = isMovingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.93)),
            removal: .move(edge: removalEdge)
                .combined(with: .opacity)
                .combined(with: .scale(scale: 0.93))
        )
    }

    // MARK: - 文案

    private func localized(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        language.string(key, defaultValue: defaultValue, table: "Onboarding")
    }

    private var topLabel: String {
        switch page {
        case Page.plan: localized("onboarding.plan.label", "规划走")
        case Page.free: localized("onboarding.free.label", "自由走")
        default: localized("onboarding.intro.label", "走走")
        }
    }

    private var title: String {
        switch page {
        case Page.plan: localized("onboarding.plan.title", "想走就走，路线帮你算好")
        case Page.free: localized("onboarding.free.title", "放心走，到点喊你回家")
        default: localized("onboarding.intro.title", "出发，不用等有空")
        }
    }

    private var titleAccent: String {
        switch page {
        case Page.plan: localized("onboarding.plan.title.accent", "算好")
        case Page.free: localized("onboarding.free.title.accent", "回家")
        default: localized("onboarding.intro.title.accent", "出发")
        }
    }

    private var bodyText: String {
        switch page {
        case Page.plan:
            localized("onboarding.plan.body", "想散步、跑步或骑车？选好方式和时长，走走帮你规划路线。开启定位后，可以从当前位置出发。")
        case Page.free:
            localized("onboarding.free.body", "设好最晚返回时间，走走会随你的位置更新返程估算。开启通知，锁屏时也能收到返程提醒。")
        default:
            localized(
                "onboarding.intro.body",
                "下班骑回家只要 15 分钟，可有时，我们还想在路上多待一会儿。午休想出去透口气，又怕来不及回来。——我们做了走走，想让忙碌的一天里，也能腾出一点时间，到外面转一圈。"
            )
        }
    }

    private var illustrationLabel: String {
        switch page {
        case Page.plan: localized("onboarding.plan.illustration", "街角的出发点，带一条规划的路线")
        case Page.free: localized("onboarding.free.illustration", "手机收到返程提醒")
        default: localized("onboarding.intro.illustration", "街区的散步路线")
        }
    }

    private var primaryButtonTitle: String {
        switch page {
        case Page.plan: localized("onboarding.plan.action", "开启定位")
        case Page.free: localized("onboarding.free.action", "开启返程提醒")
        default: localized("onboarding.intro.action", "开始")
        }
    }

    // MARK: - 动作

    private func primaryAction() {
        switch page {
        case Page.intro:
            advance(to: Page.plan)
        case Page.plan:
            requestLocation()
        case Page.free:
            requestNotificationThenFinish()
        default:
            break
        }
    }

    private func advance(to target: Int) {
        isMovingForward = target >= page
        triggerWave()
        withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.8)) {
            page = target
        }
    }

    /// 按下主按钮翻页时，从底部按钮扩散一圈棱镜波光，致敬「开始」过场的彩色折射波浪。
    private func triggerWave() {
        guard !reduceMotion else { return }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { waveProgress = 0 }
        withAnimation(.easeOut(duration: 0.9)) { waveProgress = 1 }
    }

    private func requestLocation() {
        switch location.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            advance(to: Page.free)
        case .denied, .restricted:
            showDeniedHint = true
        default:
            location.requestAuthorizationIfNeeded()
        }
    }

    private func deniedAwareAdvance(status: CLAuthorizationStatus) {
        guard page == Page.plan else { return }
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            advance(to: Page.free)
        case .denied, .restricted:
            showDeniedHint = true
        default:
            break
        }
    }

    private func requestNotificationThenFinish() {
        let scheduler = notifications
        onboarding.completeAndRequestNotifications { await scheduler.requestAuthorization() }
    }
}

// MARK: - 海报级大标题（关键词手绘圈注）

/// 标题排版工具：把标题按高亮词切成不可拆分的 token，再按标点与宽度拆成两行。
@MainActor
enum OnboardingTitleLayout {
    struct Token: Equatable {
        var text: String
        var isHighlight: Bool
    }

    private static func isIdeographic(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xF900...0xFAFF, 0xFF00...0xFFEF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    static func tokens(title: String, highlight: String) -> [Token] {
        let characters = Array(title)
        var highlightRange: Range<Int>?
        if !highlight.isEmpty, let found = title.range(of: highlight) {
            let start = title.distance(from: title.startIndex, to: found.lowerBound)
            let end = title.distance(from: title.startIndex, to: found.upperBound)
            highlightRange = start..<end
        }

        var raw: [(range: Range<Int>, text: String)] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace {
                if let previous = raw.last {
                    raw[raw.count - 1] = (previous.range.lowerBound..<(index + 1), String(characters[previous.range.lowerBound...index]))
                } else {
                    raw.append((index..<(index + 1), String(character)))
                }
                index += 1
            } else if isIdeographic(character) {
                raw.append((index..<(index + 1), String(character)))
                index += 1
            } else {
                var end = index
                while end < characters.count {
                    let next = characters[end]
                    if next.isWhitespace || isIdeographic(next) { break }
                    end += 1
                }
                raw.append((index..<end, String(characters[index..<end])))
                index = end
            }
        }

        guard let highlightRange else {
            return raw.map { Token(text: $0.text, isHighlight: false) }
        }

        var merged: [Token] = []
        var cursor = 0
        while cursor < raw.count {
            let item = raw[cursor]
            let overlaps = item.range.lowerBound < highlightRange.upperBound
                && item.range.upperBound > highlightRange.lowerBound
            if overlaps {
                var text = item.text
                var end = cursor + 1
                while end < raw.count {
                    let next = raw[end]
                    if next.range.lowerBound < highlightRange.upperBound,
                       next.range.upperBound > highlightRange.lowerBound {
                        text += next.text
                        end += 1
                    } else {
                        break
                    }
                }
                merged.append(Token(text: text, isHighlight: true))
                cursor = end
            } else {
                merged.append(Token(text: item.text, isHighlight: false))
                cursor += 1
            }
        }
        return merged
    }

    private static func measuredWidth(of token: Token, fontSize: CGFloat, highlightPadding: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        let width = (token.text as NSString).size(withAttributes: [.font: font]).width
        return width + (token.isHighlight ? highlightPadding * 2 : 0)
    }

    private static func trimmed(_ tokens: [Token], leading: Bool, trailing: Bool) -> [Token] {
        var result = tokens
        if leading, !result.isEmpty {
            result[0].text = String(result[0].text.drop(while: { $0 == " " }))
        }
        if trailing, !result.isEmpty {
            let last = result.count - 1
            result[last].text = String(result[last].text.reversed().drop(while: { $0 == " " }).reversed())
        }
        return result.filter { !$0.text.isEmpty }
    }

    /// 优先在逗号/顿号后断成两行，并自动收缩字号让最长行不超宽。
    static func layout(
        title: String,
        highlight: String,
        maxWidth: CGFloat,
        baseFontSize: CGFloat
    ) -> (fontSize: CGFloat, lines: [[Token]]) {
        let all = tokens(title: title, highlight: highlight)
        guard all.count > 1 else {
            return (baseFontSize, [all])
        }
        let highlightPadding: CGFloat = 9
        let baseWidths = all.map { measuredWidth(of: $0, fontSize: baseFontSize, highlightPadding: highlightPadding) }
        var prefix: [CGFloat] = [0]
        for width in baseWidths { prefix.append(prefix[prefix.count - 1] + width) }
        let total = prefix[prefix.count - 1]

        var size = baseFontSize
        while size >= 22 {
            let scale = size / baseFontSize
            if all.count <= 2, total * scale <= maxWidth {
                return (size, [trimmed(all, leading: true, trailing: true)])
            }
            var bestIndex: Int?
            var bestScore = CGFloat.greatestFiniteMagnitude
            for split in 1..<all.count {
                let first = prefix[split] * scale
                let second = (total - prefix[split]) * scale
                guard first <= maxWidth, second <= maxWidth else { continue }
                let last = all[split - 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
                let preferred = last.hasSuffix(",") || last.hasSuffix("，") || last.hasSuffix("、")
                let score = abs(first - second) + (preferred ? 0 : 900)
                if score < bestScore {
                    bestScore = score
                    bestIndex = split
                }
            }
            if let split = bestIndex {
                let firstLine = trimmed(Array(all[0..<split]), leading: true, trailing: true)
                let secondLine = trimmed(Array(all[split...]), leading: true, trailing: true)
                return (size, [firstLine, secondLine])
            }
            size -= 1
        }
        return (22, [trimmed(all, leading: true, trailing: true)])
    }
}

private struct GlassTitle: View {
    let title: String
    let highlight: String
    let language: AppLanguage
    let isAccessibilitySize: Bool
    let reduceMotion: Bool

    @State private var circleProgress: CGFloat = 0

    private var baseFontSize: CGFloat {
        switch language {
        case .simplifiedChinese, .traditionalChinese, .japanese:
            46
        default:
            42
        }
    }

    var body: some View {
        if isAccessibilitySize {
            Text(title)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
        } else {
            let result = OnboardingTitleLayout.layout(
                title: title,
                highlight: highlight,
                maxWidth: 338,
                baseFontSize: baseFontSize
            )
            VStack(spacing: 2) {
                ForEach(Array(result.lines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        ForEach(Array(line.enumerated()), id: \.offset) { _, token in
                            if token.isHighlight {
                                Text(token.text)
                                    .font(.system(size: result.fontSize, weight: .heavy))
                                    .tracking(-result.fontSize * 0.02)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 2)
                                    .background {
                                        Ellipse()
                                            .trim(from: 0, to: reduceMotion ? 1 : circleProgress)
                                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
                                            .rotationEffect(.degrees(-3.5))
                                    }
                                    .rotationEffect(.degrees(-2))
                            } else {
                                Text(token.text)
                                    .font(.system(size: result.fontSize, weight: .heavy))
                                    .tracking(-result.fontSize * 0.02)
                            }
                        }
                    }
                }
            }
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .onAppear {
                guard !reduceMotion else {
                    circleProgress = 1
                    return
                }
                circleProgress = 0
                withAnimation(.easeOut(duration: 0.75).delay(0.22)) {
                    circleProgress = 1
                }
            }
        }
    }
}

// MARK: - 标题下方流动虚线轨迹（带小图标）

private struct GlassRouteDivider: View {
    let page: Int
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion)) { timeline in
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = proxy.size.height
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: width * 0.06, y: height * 0.66))
                        path.addCurve(
                            to: CGPoint(x: width * 0.94, y: height * 0.36),
                            control1: CGPoint(x: width * 0.36, y: height * 0.04),
                            control2: CGPoint(x: width * 0.64, y: height * 1.12)
                        )
                    }
                    .stroke(
                        Color.accentColor.opacity(0.5),
                        style: StrokeStyle(
                            lineWidth: 1.8,
                            lineCap: .round,
                            dash: [5, 7],
                            dashPhase: -CGFloat(time * 14)
                        )
                    )

                    Image(systemName: page == 2 ? "bell.fill" : (page == 1 ? "location.north.fill" : "figure.walk"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(6)
                        .glassEffect(.regular, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(colorScheme == .dark ? 0.4 : 0.9), lineWidth: 1))
                        .offset(
                            x: page == 0 ? -width * 0.16 : (page == 1 ? width * 0.08 : width * 0.24),
                            y: page == 0 ? -5 : 1
                        )
                }
            }
        }
    }
}

// MARK: - 简洁背景（纯色底 + 很轻的单色渐变 + 点阵底纹）

private struct GlassBackdrop: View {
    let page: Int
    let colorScheme: ColorScheme

    private var tint: Color {
        switch page {
        case 1: Color(red: 0.3, green: 0.5, blue: 1.0)
        case 2: Color(red: 0.52, green: 0.44, blue: 1.0)
        default: Color.accentColor
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color(.systemBackground)
                LinearGradient(
                    colors: [
                        tint.opacity(colorScheme == .dark ? 0.14 : 0.07),
                        Color.clear,
                    ],
                    startPoint: .top,
                    endPoint: .center
                )
                DottedField(colorScheme: colorScheme)
                    .frame(width: size.width, height: size.height)
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

/// 细点阵底纹：让留白有细节，不抢主体。
private struct DottedField: View {
    let colorScheme: ColorScheme

    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 22
            let columns = Int(size.width / spacing) + 1
            let rows = Int(size.height / spacing) + 1
            let baseOpacity = colorScheme == .dark ? 0.12 : 0.09
            for row in 0..<rows {
                for column in 0..<columns {
                    let x = CGFloat(column) * spacing + (row % 2 == 0 ? 0 : spacing * 0.5)
                    let y = CGFloat(row) * spacing
                    let fade = 1 - min(1, hypot((x - size.width / 2) / (size.width * 0.7), (y - size.height * 0.42) / (size.height * 0.55)))
                    let opacity = baseOpacity * max(0.15, fade)
                    let dot = Path(ellipseIn: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                    context.fill(dot, with: .color(Color.primary.opacity(opacity)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 主按钮：液态玻璃表面与按压回弹

private struct GlassActionButtonSurface: View {
    let colorScheme: ColorScheme

    var body: some View {
        Capsule(style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color.accentColor,
                        Color(red: 0.16, green: 0.42, blue: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.26), .white.opacity(0.04), .clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
    }
}

private struct GlassActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.955 : 1)
            .brightness(configuration.isPressed ? 0.05 : 0)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

// MARK: - 翻页涟漪（按下主按钮时从底部扩散）

private struct GlassTransitionWave: View {
    let progress: CGFloat
    let colorScheme: ColorScheme

    var body: some View {
        GeometryReader { proxy in
            let origin = CGPoint(x: proxy.size.width * 0.5, y: proxy.size.height + 16)
            let reach = hypot(proxy.size.width, proxy.size.height) * 1.1
            let eased = 1 - pow(1 - max(0, min(1, progress)), 2.4)
            let scale = 0.12 + eased * (reach * 2 / 120)
            ZStack {
                Circle()
                    .stroke(Color.accentColor.opacity(colorScheme == .dark ? 0.5 : 0.35), lineWidth: 3)
                    .frame(width: 120, height: 120)
                    .scaleEffect(scale)
                    .opacity(Double(1 - progress))
                    .position(origin)

                Circle()
                    .stroke(.white.opacity(colorScheme == .dark ? 0.22 : 0.55), lineWidth: 1.5)
                    .frame(width: 120, height: 120)
                    .scaleEffect(scale * 0.9)
                    .opacity(Double(1 - progress) * 0.9)
                    .position(origin)
            }
        }
    }
}
