import UIKit

/// The map and its hardware safe area define fixed controls; sheet occlusion only clips the visible viewport.
struct PlannerMapViewport: Equatable {
    let bounds: CGRect
    let safeArea: UIEdgeInsets
    let isWideLayout: Bool

    static let locationTop: CGFloat = 12
    static let locationTrailing: CGFloat = 16
    static let locationSize: CGFloat = 48

    func visibleBounds(sheetHeight: CGFloat) -> CGRect {
        var insets = safeArea
        if !isWideLayout { insets.bottom = max(insets.bottom, sheetHeight) }
        return bounds.inset(by: insets)
    }

    var pickerAnchor: CGPoint {
        let safeBounds = bounds.inset(by: safeArea)
        // On compact layouts the pin stays high enough to be usable at common detents.
        let y = isWideLayout ? safeBounds.midY :
            max(safeBounds.minY, min(bounds.minY + bounds.height * 0.30, safeBounds.maxY))
        return CGPoint(x: safeBounds.midX, y: y)
    }

    var controlMargins: UIEdgeInsets {
        UIEdgeInsets(top: safeArea.top + 8, left: max(8, safeArea.left),
                     bottom: safeArea.bottom + 8, right: max(8, safeArea.right))
    }

    /// Use the target detent on page entry (the sheet may still report its old height),
    /// then sample live occlusion for later intentional fits.
    func previewPadding(sheetHeight: CGFloat, transitionDetentFraction: CGFloat? = nil) -> UIEdgeInsets {
        let usableHeight = max(0, bounds.height - safeArea.top - safeArea.bottom)
        let occlusion = transitionDetentFraction.map { usableHeight * $0 + safeArea.bottom } ?? sheetHeight
        // At a nearly full-height detent, leave MapKit some room to fit before the sheet is lowered again.
        let maxOcclusion = max(0, bounds.height - safeArea.top - 150)
        return UIEdgeInsets(top: safeArea.top + 30, left: max(32, safeArea.left),
                            bottom: max(safeArea.bottom, min(occlusion, maxOcclusion)) + 30,
                            right: max(32, safeArea.right))
    }
}
