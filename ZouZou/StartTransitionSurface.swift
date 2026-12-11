import SwiftUI
import UIKit

struct StartTransitionCapture {
    let image: UIImage
    /// The visible start button in app-window points, or nil if it could not be located.
    let source: CGRect?
    var windowBounds: CGRect { geometry.bounds }

    fileprivate let geometry: StartTransitionWindowGeometry
}

/// Attach with `.background { StartTransitionSurface(controller: controller) }` on ContentView.
/// Attach the `.source` role to the Start button itself (before footer padding) for a UIKit
/// measurement in the same window, including while the compact sheet is animating.
@MainActor
struct StartTransitionSurface: UIViewRepresentable {
    enum Role { case window, source }

    let controller: StartTransitionSurfaceController
    var role: Role = .window

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.connect(to: controller, role: role)
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.connect(to: controller, role: role)
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.disconnect()
    }

    final class AnchorView: UIView {
        private weak var controller: StartTransitionSurfaceController?
        private var role: Role = .window

        func connect(to controller: StartTransitionSurfaceController, role: Role) {
            guard self.controller !== controller || self.role != role else { return }
            disconnect()
            self.controller = controller
            self.role = role
            if window != nil { controller.attach(self, role: role) }
        }

        func disconnect() {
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
        }
    }
}

@MainActor
final class StartTransitionSurfaceController {
    private weak var windowAnchor: UIView?
    private weak var sourceAnchor: UIView?
    private var overlay: OverlayWindow?
    private var displayLink: CADisplayLink?
    private var isDismissing = false

    var isForegroundActive: Bool { windowAnchor?.window?.windowScene?.activationState == .foregroundActive }

    /// Call before mutating planner/sheet state, and only for the full-motion ripple.
    /// This renders the app window, including its presentation container, not separate
    /// system UI windows. The result is transient and never written to disk here.
    func capture(source: CGRect?) -> StartTransitionCapture? {
        guard !UIAccessibility.isReduceMotionEnabled,
              let (window, _, geometry) = currentSurface() else { return nil }

        let sourceInWindow = sourceFrame(in: window, fallback: source)
        let format = UIGraphicsImageRendererFormat()
        format.scale = geometry.scale
        format.opaque = window.isOpaque
        var complete = false
        let image = UIGraphicsImageRenderer(bounds: geometry.bounds, format: format).image { _ in
            complete = window.drawHierarchy(in: geometry.bounds, afterScreenUpdates: false)
        }
        guard complete else { return nil }
        return StartTransitionCapture(image: image, source: sourceInWindow, geometry: geometry)
    }

    /// Shows or updates SwiftUI content above native sheets, in a clear non-key window
    /// in the same scene. Pass the capture when displaying a snapshot to reject stale geometry.
    /// `onInvalidated` is called if the scene deactivates or the scene/window geometry changes.
    /// A pass-through overlay is decorative: it accepts neither touches nor accessibility focus.
    @discardableResult
    func present<Content: View>(
        capture: StartTransitionCapture? = nil,
        passThrough: Bool = false,
        onInvalidated: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> Bool {
        guard let (window, scene, geometry) = currentSurface(),
              capture.map({ $0.geometry == geometry }) ?? true else { return false }

        let root = AnyView(content().frame(maxWidth: .infinity, maxHeight: .infinity))
        if let overlay, !isDismissing, overlay.geometry == geometry {
            overlay.onInvalidated = onInvalidated
            overlay.configureInteraction(passThrough: passThrough)
            overlay.host.rootView = root
            return true
        }

        dismiss()
        let overlay = OverlayWindow(scene: scene, geometry: geometry, root: root)
        // Use the app window's placement, not a device-wide screen size. This also works in
        // a resizable scene. Keep the overlay just above the app, below system window levels.
        overlay.frame = window.frame
        overlay.windowLevel = UIWindow.Level(rawValue: window.windowLevel.rawValue + 1)
        overlay.onInvalidated = onInvalidated
        overlay.configureInteraction(passThrough: passThrough)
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
        // Visibility without makeKeyAndVisible keeps the app's status bar and responder chain.
        overlay.isHidden = false
        overlay.reportAccessibilityChange()
        return true
    }

    /// Dismiss explicitly on completion/cancel. An immediate dismissal also interrupts a fade.
    func dismiss(duration: TimeInterval = 0) {
        guard let overlay else { return }
        if duration > 0, !isDismissing {
            isDismissing = true
            overlay.configureInteraction(passThrough: true)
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
        case .window: windowAnchor = anchor
        case .source: sourceAnchor = anchor
        }
    }

    fileprivate func detach(_ anchor: UIView, role: StartTransitionSurface.Role) {
        switch role {
        case .window where windowAnchor === anchor:
            windowAnchor = nil
            // UIKit can detach this view during a SwiftUI update; end the logical
            // presentation on the main actor after that update, not from dismantle.
            let onInvalidated = overlay?.onInvalidated
            dismiss()
            Task { @MainActor in onInvalidated?() }
        case .source where sourceAnchor === anchor:
            sourceAnchor = nil
        default: break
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

    private func sourceFrame(in window: UIWindow, fallback: CGRect?) -> CGRect? {
        if let anchor = sourceAnchor, anchor.window === window {
            // Use both presentation layers, not a mix of model and presentation coordinates.
            let rect: CGRect
            if let visibleAnchor = anchor.layer.presentation(), let visibleWindow = window.layer.presentation() {
                rect = visibleAnchor.convert(visibleAnchor.bounds, to: visibleWindow)
            } else {
                rect = anchor.convert(anchor.bounds, to: window)
            }
            return Self.validSource(rect, in: window.bounds)
        }
        // SwiftUI `.global` is relative to a hosting root, not necessarily this UIWindow.
        // The app's inline (wide) root is window-aligned; never assume this for a presented
        // sheet. Without its `.source` anchor let the ripple choose its default origin.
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
        // A UIKit app window has a zero-based local coordinate space, matching the host
        // and renderer. Do not stretch or offset a capture from an invalid surface.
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
    private var checkSurface: ((CADisplayLink?) -> Void)?
    private var passThrough = false

    init(scene: UIWindowScene, geometry: StartTransitionWindowGeometry, root: AnyView) {
        self.geometry = geometry
        self.host = UIHostingController(rootView: root)
        super.init(windowScene: scene)
        backgroundColor = .clear
        isOpaque = false
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        rootViewController = host
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var canBecomeKey: Bool { false }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !passThrough else { return nil }
        return super.hitTest(point, with: event)
    }

    func configureInteraction(passThrough: Bool) {
        self.passThrough = passThrough
        isUserInteractionEnabled = !passThrough
        accessibilityElementsHidden = passThrough
        accessibilityViewIsModal = !passThrough
        host.view.accessibilityViewIsModal = !passThrough
    }

    func reportAccessibilityChange() {
        if !passThrough && UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    func monitor(_ check: @escaping (CADisplayLink?) -> Void) {
        checkSurface = check
        NotificationCenter.default.addObserver(self, selector: #selector(sceneWillDeactivate(_:)),
                                               name: UIScene.willDeactivateNotification, object: windowScene)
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
