@preconcurrency import CoreLocation
import Combine
import SwiftUI

/// 隐藏地图整屏：系统背景色 + 粒子 / 到点静态指针 + 提示条 + 通知说明卡。
/// 进入时不画路线、不播转向，只继续计时；到点提醒往回走。
struct HiddenMapStage: View {
    let navigation: NavigationController
    let reminder: HiddenMapReminderCoordinator
    /// 「设置时长」（秒）：提醒时刻 = 它的一半，夹在 [10 分钟, 时长 − 3 分钟]。
    let durationSeconds: TimeInterval
    /// 顶部安全区（status bar）：舞台在忽略安全区的图层里，用它把内容放回状态栏下。
    var topInset: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var particles: [HiddenMapParticle] = []
    @State private var isDue = false
    @State private var showsBanner = false
    @State private var showExplanation = false
    @State private var hapticTrigger = 0
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var headingProvider = HiddenMapHeadingProvider()
    /// 到点聚拢：每个点的起点、0…1 的进度，以及聚完没有。
    @State private var convergeStarts: [HiddenMapConvergence.Point] = []
    @State private var convergeProgress: Double = 0
    @State private var hasConverged = false
    @State private var convergeTask: Task<Void, Never>?
    /// #68 越靠近越明确：到点后按离出发点的距离分档；聚完之后换档时从旧轮廓平滑挪到新轮廓。
    @State private var proximityStage: HiddenMapProximity.Stage = .far
    @State private var arrowTargets: [HiddenMapConvergence.Point] = HiddenMapConvergence.targets
    /// 聚拢 / 换档共用的位置进度；样式（透明度、半径）只在首次聚拢时变化。
    @State private var styleProgress: Double = 0

    private var animates: Bool {
        HiddenMapScene.animates(reduceMotion: reduceMotion, lowPower: lowPower)
    }

    private var deadline: TimeInterval {
        HiddenMapReminder.deadlineSeconds(durationSeconds: durationSeconds)
    }

    private var bannerBody: String {
        HiddenMapReminder.bannerBody(durationSeconds: durationSeconds)
    }

    private var bannerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()

            VStack(spacing: 8) {
                stageVisual

                Text("自由走吧")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color(.label))
                Text("到点我会提醒你往回走。")
                    .font(.system(size: 15))
                    .foregroundStyle(Color(.secondaryLabel))

                if showExplanation {
                    HiddenMapPermissionCard(start: startReminder, skip: skipReminder)
                        .padding(.top, 8)
                }

                Spacer(minLength: 0)
            }
            .padding(.top, topInset + 44)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .top) {
            if showsBanner {
                HiddenMapBanner(bodyText: bannerBody)
                    .padding(.horizontal, 12)
                    .padding(.top, topInset + 8)
                    .transition(bannerTransition)
            }
        }
        .animation(isDueAnimation, value: showsBanner)
        .sensoryFeedback(.warning, trigger: hapticTrigger)
        .onChange(of: animates, initial: true) { _, _ in
            generateParticles()
        }
        .onChange(of: isDue) { _, due in
            guard due else { return }
            hapticTrigger += 1
            AccessibilityNotification.Announcement("该往回走了。\(bannerBody)").post()
            withAnimation(isDueAnimation) { showsBanner = true }
            // 提示条停留 8 秒后收起；指针继续留在屏幕上。
            Task {
                try? await Task.sleep(for: .seconds(8))
                withAnimation(.easeIn(duration: 0.25)) { showsBanner = false }
            }
            // 先定档再聚拢：首次聚拢直接落到当前档位的轮廓上。
            proximityStage = HiddenMapProximity.stage(distanceMeters: distanceToOrigin)
            beginDueVisual()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .task { await enterReminder() }
        .task { await watchForDue() }
        .task(id: isDue) { await watchProximity() }
        .onChange(of: proximityStage) { _, stage in
            restage(to: stage)
        }
        .onAppear {
            AccessibilityNotification.Announcement("隐藏地图，自由走，到点提醒往回走").post()
        }
        .onDisappear {
            convergeTask?.cancel()
            headingProvider.stop()
            Task { await reminder.leave() }
        }
    }

    private var isDueAnimation: Animation {
        reduceMotion ? .easeIn(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.78)
    }

    /// 没到点：粒子（减少动态 / 低电量时留白）；到点：聚拢成箭头后随朝向旋转。
    @ViewBuilder
    private var stageVisual: some View {
        if isDue, animates {
            HiddenMapArrowCanvas(
                starts: convergeStarts,
                targets: arrowTargets,
                progress: convergeProgress,
                styleProgress: styleProgress,
                rotation: hasConverged ? pointerRotation : 0
            )
            // 刻度环聚完才出现，首次聚拢的画面与 1.2 一致。
            .overlay {
                if hasConverged {
                    HiddenMapTickRing(stage: proximityStage)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: hasConverged)
        } else if isDue {
            // 减少动态 / 低电量：静态箭头按同一档收窄两翼，刻度环按同一档变密；换档直接切换、不做动画。
            HiddenMapArrowShape(outline: HiddenMapProximity.outline(for: proximityStage))
                .fill(Color(.secondaryLabel))
                .frame(width: 92, height: 92)
                .rotationEffect(.degrees(pointerRotation))
                .frame(width: HiddenMapScene.canvasSide, height: HiddenMapScene.canvasSide)
                .overlay { HiddenMapTickRing(stage: proximityStage) }
                .accessibilityHidden(true)
        } else if animates {
            HiddenMapParticleCanvas(particles: particles)
        } else {
            Color.clear
                .frame(width: HiddenMapScene.canvasSide, height: HiddenMapScene.canvasSide)
        }
    }

    /// 指针旋转角：箭头指向出发点，抵消手机朝向。
    private var pointerRotation: Double {
        guard let current = navigation.currentLocation, let origin = navigation.origin else {
            return HiddenMapGeometry.pointerRotation(bearing: 0, heading: headingProvider.heading)
        }
        let bearing = HiddenMapGeometry.bearing(
            fromLatitude: current.latitude, fromLongitude: current.longitude,
            toLatitude: origin.latitude, toLongitude: origin.longitude
        )
        return HiddenMapGeometry.pointerRotation(bearing: bearing, heading: headingProvider.heading)
    }

    /// 离出发点的直线距离；还没定位到时为 nil。
    private var distanceToOrigin: Double? {
        guard let current = navigation.currentLocation, let origin = navigation.origin else { return nil }
        return current.distance(to: origin)
    }

    /// 到点后每秒按当前定位刷新一次档位（定位本身不被观察，和到点检测一样轮询）。
    private func watchProximity() async {
        guard isDue else { return }
        while !Task.isCancelled {
            let stage = HiddenMapProximity.stage(distanceMeters: distanceToOrigin)
            if stage != proximityStage { proximityStage = stage }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// 换档：正常路径在聚完之后，把 40 个点从当前轮廓沿 easeOut 挪到新轮廓；
    /// 首次聚拢还没完成就先不动，聚完再补这一步，避免中途换目标让点跳一下。
    /// 静态降级没有点，只记下目标。
    private func restage(to stage: HiddenMapProximity.Stage) {
        let newTargets = HiddenMapConvergence.targets(for: stage)
        guard newTargets != arrowTargets else { return }
        guard animates else {
            arrowTargets = newTargets
            return
        }
        guard isDue, hasConverged else { return }
        // 从点此刻所在的位置起步：上一次换档还没走完也不会跳。
        convergeStarts = arrowTargets.indices.map { index in
            convergeStarts.indices.contains(index)
                ? HiddenMapConvergence.point(from: convergeStarts[index], to: arrowTargets[index], at: convergeProgress)
                : arrowTargets[index]
        }
        arrowTargets = newTargets
        runConvergence(onFinish: nil)
    }

    private var reminderContent: ReminderNotificationContent {
        ReminderNotificationContent(title: HiddenMapReminder.bannerTitle, body: bannerBody)
    }

    private var reminderDelay: TimeInterval {
        max(0, deadline - navigation.elapsedTime())
    }

    /// 进入隐藏地图：已授权就排定；未决定且没问过就出说明卡；被拒则只留提示条与震动。
    private func enterReminder() async {
        let outcome = await reminder.enter(delaySeconds: reminderDelay, content: reminderContent)
        showExplanation = (outcome == .needsExplanation)
    }

    private func startReminder() {
        showExplanation = false
        let delay = reminderDelay
        let content = reminderContent
        Task { await reminder.startAfterExplaining(delaySeconds: delay, content: content) }
    }

    private func skipReminder() {
        showExplanation = false
        reminder.skipExplaining()
    }

    /// 到点检测：每秒看一次已用时长，跨过提醒时刻就切静态指针。
    private func watchForDue() async {
        while !Task.isCancelled {
            if navigation.elapsedTime() >= deadline {
                isDue = true
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// 到点画面：正常路径把 40 个点从当前飘移位置聚成箭头（0.6 秒一次性动画），聚完才订阅朝向；
    /// 减少动态 / 低电量直接出静态箭头，不聚拢也不订阅朝向（保持原样）。
    private func beginDueVisual() {
        guard animates else {
            headingProvider.start()
            return
        }
        convergeStarts = HiddenMapConvergence.starts(
            for: particles, at: Date().timeIntervalSinceReferenceDate
        )
        arrowTargets = HiddenMapConvergence.targets(for: proximityStage)
        runConvergence {
            hasConverged = true
            headingProvider.start()
            // 聚拢途中换过档：补一次平滑换档。
            restage(to: proximityStage)
        }
    }

    /// 0.6 秒把点从 `convergeStarts` 挪到 `arrowTargets`；首次聚拢时样式跟着走，换档时样式保持聚完的样子。
    private func runConvergence(onFinish: (@MainActor () -> Void)?) {
        convergeProgress = 0
        let tracksStyle = !hasConverged
        convergeTask?.cancel()
        convergeTask = Task { @MainActor in
            let start = Date()
            while !Task.isCancelled {
                let progress = min(
                    1, Date().timeIntervalSince(start) / HiddenMapConvergence.duration
                )
                convergeProgress = progress
                if tracksStyle { styleProgress = progress }
                if progress >= 1 { break }
                try? await Task.sleep(for: .milliseconds(33))
            }
            guard !Task.isCancelled else { return }
            onFinish?()
        }
    }

    /// 粒子进入时随机一次并记住，不每帧重算；不画粒子时清空。
    private func generateParticles() {
        var generator = SystemRandomNumberGenerator()
        particles = HiddenMapScene.particles(
            reduceMotion: reduceMotion, lowPower: lowPower, using: &generator
        )
    }
}

/// 320×320 粒子画布：40 个点自下而上飘，6 秒一轮，30fps 封顶，两端各 1/6 渐隐。
struct HiddenMapParticleCanvas: View {
    let particles: [HiddenMapParticle]

    var body: some View {
        TimelineView(.animation(minimumInterval: HiddenMapScene.minimumFrameInterval)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, at: timeline.date)
            }
        }
        .frame(width: HiddenMapScene.canvasSide, height: HiddenMapScene.canvasSide)
        .background(
            // rgba(120,120,128,.06)：浅色下是一层很淡的灰，深色下自动变浅。
            Color(red: 120.0 / 255, green: 120.0 / 255, blue: 128.0 / 255)
                .opacity(HiddenMapScene.canvasBackgroundOpacity),
            in: RoundedRectangle(cornerRadius: 32, style: .continuous)
        )
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, at date: Date) {
        let elapsed = date.timeIntervalSinceReferenceDate
        let radius = HiddenMapScene.particleDiameter / 2
        let color = Color(.secondaryLabel)
        for particle in particles {
            let drift = HiddenMapScene.drift(of: particle, elapsed: elapsed)
            let rect = CGRect(
                x: size.width * drift.position.x - radius,
                y: size.height * drift.position.y - radius,
                width: HiddenMapScene.particleDiameter,
                height: HiddenMapScene.particleDiameter
            )
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(drift.opacity)))
        }
    }
}

/// 静态箭头：和聚拢后的 40 个点同一套归一化轮廓，收窄时只有两翼移动，箭杆宽度与长度不变。
private struct HiddenMapArrowShape: Shape {
    let outline: [HiddenMapConvergence.Point]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(outline.map {
            CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
        })
        path.closeSubpath()
        return path
    }
}

/// 到点后的箭头：40 个点从飘移位置聚拢到箭头轮廓上，聚完随朝向旋转、指向出发点。
struct HiddenMapArrowCanvas: View {
    /// 每个点的聚拢起点（画布 0…1）；缺项时直接落在目标点。
    let starts: [HiddenMapConvergence.Point]
    /// 当前档位的箭头轮廓目标点（40 个）。
    let targets: [HiddenMapConvergence.Point]
    /// 0…1 的位置进度。
    let progress: Double
    /// 0…1 的样式进度（透明度、半径）：首次聚拢时等于位置进度，之后保持 1。
    let styleProgress: Double
    /// 指针旋转角（度）：聚完前保持 0，聚完才跟随朝向。
    let rotation: Double

    var body: some View {
        Canvas { context, size in
            let radius = HiddenMapConvergence.radius(at: styleProgress)
            let opacity = HiddenMapConvergence.opacity(at: styleProgress)
            let color = Color(.secondaryLabel)
            for (index, target) in targets.enumerated() {
                let point = starts.indices.contains(index)
                    ? HiddenMapConvergence.point(from: starts[index], to: target, at: progress)
                    : target
                let rect = CGRect(
                    x: size.width * point.x - radius,
                    y: size.height * point.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
            }
        }
        .frame(width: HiddenMapScene.canvasSide, height: HiddenMapScene.canvasSide)
        .rotationEffect(.degrees(rotation))
        .background(
            // 和飘移画布同一块淡灰底；旋转只转点，不转背景。
            Color(red: 120.0 / 255, green: 120.0 / 255, blue: 128.0 / 255)
                .opacity(HiddenMapScene.canvasBackgroundOpacity),
            in: RoundedRectangle(cornerRadius: 32, style: .continuous)
        )
        .accessibilityHidden(true)
    }
}

/// 到点后的刻度环：一圈等距短刻度，越靠近出发点越密。只用系统次要文字色，不写数字、不用绿色，
/// 也不画同心环，和「查找」的绿底、同心环、距离读数拉开。刻度均匀分布，跟不跟随朝向看起来一样，所以不旋转。
struct HiddenMapTickRing: View {
    let stage: HiddenMapProximity.Stage

    var body: some View {
        Canvas { context, size in
            let count = HiddenMapProximity.tickCount(for: stage)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = min(size.width, size.height) / 2 - 10
            let length: CGFloat = 8
            var path = Path()
            for index in 0..<count {
                let angle = Double(index) / Double(count) * 2 * .pi
                let direction = CGPoint(x: sin(angle), y: -cos(angle))
                path.move(to: CGPoint(x: center.x + direction.x * outer, y: center.y + direction.y * outer))
                path.addLine(to: CGPoint(
                    x: center.x + direction.x * (outer - length),
                    y: center.y + direction.y * (outer - length)
                ))
            }
            context.stroke(
                path,
                with: .color(Color(.secondaryLabel).opacity(0.5)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
        }
        .frame(width: HiddenMapScene.canvasSide, height: HiddenMapScene.canvasSide)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 到点提示条：主句「该往回走了」，副句「已走 X 分钟，回到出发点约 Y 分钟。」
struct HiddenMapBanner: View {
    let bodyText: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(HiddenMapReminder.bannerTitle)
                    .font(.system(size: 15, weight: .semibold))
                Text(bodyText)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(HiddenMapReminder.bannerTitle)，\(bodyText)")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// 通知权限说明卡：一句人话 + 「开始」「先不用」。点「开始」才请求系统权限。
struct HiddenMapPermissionCard: View {
    let start: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("到点提醒需要通知权限，允许后锁屏也能收到。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("开始", action: start)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                Button("先不用", action: skip)
                    .buttonStyle(.bordered)
            }
            .font(.system(size: 15, weight: .semibold))
        }
        .padding(14)
        .background(
            Color(.secondarySystemBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .padding(.horizontal, 24)
    }
}

/// 手机朝向：只在到点后订阅，headingFilter 5° 减少回调。
@MainActor
@Observable
final class HiddenMapHeadingProvider: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var heading: Double = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 5
    }

    func start() {
        manager.startUpdatingHeading()
    }

    func stop() {
        manager.stopUpdatingHeading()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
    }
}
