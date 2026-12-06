import CoreLocation
import Foundation
import MapKit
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

    @Test func locationAnchorUsesVisibleSafeMapAboveLiveSheet() {
        let medium = compact.visibleBounds(sheetHeight: 400)
        let expanded = compact.visibleBounds(sheetHeight: 550)
        #expect(CGPoint(x: medium.midX, y: medium.midY) == CGPoint(x: 200, y: 230))
        #expect(CGPoint(x: expanded.midX, y: expanded.midY) == CGPoint(x: 200, y: 155))
        #expect(compact.hasRoomForLocationButton(sheetHeight: 672))
        #expect(!compact.hasRoomForLocationButton(sheetHeight: 673))
        #expect(!compact.hasRoomForLocationButton(sheetHeight: 800))

        let wide = PlannerMapViewport(bounds: CGRect(x: 0, y: 0, width: 390, height: 420),
                                      safeArea: UIEdgeInsets(top: 20, left: 40, bottom: 10, right: 0), isWideLayout: true)
        let visible = wide.visibleBounds(sheetHeight: 800)
        #expect(CGPoint(x: visible.midX, y: visible.midY) == CGPoint(x: 215, y: 215))
    }

    @Test func recenterScalesBothOffsetAxesForDestinationLatitude() throws {
        let center = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let shown = CLLocationCoordinate2D(latitude: 0.01, longitude: -0.01)
        let target = CLLocationCoordinate2D(latitude: 60, longitude: 15)
        let translated = try #require(PlannerMapCamera.translatedCenter(from: center, showing: shown, to: target))
        let before = MKMapPoint(center), oldAnchor = MKMapPoint(shown)
        let after = MKMapPoint(translated), newAnchor = MKMapPoint(target)
        let oldMeters = MKMetersPerMapPointAtLatitude(center.latitude)
        let newMeters = MKMetersPerMapPointAtLatitude(target.latitude)
        #expect(abs((after.x - newAnchor.x) * newMeters - (before.x - oldAnchor.x) * oldMeters) < 0.01)
        #expect(abs((after.y - newAnchor.y) * newMeters - (before.y - oldAnchor.y) * oldMeters) < 0.01)
    }

    @Test func recenterUsesShortestOffsetAndWrapsAtAntimeridian() throws {
        let center = CLLocationCoordinate2D(latitude: 0, longitude: -179.99)
        let shown = CLLocationCoordinate2D(latitude: 0, longitude: 179.99)
        let target = CLLocationCoordinate2D(latitude: 60, longitude: 179.99)
        let translated = try #require(PlannerMapCamera.translatedCenter(from: center, showing: shown, to: target))
        let scale = MKMapPointsPerMeterAtLatitude(target.latitude) / MKMapPointsPerMeterAtLatitude(center.latitude)
        let expectedLongitude = target.longitude + 0.02 * scale - 360
        #expect(abs(translated.longitude - expectedLongitude) < 0.000001)
        #expect(abs(translated.latitude - target.latitude) < 0.000001)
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

@MainActor
struct PlannerLocationRequestTests {
    private let now = Date(timeIntervalSince1970: 100)

    private func fix(age: Double = 0, horizontalAccuracy: Double = 20,
                     accuracy: CLAccuracyAuthorization = .fullAccuracy, latitude: Double = 31) -> PlannerLocationFix {
        let location = CLLocation(coordinate: .init(latitude: latitude, longitude: 121), altitude: 0,
                                  horizontalAccuracy: horizontalAccuracy, verticalAccuracy: -1,
                                  timestamp: now.addingTimeInterval(-age))
        return PlannerLocationFix(location, authorization: .authorizedWhenInUse, accuracy: accuracy)
    }

    @Test func freshnessRejectsStaleFutureInvalidOrMismatchedFixes() {
        func usable(_ fix: PlannerLocationFix, contextAge: Double = 60,
                    authorization: CLAuthorizationStatus = .authorizedWhenInUse,
                    accuracy: CLAccuracyAuthorization = .fullAccuracy) -> Bool {
            fix.isUsable(at: now, since: now.addingTimeInterval(-contextAge), authorization: authorization, accuracy: accuracy)
        }
        #expect(usable(fix(age: 15)))
        #expect(!usable(fix(age: 15.001)))
        #expect(!usable(fix(age: -1)))
        #expect(!usable(fix(age: 5), contextAge: 3))
        #expect(!usable(fix(horizontalAccuracy: -1)))
        #expect(!usable(fix(horizontalAccuracy: .infinity)))
        #expect(!usable(fix(latitude: 95)))
        #expect(!usable(fix(), authorization: .authorizedAlways))
        #expect(!usable(fix(), authorization: .denied))
        #expect(!usable(fix(), accuracy: .reducedAccuracy))
        #expect(usable(fix(horizontalAccuracy: 5_000, accuracy: .reducedAccuracy), accuracy: .reducedAccuracy))
    }

    @Test func cancellationAndDedupRejectLateResults() throws {
        var request = PlannerLocationRequest()
        let firstResult = request.begin()
        let first = try #require(firstResult)
        let duplicate = request.begin()
        let premature = request.advance(first, to: .ready(fix()))
        let awaiting = request.advance(first, to: .awaitingAuthorization)
        let refreshing = request.advance(first, to: .refreshing)
        #expect(duplicate == nil)
        #expect(!premature)
        #expect(awaiting)
        #expect(refreshing)
        request.cancel()

        let secondResult = request.begin()
        let second = try #require(secondResult)
        #expect(second != first)
        request.advance(second, to: .awaitingAuthorization)
        let late = request.advance(first, to: .ready(fix()))
        let current = request.advance(second, to: .ready(fix()))
        let repeated = request.advance(second, to: .ready(fix()))
        #expect(!late)
        #expect(current)
        #expect(!repeated)
        request.cancel()
        #expect(request.phase == nil)
    }
}
