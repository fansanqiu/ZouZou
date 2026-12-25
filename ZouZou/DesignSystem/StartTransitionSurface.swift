import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct StartTransitionCapture {
    let image: UIImage
    let source: CGRect?
    let backButton: CGRect?
    let screenCornerRadius: Double
    let isLight: Bool
    var windowBounds: CGRect { geometry.bounds }
    var scale: CGFloat { geometry.scale }

    fileprivate let geometry: StartTransitionWindowGeometry
}

enum StartTransitionOverlayInteraction: Equatable {
    /// Absorbs touches across the window; SwiftUI buttons inside the overlay (e.g. `<` back cancel) remain interactive.
    case modal
    /// Passes the touch straight through to the live Navigation window underneath and triggers immediate wave dismissal.
    case skipWavePassThrough
    /// Completely non-interactive decorative layer.
    case passThrough
}

/// 窗口层记录按下位置：在 touchesBegan 立刻回调并自行失败，不参与手势竞争，不会影响 SwiftUI Button 的点击。
private final class SweepPressRecognizer: UIGestureRecognizer {
    var onPress: ((CGPoint) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if let touch = touches.first, let view {
            onPress?(touch.location(in: view))
        }
        state = .failed
    }
}

/// 解析过场使用的屏幕圆角：优先读取系统暴露的 displayCornerRadius（不同 iPhone / iPad 机型圆角不同），
/// 读不到时退回底部安全区启发值，并限制不超过视口短边的一半。
enum TransitionScreenCornerRadius {
    static func resolve(reported: Double?, viewport: CGSize, bottomSafeArea: CGFloat) -> Double {
        if let reported, reported.isFinite, reported > 0 {
            return min(reported, Double(min(viewport.width, viewport.height)) * 0.5)
        }
        return bottomSafeArea > 0 ? 55.0 : 0.0
    }

    @MainActor
    static func current(for window: UIWindow) -> Double {
        let reported = reportedCornerRadius(in: window.traitCollection)
            ?? window.windowScene.flatMap { reportedCornerRadius(in: $0.screen.traitCollection) }
        return resolve(
            reported: reported,
            viewport: window.bounds.size,
            bottomSafeArea: window.safeAreaInsets.bottom
        )
    }

    private static func reportedCornerRadius(in traits: UITraitCollection) -> Double? {
        let key = "displayCornerRadius"
        guard traits.responds(to: NSSelectorFromString(key)),
              let value = traits.value(forKey: key) as? NSNumber else { return nil }
        return value.doubleValue
    }
}

/// Anchors views in the main app `UIWindow` so snapshots and button frames share exact zero-based window coordinates,
/// even when `SportSettingsView` is presented inside a UIKit sheet.
@MainActor
struct StartTransitionSurface: UIViewRepresentable {
    enum Role: Equatable {
        case window
        case sourceID(AnyHashable)
        case cancelID(AnyHashable)
    }

    static let defaultSourceKey = AnyHashable("__default_sweep_source__")
    static let defaultCancelKey = AnyHashable("__default_sweep_cancel__")

    let controller: StartTransitionSurfaceController
    var role: Role = .window
    var onPress: ((CGPoint) -> Void)? = nil

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.onPress = onPress
        view.connect(to: controller, role: role)
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.onPress = onPress
        view.connect(to: controller, role: role)
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.disconnect()
    }

    final class AnchorView: UIView {
        private weak var controller: StartTransitionSurfaceController?
        private var role: Role = .window
        private var pressRecognizer: SweepPressRecognizer?
        var onPress: ((CGPoint) -> Void)?

        func connect(to controller: StartTransitionSurfaceController, role: Role) {
            guard self.controller !== controller || self.role != role else {
                updatePressRecognizer()
                return
            }
            disconnect()
            self.controller = controller
            self.role = role
            if window != nil { controller.attach(self, role: role) }
            updatePressRecognizer()
        }

        func disconnect() {
            removePressRecognizer()
            controller?.detach(self, role: role)
            controller = nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                controller?.attach(self, role: role)
            } else {
                controller?.detach(self, role: role)
            }
            updatePressRecognizer()
        }

        private func updatePressRecognizer() {
            guard case .sourceID = role, let window else {
                removePressRecognizer()
                return
            }
            if let pressRecognizer, pressRecognizer.view === window { return }
            removePressRecognizer()
            let recognizer = SweepPressRecognizer()
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.onPress = { [weak self] location in
                guard let self, let window = self.window else { return }
                let frame = self.convert(self.bounds, to: window)
                guard frame.contains(location) else { return }
                self.onPress?(location)
            }
            window.addGestureRecognizer(recognizer)
            pressRecognizer = recognizer
        }

        private func removePressRecognizer() {
            if let pressRecognizer {
                pressRecognizer.view?.removeGestureRecognizer(pressRecognizer)
                self.pressRecognizer = nil
            }
        }
    }
}

@MainActor
final class StartTransitionSurfaceController {
    private struct WeakAnchor {
        weak var view: UIView?
    }

    private weak var windowAnchor: UIView?
    private var sourceAnchors: [AnyHashable: WeakAnchor] = [:]
    private var cancelAnchors: [AnyHashable: WeakAnchor] = [:]
    private var overlay: OverlayWindow?
    private var displayLink: CADisplayLink?
    private var isDismissing = false

    /// Captures the full app window (MapKit + floating buttons + any presented UIKit sheet)
    /// and exact window-space button frames for `sourceID` (and optional `cancelID`) before mutating state.
    func captureInitial(
        sourceID: AnyHashable = StartTransitionSurface.defaultSourceKey,
        cancelID: AnyHashable? = StartTransitionSurface.defaultCancelKey,
        fallbackSource: CGRect? = nil
    ) -> StartTransitionCapture? {
        guard !UIAccessibility.isReduceMotionEnabled,
              let (window, _, geometry) = currentSurface() else { return nil }

        let sourceView = sourceAnchors[sourceID]?.view
        let cancelView = cancelID.flatMap { cancelAnchors[$0]?.view }
        let sourceInWindow = anchorFrame(sourceView, in: window, fallback: fallbackSource)
        let backInWindow = anchorFrame(cancelView, in: window, fallback: nil)
        guard let image = renderWindowImage(window: window, geometry: geometry) else { return nil }
        let cornerRadius = TransitionScreenCornerRadius.current(for: window)
        return StartTransitionCapture(
            image: image,
            source: sourceInWindow,
            backButton: backInWindow,
            screenCornerRadius: cornerRadius,
            isLight: window.traitCollection.userInterfaceStyle == .light,
            geometry: geometry
        )
    }

    /// Captures the live underlying app window (after Navigation has mounted underneath `OverlayWindow`).
    /// Because `OverlayWindow` is a separate `UIWindow`, `window.drawHierarchy` captures only the clean Navigation screen!
    func captureRevealedWindow(matching initial: StartTransitionCapture) -> UIImage? {
        guard let (window, _, geometry) = currentSurface(),
              geometry == initial.geometry else { return nil }
        return renderWindowImage(window: window, geometry: geometry, afterScreenUpdates: true)
    }

    private func renderWindowImage(
        window: UIWindow,
        geometry: StartTransitionWindowGeometry,
        afterScreenUpdates: Bool = false
    ) -> UIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = geometry.scale
        format.opaque = true
        var complete = false
        let image = UIGraphicsImageRenderer(bounds: geometry.bounds, format: format).image { ctx in
            let bg = UIColor.systemBackground.resolvedColor(with: window.traitCollection)
            bg.setFill()
            ctx.fill(geometry.bounds)
            complete = window.drawHierarchy(in: geometry.bounds, afterScreenUpdates: afterScreenUpdates)
        }
        return complete ? image : nil
    }

    @discardableResult
    func present<Content: View>(
        capture: StartTransitionCapture? = nil,
        interaction: StartTransitionOverlayInteraction = .modal,
        onWaveTouchSkip: (() -> Void)? = nil,
        onInvalidated: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> Bool {
        guard let (window, scene, geometry) = currentSurface(),
              capture.map({ $0.geometry == geometry }) ?? true else { return false }

        let root = AnyView(content().frame(maxWidth: .infinity, maxHeight: .infinity))
        if let overlay, !isDismissing, overlay.geometry == geometry {
            overlay.onInvalidated = onInvalidated
            overlay.onWaveTouchSkip = onWaveTouchSkip
            overlay.configureInteraction(interaction)
            overlay.host.rootView = root
            return true
        }

        dismiss()
        let overlay = OverlayWindow(scene: scene, geometry: geometry, root: root)
        overlay.frame = window.frame
        overlay.windowLevel = UIWindow.Level(rawValue: window.windowLevel.rawValue + 1)
        overlay.onInvalidated = onInvalidated
        overlay.onWaveTouchSkip = onWaveTouchSkip
        overlay.configureInteraction(interaction)
        guard geometry.matchesPlacement(of: overlay, in: scene) else { return false }

        self.overlay = overlay
        overlay.monitor { [weak self, weak overlay] link in
            guard let self, let overlay else {
                link?.invalidate()
                return
            }
            guard link != nil, let (_, scene, current) = self.currentSurface(),
                  current == geometry, geometry.matchesPlacement(of: overlay, in: scene) else {
                self.invalidateOverlay()
                return
            }
        }
        displayLink = overlay.startDisplayLink()
        overlay.isHidden = false
        overlay.reportAccessibilityChange()
        return true
    }

    /// Immediately clears any presented planner sheet beneath the opaque `OverlayWindow`
    /// and waits until UIKit finishes clearing `presentedViewController` so `navigationPanelSheet` can mount cleanly.
    func dismissPresentedSheetImmediatelyIfNeeded() async {
        guard let window = windowAnchor?.window,
              let root = window.rootViewController,
              root.presentedViewController != nil else { return }
        if !(root.presentedViewController?.isBeingDismissed ?? false) {
            root.dismiss(animated: false)
        }
        let deadline = Date.now.addingTimeInterval(0.15)
        while root.presentedViewController != nil, !Task.isCancelled, Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    func updateInteraction(_ interaction: StartTransitionOverlayInteraction) {
        overlay?.configureInteraction(interaction)
    }

    func dismiss(duration: TimeInterval = 0) {
        guard let overlay else { return }
        if duration > 0, !isDismissing {
            isDismissing = true
            overlay.configureInteraction(.passThrough)
            UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut]) {
                overlay.host.view.alpha = 0
            } completion: { [weak self, weak overlay] _ in
                guard let self, let overlay, self.overlay === overlay else { return }
                self.dismiss()
            }
        } else if duration <= 0 {
            displayLink?.invalidate()
            displayLink = nil
            overlay.stopMonitoring()
            self.overlay = nil
            isDismissing = false
            overlay.isHidden = true
            overlay.rootViewController = nil
            overlay.reportAccessibilityChange()
        }
    }

    fileprivate func attach(_ anchor: UIView, role: StartTransitionSurface.Role) {
        switch role {
        case .window:
            windowAnchor = anchor
        case .sourceID(let id):
            sourceAnchors[id] = WeakAnchor(view: anchor)
        case .cancelID(let id):
            cancelAnchors[id] = WeakAnchor(view: anchor)
        }
    }

    fileprivate func detach(_ anchor: UIView, role: StartTransitionSurface.Role) {
        switch role {
        case .window where windowAnchor === anchor:
            windowAnchor = nil
            let onInvalidated = overlay?.onInvalidated
            dismiss()
            Task { @MainActor in onInvalidated?() }
        case .sourceID(let id):
            if sourceAnchors[id]?.view === anchor {
                sourceAnchors.removeValue(forKey: id)
            }
        case .cancelID(let id):
            if cancelAnchors[id]?.view === anchor {
                cancelAnchors.removeValue(forKey: id)
            }
        default:
            break
        }
    }

    private func invalidateOverlay() {
        let onInvalidated = overlay?.onInvalidated
        dismiss()
        onInvalidated?()
    }

    private func currentSurface() -> (UIWindow, UIWindowScene, StartTransitionWindowGeometry)? {
        guard let window = windowAnchor?.window, !window.isHidden, window.alpha > 0,
              let scene = window.windowScene, scene.activationState == .foregroundActive,
              let geometry = StartTransitionWindowGeometry(window: window, scene: scene) else { return nil }
        return (window, scene, geometry)
    }

    private func anchorFrame(_ anchor: UIView?, in window: UIWindow, fallback: CGRect?) -> CGRect? {
        if let anchor, anchor.window === window {
            let rect: CGRect
            if let visibleAnchor = anchor.layer.presentation(), let visibleWindow = window.layer.presentation() {
                rect = visibleAnchor.convert(visibleAnchor.bounds, to: visibleWindow)
            } else {
                rect = anchor.convert(anchor.bounds, to: window)
            }
            return Self.validSource(rect, in: window.bounds)
        }
        guard window.rootViewController?.presentedViewController == nil, let fallback else { return nil }
        return Self.validSource(fallback, in: window.bounds)
    }

    private static func validSource(_ rect: CGRect, in bounds: CGRect) -> CGRect? {
        guard rect.isFiniteAndNonempty, bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else { return nil }
        return rect
    }
}

private struct StartTransitionWindowGeometry: Equatable {
    let windowID: ObjectIdentifier
    let sceneID: ObjectIdentifier
    let bounds: CGRect
    let frameInScene: CGRect
    let orientation: UIInterfaceOrientation
    let scale: CGFloat

    @MainActor
    init?(window: UIWindow, scene: UIWindowScene) {
        let coordinateSpace = scene.effectiveGeometry.coordinateSpace
        let bounds = window.bounds
        let frame = window.convert(bounds, to: coordinateSpace)
        let scale = window.traitCollection.displayScale
        guard bounds.isFiniteAndNonempty, bounds.origin == .zero, frame.isFiniteAndNonempty,
              scale.isFinite, scale > 0 else { return nil }
        self.windowID = ObjectIdentifier(window)
        self.sceneID = ObjectIdentifier(scene)
        self.bounds = bounds
        self.frameInScene = frame
        self.orientation = scene.effectiveGeometry.interfaceOrientation
        self.scale = scale
    }

    @MainActor
    func matchesPlacement(of overlay: UIWindow, in scene: UIWindowScene) -> Bool {
        overlay.bounds == bounds
            && overlay.convert(overlay.bounds, to: scene.effectiveGeometry.coordinateSpace) == frameInScene
    }
}

private extension CGRect {
    var isFiniteAndNonempty: Bool {
        !isEmpty && origin.x.isFinite && origin.y.isFinite && width.isFinite && height.isFinite
    }
}

@MainActor
private final class OverlayWindow: UIWindow {
    let geometry: StartTransitionWindowGeometry
    let host: UIHostingController<AnyView>
    var onInvalidated: (() -> Void)?
    var onWaveTouchSkip: (() -> Void)?
    private var checkSurface: ((CADisplayLink?) -> Void)?
    private var interaction: StartTransitionOverlayInteraction = .modal
    private var didTriggerTouchSkip = false

    init(scene: UIWindowScene, geometry: StartTransitionWindowGeometry, root: AnyView) {
        self.geometry = geometry
        self.host = UIHostingController(rootView: root)
        super.init(windowScene: scene)
        backgroundColor = .clear
        isOpaque = false
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        host.sizingOptions = []
        rootViewController = host
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        switch interaction {
        case .passThrough:
            return nil
        case .skipWavePassThrough:
            if !didTriggerTouchSkip, event?.type == .touches || event == nil {
                didTriggerTouchSkip = true
                let callback = onWaveTouchSkip
                Task { @MainActor in callback?() }
            }
            return nil
        case .modal:
            return super.hitTest(point, with: event)
        }
    }

    func configureInteraction(_ mode: StartTransitionOverlayInteraction) {
        if interaction != mode {
            interaction = mode
            if mode != .skipWavePassThrough {
                didTriggerTouchSkip = false
            }
        }
        let pass = (mode != .modal)
        isUserInteractionEnabled = (mode != .passThrough)
        accessibilityElementsHidden = pass
        accessibilityViewIsModal = !pass
        host.view.accessibilityViewIsModal = !pass
    }

    func reportAccessibilityChange() {
        if interaction == .modal && UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    func monitor(_ check: @escaping (CADisplayLink?) -> Void) {
        checkSurface = check
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sceneWillDeactivate(_:)),
            name: UIScene.willDeactivateNotification,
            object: windowScene
        )
    }

    func startDisplayLink() -> CADisplayLink {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        return link
    }

    func stopMonitoring() {
        NotificationCenter.default.removeObserver(self, name: UIScene.willDeactivateNotification, object: windowScene)
        checkSurface = nil
    }

    @objc private func tick(_ link: CADisplayLink) { checkSurface?(link) }
    @objc private func sceneWillDeactivate(_ notification: Notification) { checkSurface?(nil) }
}
