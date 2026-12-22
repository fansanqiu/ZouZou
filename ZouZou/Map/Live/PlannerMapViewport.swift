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

    /// The compact button tracks the live sheet while there is room below the compass.
    func recenterButtonFrame(sheetTop: CGFloat?, buttonSize: CGSize = CGSize(width: 44, height: 44)) -> CGRect? {
        let safeBounds = bounds.inset(by: safeArea)
        let width = buttonSize.width
        let height = buttonSize.height
        let gap: CGFloat = 20
        let belowCompass = safeBounds.minY + Self.locationTop + Self.locationSize + 8
        let y: CGFloat
        if isWideLayout {
            y = belowCompass
        } else {
            guard let sheetTop, sheetTop.isFinite else { return nil }
            y = sheetTop - gap - height
        }
        guard y >= belowCompass, y + height <= safeBounds.maxY else { return nil }
        return CGRect(x: safeBounds.maxX - gap - width, y: y, width: width, height: height)
    }

    func previewPadding(sheetHeight: CGFloat) -> UIEdgeInsets {
        // At a nearly full-height detent, leave MapKit some room to fit before the sheet is lowered again.
        let maxOcclusion = max(0, bounds.height - safeArea.top - 150)
        return UIEdgeInsets(top: safeArea.top + 30, left: max(32, safeArea.left),
                            bottom: max(safeArea.bottom, min(sheetHeight, maxOcclusion)) + 30,
                            right: max(32, safeArea.right))
    }
}
