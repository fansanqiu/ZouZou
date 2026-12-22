import UIKit

/// The map and its hardware safe area define fixed controls and the visible picker viewport.
struct PlannerMapViewport: Equatable {
    let bounds: CGRect
    let safeArea: UIEdgeInsets
    let isWideLayout: Bool

    static let collapsedPickerSheetHeight: CGFloat = 200
    static let locationTop: CGFloat = 12
    static let locationTrailing: CGFloat = 16
    static let locationSize: CGFloat = 48

    func visibleBounds(sheetHeight: CGFloat) -> CGRect {
        var insets = safeArea
        if !isWideLayout { insets.bottom = max(insets.bottom, sheetHeight) }
        return bounds.inset(by: insets)
    }

    var pickerAnchor: CGPoint {
        // Keep the same anchor while search covers the map so opening search doesn't move the selected point.
        let visible = visibleBounds(sheetHeight: Self.collapsedPickerSheetHeight + safeArea.bottom)
        let anchorBounds = visible.isEmpty ? bounds.inset(by: safeArea) : visible
        return CGPoint(x: anchorBounds.midX, y: anchorBounds.midY)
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
