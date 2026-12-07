import CoreLocation
import SwiftUI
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

    @Test func recenterZoomsInTo200MeterScaleButNeverOut() {
        #expect(PlannerMapCamera.recenterDistanceScale(visibleWidthMeters: 5_000) == 0.2)
        #expect(PlannerMapCamera.recenterDistanceScale(visibleWidthMeters: 1_000) == 1)
        #expect(PlannerMapCamera.recenterDistanceScale(visibleWidthMeters: 300) == 1)
        #expect(PlannerMapCamera.recenterDistanceScale(visibleWidthMeters: .nan) == 1)
    }

    @Test func recenterOffsetShrinksWithTheZoom() throws {
        let center = CLLocationCoordinate2D(latitude: 31, longitude: 121)
        let shown = CLLocationCoordinate2D(latitude: 31.01, longitude: 121.01)
        let target = CLLocationCoordinate2D(latitude: 31, longitude: 121)
        let full = try #require(PlannerMapCamera.translatedCenter(from: center, showing: shown, to: target))
        let zoomed = try #require(PlannerMapCamera.translatedCenter(from: center, showing: shown, to: target, distanceScale: 0.2))
        let targetPoint = MKMapPoint(target)
        let fullOffset = abs(MKMapPoint(full).x - targetPoint.x)
        let zoomedOffset = abs(MKMapPoint(zoomed).x - targetPoint.x)
        #expect(abs(zoomedOffset - fullOffset * 0.2) < 0.01)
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

    @Test func recenterPanDurationFollowsDistanceTiers() {
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 0) == 0.25)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 300) == 0.25)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 301) == 0.40)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 3_000) == 0.40)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 3_001) == 0.60)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 20_000) == 0.60)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 20_001) == nil)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: 5_000_000) == nil)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: .nan) == nil)
        #expect(PlannerMapCamera.recenterPanDuration(distanceMeters: -1) == nil)
    }

    @Test func recenterZoomDurationGrowsWithTheZoomAndCapsAt1_2() {
        #expect(PlannerMapCamera.recenterZoomDuration(distanceScale: 1) == 0)
        #expect(PlannerMapCamera.recenterZoomDuration(distanceScale: 2) == 0)
        #expect(abs(PlannerMapCamera.recenterZoomDuration(distanceScale: 0.25) - 0.70) < 0.0001)
        #expect(abs(PlannerMapCamera.recenterZoomDuration(distanceScale: 0.1) - 0.898) < 0.001)
        #expect(abs(PlannerMapCamera.recenterZoomDuration(distanceScale: 0.04) - 1.096) < 0.001)
        #expect(PlannerMapCamera.recenterZoomDuration(distanceScale: 0.0001) == 1.2)
        #expect(PlannerMapCamera.recenterZoomDuration(distanceScale: 0) == 0)
        #expect(PlannerMapCamera.recenterZoomDuration(distanceScale: .nan) == 0)
    }

    @Test func recenterPlanDoesNothingWhenAlreadyAtThePinAt200Meters() throws {
        let target = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let plan = try #require(PlannerMapCamera.recenterPlan(center: target, shown: target, target: target,
                                                              visibleWidthMeters: 250, metersPerPoint: 0.6))
        #expect(plan.mode == .none)
        #expect(plan.panCenter == nil)
        #expect(plan.zoomScale == 1)
        #expect(plan.panDuration == 0)
        #expect(plan.zoomDuration == 0)
    }

    @Test func recenterPlanPansThenZoomsForANearbyMove() throws {
        let center = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        // The pin sits ~2.2 km south of the camera center on a 5 km-wide viewport, and you are 2 km east of it.
        let shown = CLLocationCoordinate2D(latitude: 31.2104, longitude: 121.4737)
        let target = CLLocationCoordinate2D(latitude: 31.2104, longitude: 121.4950)
        let plan = try #require(PlannerMapCamera.recenterPlan(center: center, shown: shown, target: target,
                                                              visibleWidthMeters: 5_000, metersPerPoint: 12.5))
        #expect(plan.mode == .animated)
        let pan = try #require(plan.panCenter)
        // The pan segment keeps the scale: the offset under the pin is unchanged until the zoom starts.
        #expect(abs(MKMapPoint(pan).x - MKMapPoint(target).x) < 1.0)
        #expect(plan.panDuration == 0.40)
        #expect(abs(plan.zoomScale - 0.2) < 0.0001)
        // Zoom factor 5 (5 km wide to the 200 m scale) → 0.4 + 0.15·log2(5).
        #expect(abs(plan.zoomDuration - (0.4 + 0.15 * log2(5))) < 0.0001)
        let finalOffset = MKMapPoint(plan.finalCenter).x - MKMapPoint(target).x
        #expect(abs(finalOffset) < 1.0)
    }

    @Test func recenterPlanLandsDirectlyAcrossCities() throws {
        let center = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let shown = CLLocationCoordinate2D(latitude: 31.2504, longitude: 121.4737)
        let target = CLLocationCoordinate2D(latitude: 39.9042, longitude: 116.4074)
        let plan = try #require(PlannerMapCamera.recenterPlan(center: center, shown: shown, target: target,
                                                              visibleWidthMeters: 50_000, metersPerPoint: 125))
        #expect(plan.mode == .jump)
        #expect(plan.panCenter == nil)
        #expect(plan.panDuration == 0)
        #expect(abs(plan.zoomScale - 0.02) < 0.0001)
        #expect(plan.finalCenter.latitude > 39)
    }

    @Test func recenterPlanOnlyPansWhenAlreadyCloserThan200Meters() throws {
        let center = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let shown = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let target = CLLocationCoordinate2D(latitude: 31.2340, longitude: 121.4737)
        let plan = try #require(PlannerMapCamera.recenterPlan(center: center, shown: shown, target: target,
                                                              visibleWidthMeters: 300, metersPerPoint: 0.75))
        #expect(plan.mode == .animated)
        #expect(plan.panCenter != nil)
        #expect(plan.panDuration == 0.40)
        #expect(plan.zoomScale == 1)
        #expect(plan.zoomDuration == 0)
    }

    @Test func recenterPlanTreatsSubPointDistanceAsAlreadyThere() throws {
        let center = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let shown = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        // 0.3 m from the pin, i.e. inside one point on a wide viewport.
        let target = CLLocationCoordinate2D(latitude: 31.23040270, longitude: 121.4737)
        let plan = try #require(PlannerMapCamera.recenterPlan(center: center, shown: shown, target: target,
                                                              visibleWidthMeters: 250, metersPerPoint: 1))
        #expect(plan.mode == .none)
    }

    @Test func previewFitKeyChangesOnlyWithViewportPageOrGeometry() {
        let endpoints = PlannerMapPreviewFitKey.Geometry(
            routes: [], origin: nil, destination: Coordinate(latitude: 31, longitude: 121)
        )
        let settings = PlannerMapPreviewFitKey(viewport: compact, page: .settings, geometry: endpoints)
        let refreshedSettings = PlannerMapPreviewFitKey(viewport: compact, page: .settings, geometry: endpoints)
        #expect(settings == refreshedSettings)

        let route = PlannerMapPreviewFitKey(viewport: compact, page: .calculating, geometry: endpoints)
        #expect(settings != route)

        let withRoute = PlannerMapPreviewFitKey.Geometry(
            routes: [UUID()], origin: endpoints.origin, destination: endpoints.destination
        )
        let plannedRoute = PlannerMapPreviewFitKey(viewport: compact, page: .calculating, geometry: withRoute)
        #expect(route != plannedRoute)

        let resized = PlannerMapViewport(bounds: CGRect(x: 0, y: 0, width: 440, height: 840),
                                         safeArea: compact.safeArea, isWideLayout: false)
        let resizedRoute = PlannerMapPreviewFitKey(viewport: resized, page: .calculating, geometry: endpoints)
        #expect(route != resizedRoute)
    }
}

@MainActor
struct PlannerLocationRequestTests {
    private let tap = Date(timeIntervalSince1970: 100)
    private let precise = PlannerLocationAccess(authorization: .authorizedWhenInUse, accuracy: .fullAccuracy)

    private func fix(at timestamp: Date, horizontalAccuracy: Double = 20,
                     nativeLatitude: Double = 31, reportedLatitude: Double = 31) -> PlannerLocationFix? {
        let location = CLLocation(coordinate: .init(latitude: reportedLatitude, longitude: 121), altitude: 0,
                                  horizontalAccuracy: horizontalAccuracy, verticalAccuracy: -1, timestamp: timestamp)
        return PlannerLocationFix(coordinate: .init(latitude: nativeLatitude, longitude: 121), location: location)
    }

    private func refreshing() throws -> (PlannerLocationRequest, UUID) {
        var request = PlannerLocationRequest()
        let started = request.begin(at: tap, access: precise)
        let id = try #require(started)
        let awaiting = request.advance(id, to: .awaitingAuthorization)
        #expect(awaiting)
        let refreshStarted = request.startRefreshing(id, access: precise, at: tap + 1)
        #expect(refreshStarted)
        return (request, id)
    }

    @Test func stillPositionUsesRecentDisplayedFixAndConsumesOneCommand() throws {
        var (request, id) = try refreshing()
        let still = try #require(fix(at: tap - 2, horizontalAccuracy: 50, nativeLatitude: 31.002))
        #expect(still.coordinate.latitude == 31.002) // Keep the native annotation, not the reported coordinate.
        let applied = request.claim(id, fix: still, access: precise, at: tap + 1)
        let duplicate = request.claim(id, fix: still, access: precise, at: tap + 1)
        #expect(applied)
        #expect(!duplicate)
    }

    @Test func aDeliveryArrivingDuringTheServicesCheckIsUsedInstead() throws {
        var (request, id) = try refreshing()
        let still = try #require(fix(at: tap - 3, nativeLatitude: 31))
        let fresh = try #require(fix(at: tap + 0.5, horizontalAccuracy: 100, nativeLatitude: 32))
        // The map holds a pre-tap snapshot back for a moment; the delivery that lands in that
        // window wins, and the older snapshot can no longer move the camera.
        let tookFresh = request.claim(id, fix: fresh, access: precise, at: tap + 1)
        let tookStill = request.claim(id, fix: still, access: precise, at: tap + 1)
        #expect(tookFresh)
        #expect(!tookStill)
        #expect(fresh.coordinate.latitude == 32)
    }

    @Test func preTapSnapshotIsTheCurrentPositionUntilANewerOneArrives() throws {
        #expect(PlannerLocationRequest.isPreTap(try #require(fix(at: tap - 0.001)), tappedAt: tap))
        #expect(!PlannerLocationRequest.isPreTap(try #require(fix(at: tap)), tappedAt: tap))
        #expect(!PlannerLocationRequest.isPreTap(try #require(fix(at: tap + 1)), tappedAt: tap))
        #expect(PlannerLocationRequest.stillHeadStart > 0)
    }

    @Test func rejectsFutureOldInvalidAndInaccurateFixes() throws {
        var (request, id) = try refreshing()
        let now = tap + 16
        #expect(fix(at: now, nativeLatitude: 95) == nil)
        #expect(fix(at: now, reportedLatitude: 95) == nil)
        for fix in [fix(at: now + 6), fix(at: tap + 0.999), fix(at: now, horizontalAccuracy: -1),
                    fix(at: now, horizontalAccuracy: .infinity), fix(at: now, horizontalAccuracy: .nan),
                    fix(at: now, horizontalAccuracy: 1_000.001)] {
            let snapshot = try #require(fix)
            let accepted = request.claim(id, fix: snapshot, access: precise, at: now)
            #expect(!accepted)
        }
        let weakPreTap = try #require(fix(at: tap - 1, horizontalAccuracy: 1_000.001))
        let accepted = request.claim(id, fix: weakPreTap, access: precise, at: tap + 1)
        #expect(!accepted)
    }

    @Test func aBlueDotStampedSlightlyAheadOfThePhoneClockIsStillCurrent() throws {
        // Seen on a real iPhone: the blue dot's timestamp ran 0.4 to 0.8 s ahead of Date.now.
        var (request, id) = try refreshing()
        let ahead = try #require(fix(at: tap + 3.8, horizontalAccuracy: 14))
        let applied = request.claim(id, fix: ahead, access: precise, at: tap + 3)
        #expect(applied)
    }

    @Test func aWideAccuracyRingStillRecentersButAnUnbelievableOneDoesNot() throws {
        var (request, id) = try refreshing()
        let coarse = try #require(fix(at: tap + 2, horizontalAccuracy: 2_000))
        let refused = request.claim(id, fix: coarse, access: precise, at: tap + 3)
        #expect(!refused)
        #expect(request.coarseAccuracy == 2_000)
        let indoors = try #require(fix(at: tap + 2, horizontalAccuracy: 300))
        let applied = request.claim(id, fix: indoors, access: precise, at: tap + 3)
        #expect(applied)
        #expect(request.coarseAccuracy == nil)
    }

    @Test func firstGrantAndPrecisionUpgradeRequireNewNativeFixes() throws {
        for (authorization, accuracy) in [(CLAuthorizationStatus.notDetermined, CLAccuracyAuthorization.fullAccuracy),
                                           (.authorizedWhenInUse, .reducedAccuracy)] {
            var access = PlannerLocationAccess(authorization: authorization, accuracy: accuracy)
            var request = PlannerLocationRequest()
            let started = request.begin(at: tap, access: access)
            let id = try #require(started)
            let awaiting = request.advance(id, to: .awaitingAuthorization)
            #expect(awaiting)
            let prematurelyStarted = request.startRefreshing(id, access: access, at: tap + 1)
            #expect(!prematurelyStarted)
            if accuracy == .reducedAccuracy {
                let prompting = request.advance(id, to: .awaitingPreciseAuthorization)
                #expect(prompting)
            }
            access.update(authorization: .authorizedWhenInUse, accuracy: .fullAccuracy, at: tap + 1)
            if accuracy == .reducedAccuracy {
                let whilePrompting = request.startRefreshing(id, access: access, at: tap + 1)
                let stalePermission = request.advance(UUID(), to: .preciseAuthorizationResolved)
                let resolved = request.advance(id, to: .preciseAuthorizationResolved)
                #expect(!whilePrompting)
                #expect(!stalePermission)
                #expect(resolved)
            }
            let refreshStarted = request.startRefreshing(id, access: access, at: tap + 1)
            #expect(refreshStarted)
            let old = try #require(fix(at: tap + 0.9))
            let fresh = try #require(fix(at: tap + 1.5))
            let tookOld = request.claim(id, fix: old, access: access, at: tap + 2)
            let tookFresh = request.claim(id, fix: fresh, access: access, at: tap + 2)
            #expect(!tookOld)
            #expect(tookFresh)

            request.cancel()
            let restarted = request.begin(at: tap + 2, access: access)
            let retryID = try #require(restarted)
            let retryAwaiting = request.advance(retryID, to: .awaitingAuthorization)
            #expect(retryAwaiting)
            let retryRefreshing = request.startRefreshing(retryID, access: access, at: tap + 2)
            #expect(retryRefreshing)
            let retryTookOld = request.claim(retryID, fix: old, access: access, at: tap + 2)
            let retryTookFresh = request.claim(retryID, fix: fresh, access: access, at: tap + 2)
            #expect(!retryTookOld)
            #expect(retryTookFresh)
        }
    }

    @Test func precisionLossWhileRefreshingRejectsEvenAnAccurateLookingFix() throws {
        var (request, id) = try refreshing()
        var access = precise
        access.update(authorization: .authorizedWhenInUse, accuracy: .reducedAccuracy, at: tap + 2)
        let native = try #require(fix(at: tap + 2))
        let applied = request.claim(id, fix: native, access: access, at: tap + 2)
        #expect(!applied)
    }

    @Test func cancellationAndImmediateRetryRejectOldWorkWithoutConsumingNewCommand() throws {
        var (request, first) = try refreshing()
        let duplicate = request.begin(at: tap + 1, access: precise)
        #expect(duplicate == nil)
        request.cancel()
        let native = try #require(fix(at: tap + 1))
        let afterCancel = request.claim(first, fix: native, access: precise, at: tap + 2)
        #expect(!afterCancel)

        let started = request.begin(at: tap + 2, access: precise)
        let second = try #require(started)
        #expect(first != second)
        let retryAwaiting = request.advance(second, to: .awaitingAuthorization)
        #expect(retryAwaiting)
        let retryRefreshing = request.startRefreshing(second, access: precise, at: tap + 2)
        #expect(retryRefreshing)
        let staleCommand = request.claim(first, fix: native, access: precise, at: tap + 2)
        let retryCommand = request.claim(second, fix: native, access: precise, at: tap + 2)
        #expect(!staleCommand)
        #expect(retryCommand)
    }
}

/// 首页头像配色与选点面板在最大字号下的排布（纯逻辑）。
struct HomePanelStyleTests {
    private func resolved(_ color: UIColor, dark: Bool) -> UIColor {
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
    }

    private func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        let (hi, lo) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (hi + 0.05) / (lo + 0.05)
    }

    @Test func avatarGlyphIsWhiteInLightMode() {
        let glyph = resolved(Theme.avatarGlyphUIColor, dark: false)
        #expect(glyph == resolved(.white, dark: false))
    }

    @Test func avatarGlyphIsSystemBackgroundInDarkMode() {
        let glyph = resolved(Theme.avatarGlyphUIColor, dark: true)
        #expect(glyph == resolved(.systemBackground, dark: true))
    }

    @Test func avatarGlyphIsReadableInBothModes() {
        for dark in [false, true] {
            let fill = resolved(Theme.accent, dark: dark)
            let glyph = resolved(Theme.avatarGlyphUIColor, dark: dark)
            #expect(contrast(fill, glyph) >= 4.5)
        }
    }

    @Test func headerStaysPinnedAtRegularSizes() {
        #expect(PickerLayout.pinsHeader(for: .large))
        #expect(PickerLayout.pinsHeader(for: .xxxLarge))
        #expect(PickerLayout.pinsHeader(for: .accessibility1) == false)
    }

    /// 搜索态：输入框有焦点或关键词非空。搜索态下头像换成关闭，下拉即退出搜索。
    @Test func searchStateFollowsFocusOrNonEmptyQuery() {
        #expect(PickerLayout.isInSearch(isFocused: true, query: ""))
        #expect(PickerLayout.isInSearch(isFocused: false, query: "公园"))
        #expect(PickerLayout.isInSearch(isFocused: false, query: "  ") == false)
        #expect(PickerLayout.isInSearch(isFocused: false, query: "") == false)
    }

    @Test func headerScrollsWithListAtAccessibilitySizes() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            #expect(PickerLayout.pinsHeader(for: size) == false)
        }
    }
}
