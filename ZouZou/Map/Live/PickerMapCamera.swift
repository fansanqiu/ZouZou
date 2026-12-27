import Accessibility
import MapKit
import UIKit

@MainActor
final class PickerMapCamera: NSObject {
    private let pin = PickerPinView(image: Theme.centerPinImage)
    private let shadow = UIView()
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private var pickerCoordinate: CLLocationCoordinate2D?
    private var appliedCenter: PickerCameraTarget?
    private var appliedFocusRequest = 0
    private var pendingRecenter: (coordinate: CLLocationCoordinate2D, isApproximate: Bool)?
    private var userClaimedPickerCamera = false
    private weak var installedMap: MKMapView?
    private var pinLifted = false
    private var gestureMove = false
    private var moving = false
    private var cameraRevision = 0
    private var idleTask: Task<Void, Never>?
    private var needsInitialCamera = true
    private var isShowingDefaultViewport = true
    private var needsPickerCenter = false
    /// While animating back from Sport Settings to Home, keep the map-anchored destination pin visible
    /// so it glides smoothly back to `pickerAnchor` alongside the camera, then hand off to `pin`.
    private(set) var returnPinCoordinate: Coordinate?
    var onReturnPinCleared: (() -> Void)?

    // The picker drives its own camera while the pin is shown: MapKit's pinch, rotate and scroll are off,
    // so one writer keeps the pin's coordinate under the pin.
    private var pickerPan: UIPanGestureRecognizer?
    private var pickerPinch: UIPinchGestureRecognizer?
    private var pickerRotation: UIRotationGestureRecognizer?
    private var pickerZoomDrag: UILongPressGestureRecognizer?
    private var pickerTwoFingerTap: PickerTwoFingerTapRecognizer?
    private var pickerGesturesEnabled = false
    private var savedMapGestureOptions = (zoom: true, scroll: true, rotate: true)
    private var pickerSessionActive = false
    private var pickerMode = PickerGestureMode.idle
    /// The coordinate held under the finger while panning, and where that finger is.
    private var pickerGrab: (point: CGPoint, coordinate: CLLocationCoordinate2D)?
    /// The coordinate that stays under the pin during a zoom or rotation.
    private var pickerPin: CLLocationCoordinate2D?
    private var pickerBaseDistance = 0.0
    private var pickerBaseHeading = 0.0
    private var pickerPinchReference: CGFloat = 1
    private var pickerRotationReference = 0.0
    private var pickerTwoFingerKey: (pinch: Bool, rotation: Bool)?
    private var pickerZoomDragStartY: CGFloat = 0
    private var pickerZoomDragged = false
    /// Release-speed tracking for the pinch/rotation glide: raw recognizer values and when they were sampled.
    private var pickerTwoFingerSample: (time: CFTimeInterval, scale: Double, angle: Double, pinch: Bool, rotation: Bool)?
    private var pickerTwoFingerRates: (zoom: Double, rotation: Double)?
    private var pickerLink: CADisplayLink?
    private var pickerLinkTime: CFTimeInterval = 0
    private var pickerStep: ((TimeInterval) -> Bool)?

    private let currentInput: () -> RouteMapView?
    private let pickerAnchor: () -> CGPoint?
    private var input: RouteMapView? { currentInput() }

    init(input: @escaping () -> RouteMapView?, anchor: @escaping () -> CGPoint?) {
        currentInput = input
        pickerAnchor = anchor
    }

    func installPin(on map: MKMapView) {
        installedMap = map
        pin.isUserInteractionEnabled = false
        pin.isAccessibilityElement = true
        pin.accessibilityTraits = .adjustable
        pin.onAdjust = { [weak self] zoomIn in
            guard let self, let map = self.installedMap, let anchor = self.pickerAnchor(),
                  let coordinate = self.validCoordinate(at: anchor, on: map) else { return }
            self.adjustPicker(zoomIn: zoomIn, pinning: coordinate, at: anchor, on: map)
        }
        pin.contentMode = .center
        shadow.frame.size = CGSize(width: 6, height: 3)
        shadow.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        shadow.layer.cornerRadius = 1.5
        shadow.isUserInteractionEnabled = false
        map.addSubview(shadow)
        map.addSubview(pin)
    }

    func updatePin(_ next: RouteMapView, wasVisible: Bool, previousDestinationPin: Coordinate? = nil) {
        let enteredPicker = next.showsCenterPin && !wasVisible
        let exitedPicker = !next.showsCenterPin && wasVisible
        if enteredPicker {
            needsPickerCenter = true
            userClaimedPickerCamera = false
            if !needsInitialCamera, !next.reduceMotion, let target = previousDestinationPin {
                returnPinCoordinate = target
            } else {
                returnPinCoordinate = nil
            }
        }
        if exitedPicker {
            returnPinCoordinate = nil
            appliedCenter = nil
            pendingRecenter = nil
            pickerCoordinate = nil
            moving = false
            gestureMove = false
            setPinLifted(false, animated: false)
            idleTask?.cancel()
        }
        let showsFixedPin = next.showsCenterPin && returnPinCoordinate == nil
        pin.isHidden = !showsFixedPin
        shadow.isHidden = !showsFixedPin
        let language = next.language
        let pinLabel = next.centerPinAccessibilityName.map {
            language.string("map.pin_at_place", defaultValue: "地图，针在\($0)", table: "Planning")
        } ?? language.string("map.title", defaultValue: "地图", table: "Planning")
        if pin.accessibilityLabel != pinLabel { pin.accessibilityLabel = pinLabel }
        pin.accessibilityLanguage = language.rawValue
    }

    func updateViewport(_ input: RouteMapView, viewport: PlannerMapViewport, viewportChanged: Bool, on map: MKMapView) {
        if viewportChanged || needsPickerCenter {
            let anchor = viewport.pickerAnchor
            pin.bounds = CGRect(origin: .zero, size: pin.image?.size ?? .zero)
            pin.center = CGPoint(x: anchor.x, y: anchor.y - pin.bounds.height / 2)
            shadow.center = anchor
        }
        let focusRequested = input.pickerFocusRequest != appliedFocusRequest
        if needsInitialCamera || needsPickerCenter || focusRequested || input.centerTarget != appliedCenter {
            needsPickerCenter = false
            appliedFocusRequest = input.pickerFocusRequest
            if focusRequested, !needsInitialCamera, let target = input.centerTarget {
                if isShowingDefaultViewport && input.pickerRecenterIsApproximate == nil {
                    applyPickerCenter(target, in: viewport, on: map)
                } else {
                    focusPicker(on: target, recenterIsApproximate: input.pickerRecenterIsApproximate, on: map)
                }
            } else if !userClaimedPickerCamera {
                applyPickerCenter(input.centerTarget, in: viewport, on: map)
            } else {
                // Consume a stale launch center without letting it snap back after a gesture.
                needsInitialCamera = false
                appliedCenter = input.centerTarget
            }
        } else if viewportChanged, !moving, let pickerCoordinate {
            align(pickerCoordinate, toPinOn: map, animated: false)
        }
    }

    func claimForUserGesture() {
        guard let input, !input.followsUser else { return }
        finishReturnTransition()
        pendingRecenter = nil
        userClaimedPickerCamera = true
        if input.showsCenterPin { isShowingDefaultViewport = false }
        input.onUserCameraGesture()
    }

    func invalidate() {
        stopPickerLink()
        idleTask?.cancel()
    }

    func installGestures(on map: MKMapView, delegate: UIGestureRecognizerDelegate,
                         observe: (UIGestureRecognizer) -> Void) {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
        pan.minimumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
        let rotation = UIRotationGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
        // Tap once, then press and drag: one-finger zoom. Without a drag it is a plain double tap.
        let zoomDrag = UILongPressGestureRecognizer(target: self, action: #selector(pickerGesture(_:)))
        zoomDrag.numberOfTapsRequired = 1
        zoomDrag.minimumPressDuration = 0
        zoomDrag.allowableMovement = .greatestFiniteMagnitude
        let twoFingerTap = PickerTwoFingerTapRecognizer(target: self, action: #selector(pickerTwoFingerTapped(_:)))
        for recognizer in [pan, pinch, rotation, zoomDrag] as [UIGestureRecognizer] {
            recognizer.delegate = delegate
            recognizer.cancelsTouchesInView = false
            recognizer.isEnabled = false
            // The zoom drag claims the camera only when it changes the zoom.
            if recognizer !== zoomDrag { observe(recognizer) }
            map.addGestureRecognizer(recognizer)
        }
        // The tap is handled once, when it ends: it stops a running camera move and zooms out about the pin.
        twoFingerTap.delegate = delegate
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.isEnabled = false
        map.addGestureRecognizer(twoFingerTap)
        pickerPan = pan
        pickerPinch = pinch
        pickerRotation = rotation
        pickerZoomDrag = zoomDrag
        pickerTwoFingerTap = twoFingerTap
    }

    private var pickerRecognizers: [UIGestureRecognizer] {
        [pickerPan, pickerPinch, pickerRotation, pickerZoomDrag, pickerTwoFingerTap].compactMap { $0 }
    }

    /// A new touch stops a running zoom animation or pan inertia where the camera is.
    func interruptMotionForNewTouch(on gesture: UIGestureRecognizer) {
        guard pickerRecognizers.contains(where: { $0 === gesture }), let map = installedMap else { return }
        finishReturnTransition()
        interruptMotion(on: map)
    }

    private func isActive(_ gesture: UIGestureRecognizer?) -> Bool {
        gesture.map { $0.state == .began || $0.state == .changed } ?? false
    }

    private var anyPickerGestureActive: Bool {
        isActive(pickerPan) || isActive(pickerPinch) || isActive(pickerRotation) || isActive(pickerZoomDrag)
    }

    func setGesturesEnabled(_ enabled: Bool, on map: MKMapView) {
        guard enabled != pickerGesturesEnabled else { return }
        pickerGesturesEnabled = enabled
        if enabled {
            savedMapGestureOptions = (map.isZoomEnabled, map.isScrollEnabled, map.isRotateEnabled)
            map.isZoomEnabled = false
            map.isScrollEnabled = false
            map.isRotateEnabled = false
        } else {
            endPickerSession(on: map)
            pickerMode = .idle
            map.isZoomEnabled = savedMapGestureOptions.zoom
            map.isScrollEnabled = savedMapGestureOptions.scroll
            map.isRotateEnabled = savedMapGestureOptions.rotate
        }
        pickerRecognizers.forEach { $0.isEnabled = enabled }
    }

    /// One handler for every picker recognizer. The mode is recomputed from the recognizers' states on each
    /// event, so a finger lifting out of a pinch stops the zoom right there and the remaining finger pans.
    @objc private func pickerGesture(_ gesture: UIGestureRecognizer) {
        guard pickerGesturesEnabled, let map = installedMap, let anchor = pickerAnchor() else { return }
        let mode = PickerGestureMode.resolve(
            zoomDragActive: isActive(pickerZoomDrag),
            pinchOrRotationActive: isActive(pickerPinch) || isActive(pickerRotation),
            panActive: isActive(pickerPan), panTouches: pickerPan?.numberOfTouches ?? 0)
        let previous = pickerMode
        pickerMode = mode
        if mode != .idle {
            stopPickerLink()
            if mode != .zoomDrag { beginPickerSession() }
        }
        switch mode {
        case .pan:
            guard let pan = pickerPan else { break }
            let point = pan.location(in: map)
            if PickerGestureMode.regrabsPan(from: previous, to: mode) {
                // A fresh pan holds the spot where the finger first touched; a resumed one holds where it is now.
                let start = pan.state == .began ? CGPoint(x: point.x - pan.translation(in: map).x,
                                                          y: point.y - pan.translation(in: map).y) : point
                guard let coordinate = validCoordinate(at: start, on: map) else { break }
                pickerGrab = (start, coordinate)
            }
            if let grab = pickerGrab { applyPickerCamera(distance: nil, heading: nil, pinning: grab.coordinate, at: point, on: map) }
        case .twoFinger:
            updateTwoFinger(previous: previous, anchor: anchor, on: map)
        case .zoomDrag:
            updateZoomDrag(previous: previous, anchor: anchor, on: map)
        case .idle:
            // Plain double tap (no drag): zoom in one doubling about the pin, 0.25 s ease-out.
            if previous == .zoomDrag, gesture === pickerZoomDrag, gesture.state == .ended, !pickerZoomDragged {
                pickerDoubleTapped(anchor: anchor, on: map)
            }
            // Only a lifted pan glides on.
            if previous == .pan, gesture === pickerPan, gesture.state == .ended, let pan = pickerPan {
                startInertia(velocity: pan.velocity(in: map), on: map)
            }
            // A pinch/rotation glides only when both fingers left; one remaining finger pans instead.
            if previous == .twoFinger, !anyPickerGestureActive, (pickerPan?.numberOfTouches ?? 0) == 0 {
                startGlide(on: map)
            }
            if !anyPickerGestureActive, pickerLink == nil { endPickerSession(on: map) }
        }
    }

    private func updateTwoFinger(previous: PickerGestureMode, anchor: CGPoint, on map: MKMapView) {
        guard let pinch = pickerPinch, let rotation = pickerRotation else { return }
        let key = (pinch: isActive(pinch), rotation: isActive(rotation))
        if previous != .twoFinger || key != pickerTwoFingerKey ?? key {
            // New baseline (also when the second recognizer joins late) so nothing steps by its threshold.
            if previous != .twoFinger {
                pickerPin = validCoordinate(at: anchor, on: map)
                // A new gesture starts without the previous gesture's release speed.
                pickerTwoFingerRates = nil
            }
            pickerBaseDistance = map.camera.centerCoordinateDistance
            pickerBaseHeading = map.camera.heading
            pickerPinchReference = pinch.scale
            // A rotation that is already turning the map keeps what it has applied; a fresh one starts at zero.
            let turning = previous == .twoFinger && (pickerTwoFingerKey?.rotation ?? false)
            pickerRotationReference = turning ? PlannerMapCamera.rotationBeyondDeadZone(rotation.rotation) : 0
            // The applied angle jumps when the reference is rebased, so the next sample starts a new interval.
            pickerTwoFingerSample = nil
        }
        pickerTwoFingerKey = key
        recordTwoFingerRates(key: key, pinch: pinch, rotation: rotation)
        guard let coordinate = pickerPin else { return }
        let distance = key.pinch
            ? PlannerMapCamera.pinchDistance(base: pickerBaseDistance, scale: pinch.scale / pickerPinchReference) : nil
        let heading = key.rotation
            ? PlannerMapCamera.pickerHeading(base: pickerBaseHeading, rotation: rotation.rotation, applied: pickerRotationReference) : nil
        applyPickerCamera(distance: distance, heading: heading, pinning: coordinate, at: anchor, on: map)
    }

    private func updateZoomDrag(previous: PickerGestureMode, anchor: CGPoint, on map: MKMapView) {
        guard let drag = pickerZoomDrag else { return }
        let y = drag.location(in: map).y
        if previous != .zoomDrag {
            pickerZoomDragStartY = y
            pickerZoomDragged = false
        }
        if previous != .zoomDrag || !pickerSessionActive {
            pickerPin = validCoordinate(at: anchor, on: map)
            pickerBaseDistance = map.camera.centerCoordinateDistance
        }
        guard previous == .zoomDrag, let coordinate = pickerPin else { return }
        let dragUp = pickerZoomDragStartY - y
        guard abs(dragUp) >= 1 || pickerZoomDragged else { return }
        let distance = PlannerMapCamera.dragDistance(base: pickerBaseDistance, dragUp: dragUp)
        guard distance != map.camera.centerCoordinateDistance else { return }
        pickerZoomDragged = true
        if !pickerSessionActive {
            claimForUserGesture()
            beginPickerSession()
        }
        applyPickerCamera(distance: distance, heading: nil, pinning: coordinate, at: anchor, on: map)
    }

    /// Single-finger double tap without drag: zoom in one doubling about the pin, 0.25 s ease-out.
    private func pickerDoubleTapped(anchor: CGPoint, on map: MKMapView) {
        claimForUserGesture()
        guard let coordinate = validCoordinate(at: anchor, on: map) else { return }
        let base = map.camera.centerCoordinateDistance
        let target = PlannerMapCamera.pinchDistance(base: base, scale: 2)
        guard target != base else { return }
        startPickerZoom(pinning: coordinate, at: anchor, to: target, duration: 0.25, on: map)
    }

    /// One camera write per event: `PlannerMapCamera` solves the center that keeps `coordinate` under
    /// `point` for the new distance and heading before anything is set.
    private func applyPickerCamera(distance: Double?, heading: Double?, pinning coordinate: CLLocationCoordinate2D,
                                   at point: CGPoint, on map: MKMapView) {
        guard let camera = PlannerMapCamera.pinnedCamera(on: map, pin: coordinate, at: point,
                                                         distance: distance, heading: heading) else { return }
        map.setCamera(camera, animated: false)
    }

    private func beginPickerSession() {
        guard !pickerSessionActive else { return }
        pickerSessionActive = true
        cameraRevision += 1
        idleTask?.cancel()
        moving = true
        gestureMove = true
        setPinLifted(true, animated: true)
        let token = cameraRevision
        Task { @MainActor [weak self] in
            guard let self, self.cameraRevision == token, self.moving, self.input?.showsCenterPin == true else { return }
            self.input?.onCameraMove()
        }
    }

    /// The gesture is over: report the stop once, so the pin place is looked up once.
    private func endPickerSession(on map: MKMapView) {
        stopPickerLink()
        pickerGrab = nil
        pickerPin = nil
        pickerTwoFingerKey = nil
        pickerTwoFingerSample = nil
        pickerTwoFingerRates = nil
        guard pickerSessionActive else { return }
        pickerSessionActive = false
        guard input?.showsCenterPin == true else { return }
        moving = false
        gestureMove = false
        setPinLifted(false, animated: true)
        reportIdle(on: map)
    }

    private func interruptMotion(on map: MKMapView) {
        guard pickerLink != nil else { return }
        stopPickerLink()
        if !anyPickerGestureActive { endPickerSession(on: map) }
    }

    private func startPickerLink(_ step: @escaping (TimeInterval) -> Bool) {
        stopPickerLink()
        pickerStep = step
        pickerLinkTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(stepPickerLink))
        link.add(to: .main, forMode: .common)
        pickerLink = link
    }

    private func stopPickerLink() {
        pickerLink?.invalidate()
        pickerLink = nil
        pickerStep = nil
    }

    @objc private func stepPickerLink() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - pickerLinkTime)
        pickerLinkTime = now
        guard let map = installedMap, let step = pickerStep else { stopPickerLink(); return }
        if !step(dt) {
            stopPickerLink()
            if !anyPickerGestureActive { endPickerSession(on: map) }
        }
    }

    /// The map keeps gliding after a one-finger pan lifts, holding the same coordinate under the sliding point.
    private func startInertia(velocity: CGPoint, on map: MKMapView) {
        guard let grab = pickerGrab, PlannerMapCamera.inertia(velocity: velocity, dt: 1 / 60) != nil else { return }
        var speed = velocity
        var point = pickerPan?.location(in: map) ?? grab.point
        startPickerLink { [weak self, weak map] dt in
            guard let self, let map, let step = PlannerMapCamera.inertia(velocity: speed, dt: dt) else { return false }
            speed = step.velocity
            point = CGPoint(x: point.x + step.offset.x, y: point.y + step.offset.y)
            self.applyPickerCamera(distance: nil, heading: nil, pinning: grab.coordinate, at: point, on: map)
            return true
        }
    }

    /// Speed of the pinch and rotation recognizers between two events: zoom in ln(scale)/s, rotation in rad/s.
    /// Rotation is measured past the dead zone, so a release inside it never glides the map into turning.
    private func recordTwoFingerRates(key: (pinch: Bool, rotation: Bool),
                                      pinch: UIPinchGestureRecognizer, rotation: UIRotationGestureRecognizer) {
        let now = CACurrentMediaTime()
        let scale = key.pinch ? Double(pinch.scale) : 0
        let angle = key.rotation
            ? PlannerMapCamera.rotationBeyondDeadZone(rotation.rotation) - pickerRotationReference : 0
        if let last = pickerTwoFingerSample, now > last.time {
            let dt = now - last.time
            let zoom = key.pinch && last.pinch && scale > 0 && last.scale > 0
                ? (log(scale) - log(last.scale)) / dt : 0
            let turn = key.rotation && last.rotation ? (angle - last.angle) / dt : 0
            pickerTwoFingerRates = (zoom, turn)
        }
        pickerTwoFingerSample = (now, scale, angle, key.pinch, key.rotation)
    }

    /// Both fingers of a pinch/rotation left: keep zooming and turning for up to 0.4 s, slowing to a stop,
    /// still about the pin. The finger was already still, so nothing happens.
    private func startGlide(on map: MKMapView) {
        guard let rates = pickerTwoFingerRates, let sample = pickerTwoFingerSample,
              CACurrentMediaTime() - sample.time <= 0.1,
              let pin = pickerPin, let anchor = pickerAnchor(),
              let glide = PlannerMapCamera.glide(zoomRate: rates.zoom, rotationRate: rates.rotation) else { return }
        let baseDistance = map.camera.centerCoordinateDistance
        let baseHeading = map.camera.heading
        let start = CACurrentMediaTime()
        startPickerLink { [weak self, weak map] _ in
            guard let self, let map else { return false }
            let progress = (CACurrentMediaTime() - start) / PlannerMapCamera.glideDuration
            let zoomTravel = PlannerMapCamera.glideTravel(rate: glide.zoomRate, progress: progress)
            let rotationTravel = PlannerMapCamera.glideTravel(rate: glide.rotationRate, progress: progress)
            let distance = glide.zoomRate == 0 ? nil
                : PlannerMapCamera.pinchDistance(base: baseDistance, scale: exp(zoomTravel))
            let heading = glide.rotationRate == 0 ? nil
                : PlannerMapCamera.rotatedHeading(base: baseHeading, rotation: rotationTravel)
            self.applyPickerCamera(distance: distance, heading: heading, pinning: pin, at: anchor, on: map)
            return progress < 1
        }
    }

    /// Two fingers tapped: zoom out one doubling about the pin, 0.25 s ease-out.
    @objc private func pickerTwoFingerTapped(_ gesture: PickerTwoFingerTapRecognizer) {
        guard gesture.state == .ended, pickerGesturesEnabled, let map = installedMap,
              let anchor = pickerAnchor() else { return }
        claimForUserGesture()
        guard let coordinate = validCoordinate(at: anchor, on: map) else { return }
        let base = map.camera.centerCoordinateDistance
        let target = PlannerMapCamera.pinchDistance(base: base, scale: 0.5)
        guard target != base else { return }
        startPickerZoom(pinning: coordinate, at: anchor, to: target, duration: 0.25, on: map)
    }

    /// VoiceOver adjust on the pin: one swipe zooms one doubling about the pin, like a two-finger tap.
    private func adjustPicker(zoomIn: Bool, pinning coordinate: CLLocationCoordinate2D,
                              at anchor: CGPoint, on map: MKMapView) {
        guard input?.showsCenterPin == true, pickerGesturesEnabled else { return }
        claimForUserGesture()
        let base = map.camera.centerCoordinateDistance
        let target = PlannerMapCamera.pinchDistance(base: base, scale: zoomIn ? 2 : 0.5)
        guard target != base else { return }
        startPickerZoom(pinning: coordinate, at: anchor, to: target, duration: 0.25, on: map)
    }

    /// A camera zoom from the current distance to `target`, holding `coordinate` under `anchor` every frame.
    private func startPickerZoom(pinning coordinate: CLLocationCoordinate2D, at anchor: CGPoint,
                                 to target: Double, duration: TimeInterval, on map: MKMapView) {
        let base = map.camera.centerCoordinateDistance
        guard base.isFinite, base > 0, target.isFinite, target > 0 else { return }
        guard duration > 0, input?.reduceMotion != true else {
            applyPickerCamera(distance: target, heading: nil, pinning: coordinate, at: anchor, on: map)
            reportIdle(on: map)
            return
        }
        beginPickerSession()
        let start = CACurrentMediaTime()
        startPickerLink { [weak self, weak map] _ in
            guard let self, let map else { return false }
            let progress = (CACurrentMediaTime() - start) / duration
            let distance = base * pow(target / base, PlannerMapCamera.easeOut(progress))
            self.applyPickerCamera(distance: distance, heading: nil, pinning: coordinate, at: anchor, on: map)
            return progress < 1
        }
    }

    /// The compass tapped with the pin shown: turn the map north the short way about the pin, 0.3 s ease-in-out.
    func turnNorth() {
        guard input?.showsCenterPin == true, let map = installedMap,
              let anchor = pickerAnchor(), let coordinate = validCoordinate(at: anchor, on: map) else { return }
        let base = map.camera.heading
        let delta = PlannerMapCamera.turnToNorth(from: base)
        guard abs(delta) > 0.01 else { return }
        guard input?.reduceMotion != true else {
            applyPickerCamera(distance: nil, heading: Self.normalizedHeading(base + delta),
                              pinning: coordinate, at: anchor, on: map)
            reportIdle(on: map)
            return
        }
        let duration: TimeInterval = 0.3
        beginPickerSession()
        let start = CACurrentMediaTime()
        startPickerLink { [weak self, weak map] _ in
            guard let self, let map else { return false }
            let progress = (CACurrentMediaTime() - start) / duration
            let heading = Self.normalizedHeading(base + delta * PlannerMapCamera.easeInOut(progress))
            self.applyPickerCamera(distance: nil, heading: heading, pinning: coordinate, at: anchor, on: map)
            return progress < 1
        }
    }

    private static func normalizedHeading(_ degrees: Double) -> Double {
        let heading = degrees.truncatingRemainder(dividingBy: 360)
        return heading < 0 ? heading + 360 : heading
    }

    private func applyPickerCenter(_ target: PickerCameraTarget?, in viewport: PlannerMapViewport, on map: MKMapView) {
        appliedCenter = target
        let initial = needsInitialCamera
        needsInitialCamera = false
        // Only glide with `returnCamera` when handing off a live destination pin (Sport Settings -> Home).
        // Returning from full-screen overlays (e.g. End Card) or initial load snaps directly so no in-flight
        // animation or residual heading leaves the pin offset from the target coordinate.
        let animated = !initial && returnPinCoordinate != nil && input?.reduceMotion == false
        if initial || target != nil {
            isShowingDefaultViewport = target == nil
            let point = target.map { MapKitCoordinates.toMap($0.coordinate) } ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
            let span = target?.spanMeters ?? 8_000_000.0
            let safeHeight = map.bounds.height - viewport.safeArea.top - viewport.safeArea.bottom
            let width = span * max(1, map.bounds.width / max(1, safeHeight))
            let height = width * max(1, map.bounds.height) / max(1, map.bounds.width)
            if animated, let camera = returnCamera(for: point, heightMeters: height, anchor: viewport.pickerAnchor, on: map) {
                let currentPoint = map.convert(point, toPointTo: map)
                let distanceDelta = abs(camera.centerCoordinateDistance - map.camera.centerCoordinateDistance)
                let distanceTolerance = max(1, camera.centerCoordinateDistance * 0.005)
                if hypot(currentPoint.x - viewport.pickerAnchor.x, currentPoint.y - viewport.pickerAnchor.y) > 0.5
                    || distanceDelta > distanceTolerance {
                    map.setCamera(camera, animated: true)
                    // Animated moves align/hand off the pin and report idle from regionDidChange.
                    return
                }
            }
            if abs(map.camera.heading) > 0.01 {
                let northCamera = map.camera.copy() as! MKMapCamera
                northCamera.heading = 0
                map.setCamera(northCamera, animated: false)
            }
            map.setRegion(MKCoordinateRegion(center: point, latitudinalMeters: height, longitudinalMeters: width), animated: false)
            align(point, toPinOn: map, animated: false)
        }
        finishReturnTransition(on: map)
        reportIdle(on: map)
    }

    /// Computes the exact camera that places `point` directly under `anchor` at a vertical span of `heightMeters`,
    /// using the map's own screen-coordinate conversion so heading, safe-area margins, and scale match `focusPicker`.
    private func returnCamera(
        for point: CLLocationCoordinate2D,
        heightMeters: Double,
        anchor: CGPoint,
        on map: MKMapView
    ) -> MKMapCamera? {
        guard map.bounds.height > 0, heightMeters.isFinite, heightMeters > 0 else { return nil }
        let top = map.convert(CGPoint(x: map.bounds.midX, y: map.bounds.minY), toCoordinateFrom: map)
        let bottom = map.convert(CGPoint(x: map.bounds.midX, y: map.bounds.maxY), toCoordinateFrom: map)
        guard CLLocationCoordinate2DIsValid(top), CLLocationCoordinate2DIsValid(bottom) else { return nil }
        let currentHeightMeters = MKMapPoint(top).distance(to: MKMapPoint(bottom))
        let currentDistance = map.camera.centerCoordinateDistance
        guard currentHeightMeters.isFinite, currentHeightMeters > 0,
              currentDistance.isFinite, currentDistance > 0 else { return nil }
        let targetDistance = PlannerMapCamera.clampedPickerDistance(currentDistance * (heightMeters / currentHeightMeters))
        return PlannerMapCamera.pinnedCamera(on: map, pin: point, at: anchor, distance: targetDistance, heading: nil)
    }

    private func finishReturnTransition(on map: MKMapView? = nil) {
        guard let target = returnPinCoordinate else { return }
        if let map, let anchor = pickerAnchor(), input?.showsCenterPin == true {
            let coordinate = MapKitCoordinates.toMap(target)
            let landed = map.convert(coordinate, toPointTo: map)
            if hypot(landed.x - anchor.x, landed.y - anchor.y) > 0.5 {
                align(coordinate, toPinOn: map, animated: false)
            }
        }
        returnPinCoordinate = nil
        if input?.showsCenterPin == true {
            pin.isHidden = false
            shadow.isHidden = false
        }
        onReturnPinCleared?()
    }

    /// An explicit focus wins over an earlier gesture and the launch center.
    private func focusPicker(on target: PickerCameraTarget, recenterIsApproximate: Bool?, on map: MKMapView) {
        appliedCenter = target
        needsInitialCamera = false
        isShowingDefaultViewport = false
        pendingRecenter = nil
        interruptMotion(on: map)
        userClaimedPickerCamera = true
        let animated = input?.reduceMotion == false
        let coordinate = MapKitCoordinates.toMap(target.coordinate)
        guard let anchor = pickerAnchor(), !anyPickerGestureActive else { return }
        if let recenterIsApproximate { pendingRecenter = (coordinate, recenterIsApproximate) }
        let point = map.convert(coordinate, toPointTo: map)
        if hypot(point.x - anchor.x, point.y - anchor.y) < 0.5 {
            reportIdle(on: map)
            return
        }
        guard let camera = PlannerMapCamera.pinnedCamera(on: map, pin: coordinate, at: anchor,
                                                        distance: nil, heading: nil) else {
            pendingRecenter = nil
            reportIdle(on: map)
            return
        }
        map.setCamera(camera, animated: animated)
        // Animated moves report idle from regionDidChange.
        if !animated { reportIdle(on: map) }
    }

    /// MKMapView has no public screen-anchor setter. Translate its visible rect so the target
    /// sits under the fixed picker pin.
    private func align(_ coordinate: CLLocationCoordinate2D, toPinOn map: MKMapView, animated: Bool) {
        guard let anchor = pickerAnchor(), let current = validCoordinate(at: anchor, on: map) else { return }
        let target = MKMapPoint(coordinate)
        let shown = MKMapPoint(current)
        let rect = map.visibleMapRect
        guard !rect.isNull, !rect.isEmpty else { return }
        let world = MKMapRect.world.width
        var dx = target.x - shown.x
        if dx > world / 2 { dx -= world }
        if dx < -world / 2 { dx += world }
        let dy = target.y - shown.y
        guard dx != 0 || dy != 0 else { return }
        map.setVisibleMapRect(MKMapRect(x: rect.origin.x + dx, y: rect.origin.y + dy,
                                       width: rect.width, height: rect.height), animated: animated)
    }

    private func validCoordinate(at point: CGPoint, on map: MKMapView) -> CLLocationCoordinate2D? {
        let coordinate = map.convert(point, toCoordinateFrom: map)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    private func setPinLifted(_ value: Bool, animated: Bool) {
        guard value != pinLifted else { return }
        pinLifted = value
        let changes = { [self] in
            shadow.alpha = value ? 1 : 0.6
            pin.transform = value && input?.reduceMotion == false ? .init(translationX: 0, y: -8) : .identity
        }
        if animated && input?.reduceMotion == false {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: changes)
        } else { changes() }
    }

    /// Reads the place under the pin once motion has settled: a short wait, then only if no newer gesture
    /// or camera change has superseded this request.
    private func reportIdle(on map: MKMapView) {
        idleTask?.cancel()
        let token = cameraRevision
        idleTask = Task { @MainActor [weak self, weak map] in
            try? await Task.sleep(for: .seconds(PlannerMapCamera.pickerIdleDelay))
            guard !Task.isCancelled, let self, let map, self.cameraRevision == token,
                  let input = self.input, input.showsCenterPin,
                  let anchor = self.pickerAnchor(),
                  let point = self.validCoordinate(at: anchor, on: map) else { return }
            self.pickerCoordinate = point
            input.onCameraIdle(self.isShowingDefaultViewport ? nil : MapKitCoordinates.fromMap(point))
            if let recenter = self.pendingRecenter {
                self.pendingRecenter = nil
                let landed = map.convert(recenter.coordinate, toPointTo: map)
                if hypot(landed.x - anchor.x, landed.y - anchor.y) <= 2 {
                    let message = recenter.isApproximate
                        ? input.language.string("map.recentered_approximate", defaultValue: "已回到大致位置", table: "Planning")
                        : input.language.string("map.recentered_current", defaultValue: "已回到当前位置", table: "Planning")
                    AccessibilityNotification.Announcement(message).post()
                }
            }
        }
    }

    func regionWillChange(on map: MKMapView) {
        guard input?.showsCenterPin == true else { return }
        // A picker gesture writes the camera every frame: the session reports one move and one stop.
        guard !pickerSessionActive else { return }
        cameraRevision += 1
        idleTask?.cancel()
        moving = true
        if !gestureMove {
            gestureMove = hasActiveCameraGesture(in: map)
            if gestureMove { feedback.prepare() }
        }
        if returnPinCoordinate == nil {
            setPinLifted(true, animated: true)
        }
        // UIKit can also call this synchronously while SwiftUI is updating the representable.
        let token = cameraRevision
        Task { @MainActor [weak self] in
            guard let self, self.cameraRevision == token, self.moving,
                  !self.isShowingDefaultViewport, self.input?.showsCenterPin == true else { return }
            self.input?.onCameraMove()
        }
    }

    func regionDidChange(on map: MKMapView) {
        guard input?.showsCenterPin == true else { return }
        guard !pickerSessionActive else { return }
        finishReturnTransition(on: map)
        // Between the pan and the zoom the camera is not at rest: no address lookup, pin stays lifted.
        if gestureMove { feedback.impactOccurred() }
        moving = false
        gestureMove = false
        setPinLifted(false, animated: true)
        reportIdle(on: map)
    }

    private func hasActiveCameraGesture(in view: UIView) -> Bool {
        (view.gestureRecognizers ?? []).contains { gesture in
            (gesture is UIPanGestureRecognizer || gesture is UIPinchGestureRecognizer || gesture is UIRotationGestureRecognizer)
                && (gesture.state == .began || gesture.state == .changed)
        } || view.subviews.contains(where: hasActiveCameraGesture(in:))
    }
}
