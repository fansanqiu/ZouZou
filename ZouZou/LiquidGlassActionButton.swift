import Observation
import SwiftUI
import UIKit

/// 运动设置「开始」按钮的两个状态（仅居中文字，无图标）。
enum LiquidGlassActionState: Equatable, Sendable {
    case idle
    case pending

    var title: String {
        switch self {
        case .idle: "开始"
        case .pending: "规划中"
        }
    }
}

/// Analytical damped harmonic oscillator ported 1:1 from engine.ts `stepSpring`.
struct LiquidGlassSpring: Equatable, Sendable {
    var x: Double
    var v: Double = 0

    mutating func step(to target: Double, omega: Double, zeta: Double, dt: Double) -> Bool {
        guard dt > 0 else { return !isSettled(at: target) }
        let d = x - target
        if zeta > 0.9995 {
            let b = v + omega * d
            let e = exp(-omega * dt)
            x = target + (d + b * dt) * e
            v = (v - omega * b * dt) * e
        } else {
            let wd = omega * sqrt(max(1e-6, 1 - zeta * zeta))
            let b = (v + zeta * omega * d) / wd
            let e = exp(-zeta * omega * dt)
            let c = cos(wd * dt)
            let s = sin(wd * dt)
            let dx = (d * c + b * s) * e
            x = target + dx
            v = e * wd * (b * c - d * s) - zeta * omega * dx
        }
        if isSettled(at: target) {
            x = target
            v = 0
            return false
        }
        return true
    }

    func isSettled(at target: Double) -> Bool {
        let scale = max(1.0, abs(target))
        return abs(x - target) < 5e-4 * scale && abs(v) < 0.005 * scale
    }
}

/// Cubic-bezier solver and per-character blur-in curve ported 1:1 from glass-action-button.tsx (`data-glass-tempo="quick"`).
enum LiquidGlassLetterMotion {
    static let duration: Double = 0.25
    static let stagger: Double = 0.01
    static let reducedFadeDuration: Double = 0.15
    static let maxBlurRadius: Double = 10.0

    struct Sample: Equatable, Sendable {
        let opacity: Double
        let blurRadius: Double
        let brightness: Double
    }

    static func cubicBezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, at x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func b(_ s: Double, _ a: Double, _ c: Double) -> Double {
            let r = 1 - s
            return 3 * r * r * s * a + 3 * r * s * s * c + s * s * s
        }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) * 0.5
            if b(mid, x1, x2) < x {
                lo = mid
            } else {
                hi = mid
            }
        }
        return b((lo + hi) * 0.5, y1, y2)
    }

    static func quickEase(_ t: Double) -> Double {
        cubicBezier(0.23, 1.0, 0.32, 1.0, at: t)
    }

    static func entranceDuration(characterCount: Int) -> Double {
        duration + stagger * Double(max(0, characterCount - 1))
    }

    static func sample(characterIndex: Int, elapsed: Double, animated: Bool, reduceMotion: Bool) -> Sample {
        guard animated else {
            return Sample(opacity: 1, blurRadius: 0, brightness: 1)
        }
        if reduceMotion {
            let t = min(1, max(0, elapsed / reducedFadeDuration))
            let easeOut = 1 - pow(1 - t, 2)
            return Sample(opacity: easeOut, blurRadius: 0, brightness: 1)
        }
        let local = (elapsed - Double(characterIndex) * stagger) / duration
        let p = quickEase(min(1, max(0, local)))
        return Sample(
            opacity: p,
            blurRadius: maxBlurRadius * (1 - p),
            brightness: p
        )
    }
}

/// Exact physics state for one tinted `#0a6cff` Liquid Glass capsule button (`engine.ts` + `glass-layer.tsx`).
struct LiquidGlassButtonPhysics: Equatable, Sendable {
    static let designHeight: Double = 120.0
    static let pressScale: Double = 1.08
    static let hoverScale: Double = 1.04
    static let maxGrowPx: Double = 6.0
    static let hoverGrow: Double = 0.08
    static let successWait: Double = 0.6

    // Tinted #0a6cff in sRGB [0..1].
    static let tintSRGB: SIMD3<Float> = SIMD3(10.0 / 255.0, 108.0 / 255.0, 1.0)

    var press = LiquidGlassSpring(x: 0)
    var growX = LiquidGlassSpring(x: 0)
    var growY = LiquidGlassSpring(x: 0)
    var scale = LiquidGlassSpring(x: 1)

    // LIGHT (held touch white light pool)
    var lightGlow = LiquidGlassSpring(x: 0)
    var lightX: Double = 0
    var lightY: Double = 0

    // GLOW (press & pulse luminance lift)
    var flashGlow = LiquidGlassSpring(x: 0)
    var flashSpread = LiquidGlassSpring(x: 0)
    var flashX: Double = 0
    var flashY: Double = 0
    var flashHold: Double = 0
    var flashLevel: Double = 0

    // PULL (rubber-band follow & gel release)
    var pullX = LiquidGlassSpring(x: 0)
    var pullY = LiquidGlassSpring(x: 0)
    var touchStart: CGPoint?
    var touchCurrent: CGPoint?

    // PULSE (route ready / wave launch swell & --glass-bend stretch)
    var settle: Double = 0
    var bend: Double = 0
    var bendFrom: Double = 0

    var isPressed = false

    static func rubberBand(offset: Double, limit: Double, resistance: Double = 0.55) -> Double {
        guard limit > 0 else { return 0 }
        let sign = offset < 0 ? -1.0 : 1.0
        return sign * limit * (1.0 - 1.0 / ((abs(offset) * resistance) / limit + 1.0))
    }

    static func maxScale(width: Double) -> Double {
        1.0 + (2.0 * maxGrowPx) / max(width, 1.0)
    }

    mutating func pointerDown(at point: CGPoint, in size: CGSize) {
        isPressed = true
        touchStart = point
        touchCurrent = point
        let cx = Double(size.width) * 0.5
        let cy = Double(size.height) * 0.5
        let lx = min(max(Double(point.x) - cx, -cx), cx)
        let ly = min(max(Double(point.y) - cy, -cy), cy)
        lightX = lx
        lightY = ly
        triggerFlash(x: lx, y: ly, size: size)
    }

    mutating func pointerMoved(to point: CGPoint) {
        guard isPressed else { return }
        touchCurrent = point
    }

    mutating func pointerUp() {
        isPressed = false
        touchStart = nil
        touchCurrent = nil
    }

    mutating func triggerPulse(characterCount: Int, size: CGSize) {
        // Swells as if hovered & pressed, stretches content, and lights from the center (engine.light).
        let entrance = LiquidGlassLetterMotion.entranceDuration(characterCount: characterCount)
        settle = entrance + Self.successWait
        growX.v += 24.0
        growY.v += 20.0
        triggerFlash(x: 0, y: 0, size: size)
    }

    mutating func triggerFlash(x: Double, y: Double, size: CGSize) {
        if flashGlow.x < 0.08 {
            flashSpread = LiquidGlassSpring(x: 0, v: 0)
        }
        flashX = x
        flashY = y
        flashLevel = min(max(flashGlow.x, 0) + 1.0, 3.0)
        flashHold = 0.2
    }

    /// Advances all springs by `dt` seconds. Returns true while any spring or timer is still active.
    @discardableResult
    mutating func step(dt rawDt: Double, size: CGSize, reduceMotion: Bool) -> Bool {
        let w = max(Double(size.width), 1.0)
        let h = max(Double(size.height), 1.0)
        if reduceMotion {
            press = LiquidGlassSpring(x: 0)
            growX = LiquidGlassSpring(x: 0)
            growY = LiquidGlassSpring(x: 0)
            scale = LiquidGlassSpring(x: 1)
            lightGlow = LiquidGlassSpring(x: 0)
            flashGlow = LiquidGlassSpring(x: 0)
            flashSpread = LiquidGlassSpring(x: 0)
            pullX = LiquidGlassSpring(x: 0)
            pullY = LiquidGlassSpring(x: 0)
            settle = 0
            bend = 0
            bendFrom = 0
            flashHold = 0
            return false
        }

        let dt = min(max(rawDt, 0), 1.0 / 30.0)
        let greeting = settle > 0
        settle = max(0, settle - dt)

        let hov = greeting ? 1.0 : 0.0
        let down = isPressed || greeting
        let capScale = Self.maxScale(width: w)
        let targetScale = down ? min(Self.pressScale, capScale) : (hov > 0 ? min(Self.hoverScale, capScale) : 1.0)

        let a = press.step(to: down ? 1.0 : 0.0, omega: 16.0, zeta: 0.6, dt: dt)
        let b = growX.step(to: hov, omega: 17.0, zeta: 0.42, dt: dt)
        let c = growY.step(to: hov, omega: 12.0, zeta: 0.34, dt: dt)
        let d = scale.step(to: targetScale, omega: 16.0, zeta: 0.6, dt: dt)

        // PULSE_BEND content stretch
        bend = min(1, max(0, bend + ((greeting ? 1.0 : 0.0) - bend) * min(1.0, dt * (greeting ? 30.0 : 5.0))))
        if !greeting && bend < 0.004 { bend = 0 }
        let bendRate = hov > bendFrom ? 4.0 : 12.0
        bendFrom = min(1, max(0, bendFrom + (hov - bendFrom) * min(1.0, dt * bendRate)))

        // LIGHT (rise = 0.24s, riseBounce = 0.2 -> zeta = 0.8; fade = 0.42s, zeta = 1.0)
        let lightTarget = isPressed ? 1.0 : 0.0
        let lightOmega = (2.0 * .pi) / (isPressed ? 0.24 : 0.42)
        let lightZeta = isPressed ? 0.8 : 1.0
        let e = lightGlow.step(to: lightTarget, omega: lightOmega, zeta: lightZeta, dt: dt)

        // GLOW (wide control when w/h >= 2.4; blended with GLOW_SMALL below 2.4)
        let aspect = w / h
        let smallT: Double = aspect <= 2.0 ? 1.0 : (aspect >= 2.4 ? 0.0 : {
            let u = (aspect - 2.0) / 0.4
            return 1.0 - u * u * (3.0 - 2.0 * u)
        }())
        let riseSpeed = 60.0 + (24.0 - 60.0) * smallT
        let fadeSpeed = 5.5
        let spreadSpeed = 5.0

        let holdingFlash = flashHold > 0
        flashHold = max(0, flashHold - dt)
        let lit = isPressed || flashHold > 0
        let f1 = flashGlow.step(to: lit ? flashLevel : 0.0, omega: lit ? riseSpeed : fadeSpeed, zeta: 1.0, dt: dt)
        let f2 = flashSpread.step(to: (lit || flashGlow.x > 0.004) ? 1.0 : 0.0, omega: spreadSpeed, zeta: 1.0, dt: dt)

        // PULL (rubber-band follow while pressed, gel overshoot release)
        let longer = max(w, h)
        let isSmall = longer <= 72.0
        var tx = 0.0
        var ty = 0.0
        if isPressed, let start = touchStart, let current = touchCurrent {
            let dx: Double
            let dy: Double
            if isSmall {
                dx = Double(current.x - start.x)
                dy = Double(current.y - start.y)
            } else {
                dx = Double(current.x) - min(max(Double(current.x), 0), w)
                dy = Double(current.y) - min(max(Double(current.y), 0), h)
            }
            let limit = isSmall ? (4.0 + 0.15 * longer) : min(10.0, 3.0 + 0.04 * longer)
            tx = Self.rubberBand(offset: dx, limit: limit, resistance: 0.55)
            ty = Self.rubberBand(offset: dy, limit: limit, resistance: 0.55)
        }
        let pullOmega = isPressed
            ? (2.0 * .pi) / (0.18 + 5e-4 * longer)
            : (2.0 * .pi) / 0.5
        let pullZeta = isPressed ? 1.0 : (1.0 - 0.42)
        let p1 = pullX.step(to: tx, omega: pullOmega, zeta: pullZeta, dt: dt)
        let p2 = pullY.step(to: ty, omega: pullOmega, zeta: pullZeta, dt: dt)

        return a || b || c || d || e || holdingFlash || f1 || (f2 && flashGlow.x > 0.004) || p1 || p2 || greeting || bend > 0
    }

    func bendScale(size: CGSize) -> CGSize {
        guard bend > 0 else { return CGSize(width: 1, height: 1) }
        let w = max(Double(size.width), 1.0)
        let h = max(Double(size.height), 1.0)
        let by = bend * 0.5 * 2.0 * Self.hoverGrow
        let sx = 1.0 + (by * (growX.x - bendFrom) * h) / w
        let sy = 1.0 + by * (growY.x - bendFrom)
        return CGSize(width: sx, height: sy)
    }

    func pullStretch(size: CGSize) -> CGSize {
        let w = max(Double(size.width), 1.0)
        let h = max(Double(size.height), 1.0)
        let most = max(w, h) <= 72.0 ? 0.2 : 0.12
        let kx = min(most, (0.5 * abs(pullX.x)) / w + 7e-5 * abs(pullX.v))
        let ky = min(most, (0.5 * abs(pullY.x)) / h + 7e-5 * abs(pullY.v))
        let sx = (1.0 + kx) / sqrt(1.0 + ky)
        let sy = (1.0 + ky) / sqrt(1.0 + kx)
        return CGSize(width: sx, height: sy)
    }
}

/// Shared driver allowing the button in `SportSettingsView` and the kept button in `OverlayWindow`
/// to share one uninterrupted 120Hz spring + glow + letter-morph timeline, stepped via `CADisplayLink`
/// outside SwiftUI's `body` evaluation so AttributeGraph never sees a mutation during view updates.
@MainActor
@Observable
final class LiquidGlassButtonDriver {
    private(set) var state: LiquidGlassActionState = .idle
    private(set) var hasTransitioned = false
    private(set) var stateChangedAt: Date = .distantPast
    private(set) var renderTimestamp: Date = .now
    private(set) var physics = LiquidGlassButtonPhysics()
    private(set) var isAnimating = false

    @ObservationIgnored var reduceMotion: Bool = false
    @ObservationIgnored private var lastStepTime: CFTimeInterval?
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var displayLinkProxy: DisplayLinkProxy?
    @ObservationIgnored private(set) var lastKnownSize = CGSize(width: 353, height: 54)

    private final class DisplayLinkProxy {
        weak var owner: LiquidGlassButtonDriver?
        init(owner: LiquidGlassButtonDriver) { self.owner = owner }
        @MainActor @objc func tick(_ link: CADisplayLink) {
            guard let owner else {
                link.invalidate()
                return
            }
            owner.handleDisplayLinkTick(link)
        }
    }

    isolated deinit {
        displayLink?.invalidate()
    }

    func updateSize(_ size: CGSize) {
        if size.width > 1, size.height > 1 {
            lastKnownSize = size
        }
    }

    func setState(_ next: LiquidGlassActionState, animated: Bool = true, at now: Date = .now) {
        guard state != next else { return }
        state = next
        renderTimestamp = now
        if animated {
            hasTransitioned = true
            stateChangedAt = now
            wake()
        } else {
            hasTransitioned = false
            stateChangedAt = .distantPast
        }
    }

    func resetToIdle(animated: Bool, at now: Date = .now) {
        physics.pointerUp()
        setState(.idle, animated: animated, at: now)
    }

    func triggerPulse(at now: Date = .now) {
        renderTimestamp = now
        physics.triggerPulse(characterCount: state.title.count, size: lastKnownSize)
        wake()
    }

    func pointerDown(at point: CGPoint, size: CGSize, at now: Date = .now) {
        updateSize(size)
        renderTimestamp = now
        physics.pointerDown(at: point, in: size)
        wake()
    }

    func pointerMoved(to point: CGPoint, at now: Date = .now) {
        renderTimestamp = now
        physics.pointerMoved(to: point)
        wake()
    }

    func pointerUp(at now: Date = .now) {
        renderTimestamp = now
        physics.pointerUp()
        wake()
    }

    func flashCenter(size: CGSize, at now: Date = .now) {
        updateSize(size)
        renderTimestamp = now
        physics.triggerFlash(x: 0, y: 0, size: size)
        wake()
    }

    private func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = Date.now
        let currentTimestamp = link.timestamp
        let dt = lastStepTime.map { max(1.0 / 240.0, currentTimestamp - $0) } ?? (1.0 / 60.0)
        lastStepTime = currentTimestamp
        renderTimestamp = now

        let springsActive = physics.step(dt: dt, size: lastKnownSize, reduceMotion: reduceMotion)
        let letterWindow = LiquidGlassLetterMotion.entranceDuration(characterCount: state.title.count) + 0.08
        let lettersActive = hasTransitioned && now.timeIntervalSince(stateChangedAt) < letterWindow
        if !springsActive && !lettersActive {
            stopDisplayLink()
        }
    }

    private func wake() {
        isAnimating = true
        guard displayLink == nil else { return }
        lastStepTime = nil
        let proxy = DisplayLinkProxy(owner: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        lastStepTime = nil
        isAnimating = false
    }
}

/// 转场覆盖层里重绘按钮的表面：自绘液态玻璃，或与系统玻璃主按钮一致的外观。
/// shortcut: 液态表面只留作覆盖层回退；系统玻璃外观在真机验收通过后，连同不再触发的按压物理一起删除。
enum LiquidGlassActionSurface {
    case liquid
    case systemGlass
}

/// `#0a6cff` 液态玻璃开始按钮（保留单颗通栏胶囊尺寸，完整复刻参考页材质、弹性高光与逐字模糊切换）。
struct LiquidGlassActionButton: View {
    let driver: LiquidGlassButtonDriver
    var isEnabled: Bool = true
    var interactive: Bool = true
    var surface: LiquidGlassActionSurface = .liquid
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @GestureState private var gestureActive = false
    @State private var buttonSize = CGSize(width: 353, height: 54)

    // Generous canvas padding so drop shadow (offset 22, soft 34) and press swell never clip.
    private static let padX: CGFloat = 24
    private static let padTop: CGFloat = 18
    private static let padBottom: CGFloat = 46

    var body: some View {
        renderedCapsule(at: driver.renderTimestamp)
            .frame(maxWidth: .infinity, minHeight: 54)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                if size.width > 1, size.height > 1 {
                    buttonSize = size
                    driver.updateSize(size)
                }
            }
            .onAppear {
                driver.reduceMotion = reduceMotion
            }
            .onChange(of: reduceMotion) { _, newValue in
                driver.reduceMotion = newValue
            }
            .contentShape(.capsule)
            .gesture(interactive ? pressGesture : nil)
            .onChange(of: gestureActive) { _, active in
                // System interruption (sheet drag / incoming alert) cancelled the gesture without onEnded.
                if !active, driver.physics.isPressed {
                    driver.pointerUp(at: .now)
                }
            }
            .allowsHitTesting(interactive && isEnabled && driver.state == .idle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(driver.state.title)
            .accessibilityAddTraits(.isButton)
            .accessibilityRemoveTraits(isEnabled && driver.state == .idle ? [] : .isButton)
            .accessibilityAction {
                guard interactive, isEnabled, driver.state == .idle else { return }
                driver.flashCenter(size: buttonSize, at: .now)
                action()
            }
    }

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .updating($gestureActive) { _, state, _ in state = true }
            .onChanged { value in
                guard isEnabled, driver.state == .idle else { return }
                if !driver.physics.isPressed {
                    driver.pointerDown(at: value.location, size: buttonSize, at: .now)
                } else {
                    driver.pointerMoved(to: value.location, at: .now)
                }
            }
            .onEnded { value in
                let wasPressed = driver.physics.isPressed
                driver.pointerUp(at: .now)
                guard wasPressed, isEnabled, driver.state == .idle else { return }
                let hitBox = CGRect(origin: .zero, size: buttonSize).insetBy(dx: -24, dy: -24)
                if hitBox.contains(value.location) {
                    action()
                }
            }
    }

    private func renderedCapsule(at now: Date) -> some View {
        let p = driver.physics
        let w = max(Double(buttonSize.width), 2.0)
        let h = max(Double(buttonSize.height), 2.0)
        let stretch = p.pullStretch(size: buttonSize)
        let hostScaleX = p.scale.x * stretch.width
        let hostScaleY = p.scale.x * stretch.height
        let bend = p.bendScale(size: buttonSize)
        let effectiveOpacity: Double = isEnabled ? 1.0 : 0.35

        return ZStack {
            switch surface {
            case .liquid:
                glassCanvas(width: w, height: h, physics: p, stretch: stretch, opacity: effectiveOpacity)
            case .systemGlass:
                systemGlassCapsule(width: w, height: h, glow: p.flashGlow.x, opacity: effectiveOpacity)
            }
            spelledLabel(at: now)
                .scaleEffect(x: bend.width, y: bend.height)
                .opacity(effectiveOpacity)
        }
        .scaleEffect(x: hostScaleX, y: hostScaleY)
        .offset(x: p.pullX.x, y: p.pullY.x)
    }

    /// 系统玻璃主按钮的静态重绘：覆盖层里没有真实材质可采样，按同色同形画一颗，保留起波时的心光。
    private func systemGlassCapsule(width w: Double, height h: Double, glow: Double, opacity: Double) -> some View {
        let glow01 = min(max(glow, 0), 1)
        return Capsule(style: .continuous)
            .fill(.blue)
            .frame(width: w, height: h)
            .overlay {
                Capsule(style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
            }
            .overlay {
                if glow01 > 0.004 {
                    Capsule(style: .continuous)
                        .fill(RadialGradient(
                            colors: [.white.opacity(0.55 * glow01), .clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: max(h, 1)
                        ))
                }
            }
            .overlay {
                Capsule(style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.12), radius: 12, y: 2)
            .opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func glassCanvas(
        width w: Double,
        height h: Double,
        physics p: LiquidGlassButtonPhysics,
        stretch: CGSize,
        opacity: Double
    ) -> some View {
        let padX = Double(Self.padX)
        let padTop = Double(Self.padTop)
        let padBottom = Double(Self.padBottom)
        let canvasW = w + padX * 2.0
        let canvasH = h + padTop + padBottom

        let unit = h / LiquidGlassButtonPhysics.designHeight
        let dpr = max(Double(displayScale), 1.0)
        let devicePxInDesign = 1.0 / max(unit * dpr, 1e-4)

        let pressClamped = min(max(p.press.x, -0.12), 1.15)
        let press01 = min(max(p.press.x, 0.0), 1.0)
        let s = max(0.5, p.scale.x)
        let capScale = LiquidGlassButtonPhysics.maxScale(width: w)
        let k = (1.0 + (min(LiquidGlassButtonPhysics.pressScale, capScale) - 1.0) * pressClamped) / s
        let grow = (h * LiquidGlassButtonPhysics.hoverGrow) / s

        // Undo pull stretch on the SDF radius as glass-layer.tsx does (`px`, `py`) so ends stay circular.
        let px = Double(stretch.width)
        let py = Double(stretch.height)
        let hxPt = ((w * 0.5) * k + grow * p.growX.x) * px
        let hyPt = (h * 0.5) * k + grow * p.growY.x
        let radiusPt = min(hxPt, hyPt * py)

        let cxDesign = (padX + w * 0.5) / unit
        let cyDesign = (padTop + h * 0.5) / unit
        let hxDesign = hxPt / (unit * max(px, 1e-3))
        let hyDesign = (hyPt * py) / (unit * max(py, 1e-3))
        let radiusDesign = min(radiusPt / unit, min(hxDesign, hyDesign))
        let bevelDesign = 50.4 + (62.0 - 50.4) * press01

        let shadowAmount = 0.12 * (0.55 + 0.45 * press01)
        let shadowSoft = 34.0 * (0.6 + 0.4 * press01)
        let shadowOffset = 22.0 * (0.5 + 0.5 * press01)

        // Surface sRGB resolved from systemBackground for current colorScheme.
        let surface = Self.resolvedSurfaceSRGB(dark: colorScheme == .dark)

        // GLOW parameters in design units
        let aspect = w / h
        let smallT: Double = aspect <= 2.0 ? 1.0 : (aspect >= 2.4 ? 0.0 : {
            let u = (aspect - 2.0) / 0.4
            return 1.0 - u * u * (3.0 - 2.0 * u)
        }())
        let reachBase = 1.65 + (0.7 - 1.65) * smallT
        let spreadMult = 3.0 + (0.7 - 3.0) * smallT
        let glowAmount = p.flashGlow.x > 0.004 ? max(0, p.flashGlow.x) * 3.55 : 0.0
        let glowRadiusPt = h * (reachBase + spreadMult * min(max(p.flashSpread.x, 0), 1))
        let glowVec = SIMD4<Float>(
            Float(p.flashX / (s * unit)),
            Float(p.flashY / (s * unit)),
            Float(max(glowRadiusPt / unit, 1.0)),
            Float(glowAmount)
        )

        // LIGHT parameters in design units
        let pageLum = Double(0.2126 * surface.x + 0.7152 * surface.y + 0.0722 * surface.z)
        let lumSmooth: Double = {
            let u = min(max((pageLum - 0.25) / 0.35, 0), 1)
            return u * u * (3 - 2 * u)
        }()
        let lightMaxStrength = 0.16 + (0.30 - 0.16) * lumSmooth
        let lightStrength = min(max(p.lightGlow.x, 0), 1) * lightMaxStrength
        let lightSpanPt = min(max(0.9 * max(w, h), 36.0), 180.0)
        let lightVec = SIMD4<Float>(
            Float(p.lightX / unit),
            Float(p.lightY / unit),
            Float(lightSpanPt / unit),
            Float(lightStrength)
        )

        let tint = LiquidGlassButtonPhysics.tintSRGB
        let shader = ShaderLibrary.liquidGlassCapsule(
            .float4(Float(canvasW), Float(canvasH), Float(unit), Float(devicePxInDesign)),
            .float4(Float(cxDesign), Float(cyDesign), Float(hxDesign), Float(hyDesign)),
            .float4(Float(radiusDesign), Float(bevelDesign), Float(press01), Float(opacity)),
            .float4(Float(shadowAmount), Float(shadowSoft), Float(shadowOffset), 0.2),
            .float3(tint.x, tint.y, tint.z),
            .float3(surface.x, surface.y, surface.z),
            .float4(glowVec.x, glowVec.y, glowVec.z, glowVec.w),
            .float4(lightVec.x, lightVec.y, lightVec.z, lightVec.w)
        )

        return Color.white
            .frame(width: canvasW, height: canvasH)
            .colorEffect(shader)
            .frame(width: w, height: h, alignment: .topLeading)
            .offset(x: -Self.padX, y: -Self.padTop)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func spelledLabel(at now: Date) -> some View {
        let characters = Array(driver.state.title)
        let elapsed = max(0, now.timeIntervalSince(driver.stateChangedAt))
        HStack(spacing: 0) {
            ForEach(Array(characters.enumerated()), id: \.offset) { index, character in
                let sample = LiquidGlassLetterMotion.sample(
                    characterIndex: index,
                    elapsed: elapsed,
                    animated: driver.hasTransitioned,
                    reduceMotion: reduceMotion
                )
                Text(String(character))
                    .font(.headline)
                    .foregroundStyle(Color(white: sample.brightness))
                    .padding(14)
                    .blur(radius: sample.blurRadius)
                    .padding(-14)
                    .opacity(sample.opacity)
            }
        }
        .allowsHitTesting(false)
    }

    private static func resolvedSurfaceSRGB(dark: Bool) -> SIMD3<Float> {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let resolved = UIColor.systemBackground.resolvedColor(with: traits)
        var r: CGFloat = dark ? 0 : 1
        var g: CGFloat = dark ? 0 : 1
        var b: CGFloat = dark ? 0 : 1
        var a: CGFloat = 1
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3(Float(r), Float(g), Float(b))
    }
}
