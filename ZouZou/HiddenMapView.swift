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
            headingProvider.start()
            AccessibilityNotification.Announcement("该往回走了。\(bannerBody)").post()
            withAnimation(isDueAnimation) { showsBanner = true }
            // 提示条停留 8 秒后收起；指针继续留在屏幕上。
            Task {
                try? await Task.sleep(for: .seconds(8))
                withAnimation(.easeIn(duration: 0.25)) { showsBanner = false }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .task { await enterReminder() }
        .task { await watchForDue() }
        .onAppear {
            AccessibilityNotification.Announcement("隐藏地图，自由走，到点提醒往回走").post()
        }
        .onDisappear {
            headingProvider.stop()
            Task { await reminder.leave() }
        }
    }

    private var isDueAnimation: Animation {
        reduceMotion ? .easeIn(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.78)
    }

    /// 没到点：粒子（减少动态 / 低电量时留白）；到点：静态指针指向出发点。
    @ViewBuilder
    private var stageVisual: some View {
        if isDue {
            Image(systemName: "location.north.fill")
                .font(.system(size: 92, weight: .semibold))
                .foregroundStyle(Color(.secondaryLabel))
                .rotationEffect(.degrees(pointerRotation))
                .frame(width: HiddenMapScene.canvasSide, height: HiddenMapScene.canvasSide)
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
            let cycles = elapsed / HiddenMapScene.cycleSeconds * particle.speedFactor
            let progress = (cycles + particle.y).truncatingRemainder(dividingBy: 1)
            let y = size.height * (1 - progress)
            let wobble = sin(progress * 2 * .pi + particle.phase) * 8
            let x = size.width * particle.x + wobble
            // 两端各 1/6 行程线性降到 0。
            let edge = min(progress, 1 - progress) / (1.0 / 6.0)
            let opacity = HiddenMapScene.peakOpacity * max(0, min(1, edge))
            let rect = CGRect(
                x: x - radius, y: y - radius,
                width: HiddenMapScene.particleDiameter, height: HiddenMapScene.particleDiameter
            )
            context.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
        }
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
