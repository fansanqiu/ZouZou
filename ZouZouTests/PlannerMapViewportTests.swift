import Foundation
import Testing
import UIKit
@testable import ZouZou

@MainActor
struct PlannerMapViewportTests {
    private let compact = PlannerMapViewport(
        bounds: CGRect(x: 0, y: 0, width: 400, height: 800),
        safeArea: UIEdgeInsets(top: 60, left: 0, bottom: 34, right: 0),
        isWideLayout: false
    )

    @Test func compactPickerAnchorIsAboveCommonDetents() {
        #expect(compact.pickerAnchor == CGPoint(x: 200, y: 240))
        let occlusions: [CGFloat] = [200, 400, 550]
        for sheetHeight in occlusions {
            #expect(compact.pickerAnchor.y < compact.bounds.maxY - sheetHeight)
        }
    }

    @Test func previewPaddingUsesSheetHeightWithoutChangingControlMargins() {
        #expect(compact.previewPadding(sheetHeight: 200).bottom == 230)
        #expect(compact.previewPadding(sheetHeight: 550).bottom == 580)
        #expect(compact.previewPadding(sheetHeight: 750).bottom == 620)
        #expect(compact.controlMargins == UIEdgeInsets(top: 68, left: 8, bottom: 42, right: 8))
    }

    @Test func previewPageEntryUsesTargetDetentInsteadOfStaleSheetHeight() {
        let settingsPadding = compact.previewPadding(sheetHeight: 200, transitionDetentFraction: 0.70)
        let routePadding = compact.previewPadding(sheetHeight: 550, transitionDetentFraction: 0.5)
        #expect(abs(settingsPadding.bottom - 558.2) < 0.01)
        #expect(routePadding.bottom == 417)
    }

    @Test func widePickerUsesCenterOfItsOwnSafeMapBounds() {
        let wide = PlannerMapViewport(
            bounds: CGRect(x: 0, y: 0, width: 390, height: 420),
            safeArea: UIEdgeInsets(top: 20, left: 40, bottom: 10, right: 0),
            isWideLayout: true
        )
        #expect(wide.pickerAnchor == CGPoint(x: 215, y: 215))
        #expect(wide.previewPadding(sheetHeight: 0).bottom == 40)
    }

    @Test func previewFitKeyChangesOnlyWithViewportPageOrGeometry() {
        let endpoints = PlannerMapPreviewFitKey.Geometry(
            routes: [], origin: nil, destination: Coordinate(latitude: 31, longitude: 121)
        )
        let settings = PlannerMapPreviewFitKey(viewport: compact, page: .settings, geometry: endpoints)
        let refreshedSettings = PlannerMapPreviewFitKey(viewport: compact, page: .settings, geometry: endpoints)
        #expect(settings == refreshedSettings)

        let route = PlannerMapPreviewFitKey(viewport: compact, page: .route, geometry: endpoints)
        #expect(settings != route)

        let withRoute = PlannerMapPreviewFitKey.Geometry(
            routes: [UUID()], origin: endpoints.origin, destination: endpoints.destination
        )
        let plannedRoute = PlannerMapPreviewFitKey(viewport: compact, page: .route, geometry: withRoute)
        #expect(route != plannedRoute)

        let resized = PlannerMapViewport(bounds: CGRect(x: 0, y: 0, width: 440, height: 840),
                                         safeArea: compact.safeArea, isWideLayout: false)
        let resizedRoute = PlannerMapPreviewFitKey(viewport: resized, page: .route, geometry: endpoints)
        #expect(route != resizedRoute)
    }
}
