import Foundation
import UIKit

/// Which input moves the picker camera. It is recomputed on every recognizer event, so when one finger of a
/// pinch lifts the zoom stops at once and the remaining finger becomes a pan from where the map is now.
enum PickerGestureMode: Equatable {
    case idle
    case pan
    case twoFinger
    case zoomDrag

    /// `panTouches` counts the fingers on the pan recognizer. Two fingers that have not yet become a pinch or
    /// rotation move nothing, so the coordinate under the pin never shifts with their midpoint.
    static func resolve(zoomDragActive: Bool, pinchOrRotationActive: Bool, panActive: Bool, panTouches: Int) -> PickerGestureMode {
        if zoomDragActive { return .zoomDrag }
        if pinchOrRotationActive { return .twoFinger }
        if panActive, panTouches == 1 { return .pan }
        return .idle
    }

    /// A pan re-grabs the coordinate under the finger whenever it starts or resumes (after a pinch loses a
    /// finger, or a double-tap drag ends), so the map never jumps to where the old gesture's anchor was.
    static func regrabsPan(from previous: PickerGestureMode, to next: PickerGestureMode) -> Bool {
        next == .pan && previous != .pan
    }
}

/// The conditions that may change a preview camera. Live sheet occlusion is only padding, not a fit trigger.
struct PlannerMapPreviewFitKey: Equatable {
    struct Geometry: Equatable {
        let routes: [UUID]
        let origin: Coordinate?
        let destination: Coordinate?
    }

    let viewport: PlannerMapViewport
    let page: PlannerPage
    let geometry: Geometry
}
