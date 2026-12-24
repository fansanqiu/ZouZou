import Observation
import SwiftUI
import UIKit

/// 通用液态玻璃聚拢与蓝色粒子波浪过场的锚点标识。
enum LiquidGlassSweepID: Hashable, Sendable {
    case settingsStart
    case settingsBackCancel
    case navigationRefresh
    case custom(String)
}

/// 一次按下位置的共享存储：在 UIKit touchesBegan 时写入，Button action 触发时同步取出，
/// 避免依赖 SwiftUI @State 刷新时机或手势与 Button 的触发顺序。
@MainActor
final class SweepPressLocationTracker {
    private var location: CGPoint?

    func record(_ location: CGPoint) {
        self.location = location
    }

    func take() -> CGPoint? {
        defer { location = nil }
        return location
    }
}

/// 触发按钮异步任务的结果：决定聚拢满 `1.5s` 后是发射蓝色粒子波浪揭开新画面，还是在 `0.22s` 内平滑回弹释放。
enum LiquidGlassSweepOutcome: Equatable, Sendable {
    case reveal
    case release
}

/// 一轮液态玻璃过场的结束原因。
enum LiquidGlassSweepCompletion: Equatable, Sendable {
    case revealed
    case cancelled
    case released
    case invalidated
}

/// 顶层保留按钮与弱动态回退的可选高级配置。
/// 默认（`standard`）不擦除快照中的原按钮、也不叠加额外浮层按钮，按钮保持原有外观与尺寸随全局画面一同向内聚拢并起波。
@MainActor
struct LiquidGlassSweepOverlayOptions {
    var buttonDriver: LiquidGlassButtonDriver? = nil
    var erasesSourceFromSnapshot: Bool = false
    var holdsSourceClearOfWave: Bool = false
    var cancelAnchorID: AnyHashable? = nil
    var reducedMotionTitle: String? = nil
    var onWaveStart: (@MainActor (Date) -> Void)? = nil
    var language: AppLanguage = .system
    var locale: Locale? = nil

    static var standard: LiquidGlassSweepOverlayOptions {
        LiquidGlassSweepOverlayOptions()
    }

    static func heroActionButton(
        driver: LiquidGlassButtonDriver,
        cancelAnchorID: AnyHashable? = nil,
        reducedMotionTitle: String? = nil,
        onWaveStart: (@MainActor (Date) -> Void)? = nil,
        language: AppLanguage = .simplifiedChinese
    ) -> LiquidGlassSweepOverlayOptions {
        LiquidGlassSweepOverlayOptions(
            buttonDriver: driver,
            erasesSourceFromSnapshot: true,
            holdsSourceClearOfWave: true,
            cancelAnchorID: cancelAnchorID,
            reducedMotionTitle: reducedMotionTitle ?? StartTransitionView.planningTitle(in: language),
            onWaveStart: onWaveStart,
            language: language
        )
    }
}

/// 可复用于任意按钮的全屏液态聚拢 + 蓝色粒子折射波浪协调器：
/// 根节点挂一次 `.liquidGlassSweepRoot(coordinator)`，任意按钮使用 `LiquidGlassSweepButton`
/// 或 `.liquidGlassSweepSource(coordinator, id:)` + `coordinator.trigger(from:)` 即可获得完整过场特效。
@MainActor
@Observable
final class LiquidGlassSweepCoordinator {
    let surface = StartTransitionSurfaceController()

    private(set) var activeSourceID: AnyHashable?
    private(set) var activePresentation: StartTransitionPresentation?
    /// 正在由触感律动接管反馈的来源（含无覆盖层的缩短版路径），期间抑制旧的 `.success` / `.start` 触感。
    private(set) var activeHapticSourceID: AnyHashable?

    @ObservationIgnored private let haptics: StartTransitionHapticPlaying
    @ObservationIgnored private var driveTask: Task<Void, Never>?
    @ObservationIgnored private var hapticOwnershipToken = 0
    @ObservationIgnored private var workTask: Task<Void, Never>?
    @ObservationIgnored private var activeCancelHandler: (@MainActor () -> Void)?
    @ObservationIgnored private var activeCompletionHandler: (@MainActor (LiquidGlassSweepCompletion) -> Void)?
    @ObservationIgnored private var didPrepareReveal = false

    init(haptics: StartTransitionHapticPlaying? = nil) {
        self.haptics = haptics ?? StartTransitionHapticPlayer()
    }

    var isRunning: Bool {
        activePresentation != nil
    }

    var activeTransition: StartTransition? {
        activePresentation?.transition
    }

    func isActive(for id: AnyHashable) -> Bool {
        activePresentation != nil && activeSourceID == id
    }

    /// 当前是否由这轮过场的鼓点律动接管触感（包括无覆盖层的缩短版路径）。
    func ownsHaptics(for id: AnyHashable) -> Bool {
        activeHapticSourceID == id
    }

    /// 以 `sourceID` 所锚定的按钮上的按下位置为原点（未提供时回退按钮中心）启动一轮全屏液态内聚与彩色粒子折射波浪过场。
    /// 若当前已有过场在运行则返回 `false`；若系统开启了「减弱动态效果」且未配置 `reducedMotionTitle`，则直接在原位执行 `work`。
    @discardableResult
    func trigger(
        from sourceID: AnyHashable,
        fallbackSource: CGRect? = nil,
        focus: CGPoint? = nil,
        settleDelay: Duration = .milliseconds(32),
        overlayOptions: LiquidGlassSweepOverlayOptions = .standard,
        prepareReveal: (@MainActor () async -> Bool)? = nil,
        onCancel: (@MainActor () -> Void)? = nil,
        onComplete: (@MainActor (LiquidGlassSweepCompletion) -> Void)? = nil,
        work: @escaping @MainActor () async -> LiquidGlassSweepOutcome
    ) -> Bool {
        guard !isRunning else { return false }

        let startedAt = Date.now
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let capture = !reduceMotion
            ? surface.captureInitial(
                sourceID: sourceID,
                cancelID: overlayOptions.cancelAnchorID,
                fallbackSource: fallbackSource
            )
            : nil

        // 原位按钮在开启「减弱动态效果」或无可用窗口快照时，不弹全屏文字遮罩，直接执行原按钮逻辑，
        // 触感改用缩短版律动。
        if (reduceMotion || capture?.source == nil) && overlayOptions.reducedMotionTitle == nil {
            runInPlace(sourceID: sourceID, work: work, onComplete: onComplete)
            return true
        }

        let renderer: LiquidGlassSweepMetalRenderer?
        if let capture, let buttonRect = capture.source, let metalRenderer = LiquidGlassSweepMetalRenderer() {
            metalRenderer.configure(
                viewportSize: capture.windowBounds.size,
                scale: capture.scale,
                buttonRect: buttonRect,
                screenCornerRadius: capture.screenCornerRadius,
                oldImage: capture.image,
                erasesSourceFromSnapshot: overlayOptions.erasesSourceFromSnapshot,
                holdSourceClearOfWave: overlayOptions.holdsSourceClearOfWave,
                isLight: capture.isLight,
                focus: focus
            )
            renderer = metalRenderer
        } else {
            renderer = nil
        }

        let transition = StartTransition(
            reduceMotion: reduceMotion,
            captureAvailable: renderer != nil && capture?.source != nil,
            startedAt: startedAt
        )
        let presentation = StartTransitionPresentation(
            transition: transition,
            capture: capture,
            renderer: renderer,
            buttonDriver: overlayOptions.buttonDriver,
            onWavePulse: overlayOptions.onWaveStart,
            reducedMotionTitle: overlayOptions.reducedMotionTitle
        )

        let didPresent = surface.present(
            capture: transition.usesSweep ? capture : nil,
            interaction: .modal,
            onWaveTouchSkip: { [weak self, weak presentation] in
                guard let self, let presentation, self.activePresentation === presentation else { return }
                self.skipRunningWave(presentation)
            },
            onInvalidated: { [weak self, weak presentation] in
                guard let self, let presentation, self.activePresentation === presentation else { return }
                self.finish(presentation, reason: .invalidated, fadeOut: false)
            },
            content: {
                StartTransitionView(presentation: presentation) { [weak self] in
                    self?.cancel()
                }
                .environment(\.appLanguage, overlayOptions.language)
                .environment(\.locale, overlayOptions.locale ?? overlayOptions.language.locale)
            }
        )

        guard didPresent else {
            runInPlace(sourceID: sourceID, work: work, onComplete: onComplete)
            return false
        }

        activeSourceID = sourceID
        activeHapticSourceID = sourceID
        activePresentation = presentation
        activeCancelHandler = onCancel
        activeCompletionHandler = onComplete
        didPrepareReveal = false
        haptics.begin(reduced: !transition.usesSweep)

        workTask = Task { @MainActor [weak self, weak presentation] in
            let outcome = await work()
            guard !Task.isCancelled,
                  let self,
                  let presentation,
                  self.activePresentation === presentation,
                  presentation.transition.releaseReason == nil else { return }
            switch outcome {
            case .reveal:
                presentation.transition.routeReady(at: .now)
            case .release:
                self.beginRelease(presentation, reason: .failed, at: .now)
            }
        }

        driveTask = Task { @MainActor [weak self, weak presentation] in
            guard let self, let presentation else { return }
            await self.drive(
                presentation: presentation,
                settleDelay: settleDelay,
                prepareReveal: prepareReveal
            )
        }

        return true
    }

    /// 在等待聚拢期间取消当前过场：终止异步任务并在 `0.22s` 内平滑释放聚拢回弹。
    func cancel() {
        guard let presentation = activePresentation,
              !didPrepareReveal,
              presentation.transition.phase(at: .now) == .waiting else { return }
        workTask?.cancel()
        workTask = nil
        let cancelHandler = activeCancelHandler
        activeCancelHandler = nil
        cancelHandler?()
        beginRelease(presentation, reason: .cancelled, at: .now)
    }

    /// 在原位执行工作并播放缩短版触感律动（减弱动态效果或无覆盖层快照时）。
    private func runInPlace(
        sourceID: AnyHashable,
        work: @escaping @MainActor () async -> LiquidGlassSweepOutcome,
        onComplete: (@MainActor (LiquidGlassSweepCompletion) -> Void)?
    ) {
        hapticOwnershipToken += 1
        let token = hapticOwnershipToken
        activeHapticSourceID = sourceID
        haptics.begin(reduced: true)
        Task { @MainActor [weak self] in
            let outcome = await work()
            guard let self else {
                onComplete?(outcome == .reveal ? .revealed : .released)
                return
            }
            switch outcome {
            case .reveal: self.haptics.burst()
            case .release: self.haptics.close()
            }
            onComplete?(outcome == .reveal ? .revealed : .released)
            // 留出一次状态刷新，让随后触发的系统 `.start` 触感也被这轮律动接管。
            try? await Task.sleep(for: .milliseconds(120))
            if self.hapticOwnershipToken == token {
                self.activeHapticSourceID = nil
            }
        }
    }

    /// 统一进入释放回弹，并在真正开始回弹时播放快速收束小节拍。
    private func beginRelease(
        _ presentation: StartTransitionPresentation,
        reason: StartTransition.ReleaseReason,
        at time: Date
    ) {
        guard presentation.transition.releaseReason == nil else { return }
        let before = presentation.transition.phase(at: time)
        presentation.transition.beginRelease(reason, at: time)
        let after = presentation.transition.phase(at: time)
        if after != before, presentation.transition.releaseReason != nil {
            haptics.close()
        }
    }

    private func drive(
        presentation: StartTransitionPresentation,
        settleDelay: Duration,
        prepareReveal: (@MainActor () async -> Bool)?
    ) async {
        var didEnableTouchSkip = false
        var didTriggerBurst = false
        while !Task.isCancelled, activePresentation === presentation {
            let now = Date.now

            if presentation.transition.shouldMountNavigation(at: now),
               !didPrepareReveal,
               presentation.transition.releaseReason == nil {
                didPrepareReveal = true
                let ready = await (prepareReveal?() ?? true)
                guard !Task.isCancelled, activePresentation === presentation else { return }
                if !ready {
                    beginRelease(presentation, reason: .failed, at: .now)
                } else {
                    if presentation.transition.usesSweep, settleDelay > .zero {
                        try? await Task.sleep(for: settleDelay)
                        guard !Task.isCancelled, activePresentation === presentation else { return }
                    }
                    if let capture = presentation.capture,
                       let revealedImage = surface.captureRevealedWindow(matching: capture) {
                        presentation.renderer?.setRevealedImage(revealedImage)
                    }
                    presentation.transition.navigationPresented(at: .now)
                }
            }

            let phase = presentation.transition.phase(at: .now)
            switch phase {
            case .runningWave:
                if !didTriggerBurst {
                    didTriggerBurst = true
                    haptics.burst()
                }
                presentation.triggerWavePulseIfNeeded(at: .now)
                if !didEnableTouchSkip {
                    didEnableTouchSkip = true
                    surface.updateInteraction(.skipWavePassThrough)
                }
            case .entering:
                if !didTriggerBurst {
                    didTriggerBurst = true
                    haptics.burst()
                }
                let fadeOut = !presentation.transition.usesSweep
                finish(presentation, reason: .revealed, fadeOut: fadeOut)
                return
            case .cancelled:
                finish(presentation, reason: .cancelled, fadeOut: false)
                return
            case .failed:
                finish(presentation, reason: .released, fadeOut: false)
                return
            case .waiting, .snapping, .awaitingNavigation, .releasing:
                break
            }

            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    private func skipRunningWave(_ presentation: StartTransitionPresentation) {
        presentation.transition.skipWave(at: .now)
        finish(presentation, reason: .revealed, fadeOut: false)
    }

    private func finish(
        _ presentation: StartTransitionPresentation,
        reason: LiquidGlassSweepCompletion,
        fadeOut: Bool
    ) {
        guard activePresentation === presentation else { return }
        workTask?.cancel()
        workTask = nil
        driveTask?.cancel()
        driveTask = nil

        if fadeOut {
            presentation.frozenAt = .now
        }
        let completion = activeCompletionHandler
        activeCancelHandler = nil
        activeCompletionHandler = nil
        activeSourceID = nil
        activeHapticSourceID = nil
        activePresentation = nil
        haptics.stopSustained()

        surface.dismiss(duration: fadeOut ? StartTransition.fadeSeconds : 0)
        completion?(reason)
    }
}

/// 任意按钮的一站式液态聚拢 + 蓝色粒子波浪封装按钮：
/// 完全保留调用方传入的 `label`、尺寸与 `.buttonStyle(...)`（例如 `.buttonStyle(.glass)`），
/// 点击后以按钮自身为中心触发全屏液态向内吸入与蓝色粒子折射波浪揭开新画面。
struct LiquidGlassSweepButton<Label: View>: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.locale) private var locale
    @State private var pressTracker = SweepPressLocationTracker()
    let coordinator: LiquidGlassSweepCoordinator?
    let id: AnyHashable
    var settleDelay: Duration = .milliseconds(32)
    var prepareReveal: (@MainActor () async -> Bool)? = nil
    var onComplete: (@MainActor (LiquidGlassSweepCompletion) -> Void)? = nil
    let action: @MainActor () async -> LiquidGlassSweepOutcome
    @ViewBuilder let label: () -> Label

    init(
        coordinator: LiquidGlassSweepCoordinator?,
        id: some Hashable,
        settleDelay: Duration = .milliseconds(32),
        prepareReveal: (@MainActor () async -> Bool)? = nil,
        onComplete: (@MainActor (LiquidGlassSweepCompletion) -> Void)? = nil,
        action: @escaping @MainActor () async -> LiquidGlassSweepOutcome,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.coordinator = coordinator
        self.id = AnyHashable(id)
        self.settleDelay = settleDelay
        self.prepareReveal = prepareReveal
        self.onComplete = onComplete
        self.action = action
        self.label = label
    }

    var body: some View {
        Button {
            let focus = pressTracker.take()
            if let coordinator {
                coordinator.trigger(
                    from: id,
                    focus: focus,
                    settleDelay: settleDelay,
                    overlayOptions: LiquidGlassSweepOverlayOptions(language: language, locale: locale),
                    prepareReveal: prepareReveal,
                    onComplete: onComplete,
                    work: action
                )
            } else {
                Task { @MainActor in
                    let outcome = await action()
                    onComplete?(outcome == .reveal ? .revealed : .released)
                }
            }
        } label: {
            label()
        }
        .liquidGlassSweepSource(coordinator, id: id, onPress: { pressTracker.record($0) })
    }
}

extension View {
    /// 在根窗口视图挂一次，供所有 `LiquidGlassSweepButton` / `.liquidGlassSweepSource` 共享窗口坐标与独立过场窗口。
    func liquidGlassSweepRoot(_ coordinator: LiquidGlassSweepCoordinator) -> some View {
        background {
            StartTransitionSurface(controller: coordinator.surface, role: .window)
        }
    }

    /// 将任意自定义手势按钮或视图标记为液态玻璃聚拢与彩色粒子波浪的发射源；
    /// `onPress` 在窗口层捕获按下位置，不依赖 SwiftUI Button 与手势的触发顺序。
    func liquidGlassSweepSource(
        _ coordinator: LiquidGlassSweepCoordinator?,
        id: some Hashable,
        onPress: ((CGPoint) -> Void)? = nil
    ) -> some View {
        background {
            if let coordinator {
                StartTransitionSurface(
                    controller: coordinator.surface,
                    role: .sourceID(AnyHashable(id)),
                    onPress: onPress
                )
            }
        }
    }

    /// 将任意返回/取消按钮标记为聚拢等待期可点击的平滑取消源。
    func liquidGlassSweepCancelSource(_ coordinator: LiquidGlassSweepCoordinator?, id: some Hashable) -> some View {
        background {
            if let coordinator {
                StartTransitionSurface(controller: coordinator.surface, role: .cancelID(AnyHashable(id)))
            }
        }
    }
}
