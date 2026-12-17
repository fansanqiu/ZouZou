import UIKit

/// The center pin as one VoiceOver element: adjustable, so swiping up or down zooms about the pin.
final class PickerPinView: UIImageView {
    var onAdjust: ((_ zoomIn: Bool) -> Void)?
    override func accessibilityIncrement() { onAdjust?(true) }
    override func accessibilityDecrement() { onAdjust?(false) }
}
