import UIKit.UIGestureRecognizerSubclass

// MARK: - Picker gesture recognizers

/// Two fingers land together, lift together, each moving at most 10 pt, all within 0.25 s. A third finger
/// makes it fail.
final class PickerTwoFingerTapRecognizer: UIGestureRecognizer {
    static let maxDuration: TimeInterval = 0.25
    static let maxMovement: CGFloat = 10
    static let maxLandingGap: TimeInterval = 0.15

    private var starts: [ObjectIdentifier: CGPoint] = [:]
    private var ended = Set<ObjectIdentifier>()
    private var firstDown: TimeInterval = 0
    private var failedSequence = false

    private func fail() {
        failedSequence = true
        if state == .possible { state = .failed }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if starts.isEmpty, let first = touches.map(\.timestamp).min() { firstDown = first }
        for touch in touches { starts[ObjectIdentifier(touch)] = touch.location(in: view) }
        if starts.count > 2 { fail(); return }
        if starts.count == 2, let last = touches.map(\.timestamp).max(), last - firstDown > Self.maxLandingGap { fail() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !failedSequence else { return }
        for touch in touches {
            guard let start = starts[ObjectIdentifier(touch)] else { continue }
            let point = touch.location(in: view)
            if hypot(point.x - start.x, point.y - start.y) > Self.maxMovement { fail(); return }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard !failedSequence else { return }
        for touch in touches { ended.insert(ObjectIdentifier(touch)) }
        if let last = touches.map(\.timestamp).max(), last - firstDown > Self.maxDuration { fail(); return }
        if starts.count < 2 { fail(); return }
        if ended.count == 2 { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        fail()
    }

    override func reset() {
        starts.removeAll()
        ended.removeAll()
        failedSequence = false
    }
}
