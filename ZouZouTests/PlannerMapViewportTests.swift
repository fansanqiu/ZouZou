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

    @Test func aFixUpToThirtySecondsOldIsUsedWithoutWaitingForANewOne() throws {
        var (request, id) = try refreshing()
        let cached = try #require(fix(at: tap + 1 - 30))
        let applied = request.claim(id, fix: cached, access: precise, at: tap + 1)
        #expect(applied)
        #expect(request.phase == .applying)
        #expect(!request.isCorrecting)
    }

    @Test func anOlderFixMovesTheMapFirstAndANewerOneCorrectsIt() throws {
        var (request, id) = try refreshing()
        let stale = try #require(fix(at: tap + 1 - 31, nativeLatitude: 31))
        let movedFirst = request.claim(id, fix: stale, access: precise, at: tap + 1)
        #expect(movedFirst)
        #expect(request.isCorrecting)
        #expect(request.phase == .refreshing)
        let sameAgain = request.claim(id, fix: stale, access: precise, at: tap + 2)
        #expect(!sameAgain)
        let fresh = try #require(fix(at: tap + 2, nativeLatitude: 31.001))
        let corrected = request.claim(id, fix: fresh, access: precise, at: tap + 3)
        #expect(corrected)
        #expect(request.phase == .applying)
    }

    @Test func aDeliveryArrivingDuringTheServicesCheckIsUsedInstead() throws {
        var (request, id) = try refreshing()
        let still = try #require(fix(at: tap - 3, nativeLatitude: 31))
        let fresh = try #require(fix(at: tap + 0.5, horizontalAccuracy: 100, nativeLatitude: 32))
        // Whichever the map claims first wins; the other can no longer move the camera.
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

/// 「回到原位」两段式：位置与比例尺各管一次，都不偏时按钮隐藏。
struct RecenterStepTests {
    /// 按真机验收的做法连点两次：每次的结果作用回地图，再问下一次。
    private func twoTaps(positionOff: Bool, scaleOff: Bool) -> [RecenterStep] {
        var (position, scale) = (positionOff, scaleOff)
        return (1...2).map { tap in
            let step = RecenterStep.next(positionOff: position, scaleOff: scale, tap: tap)
            if step == .recenter { position = false }
            if step == .resetScale { scale = false }
            return step
        }
    }

    @Test func bothOffRecentersFirstAndResetsTheScaleSecond() {
        #expect(twoTaps(positionOff: true, scaleOff: true) == [.recenter, .resetScale])
    }

    @Test func onlyScaleOffResetsAtOnceAndTheSecondTapFindsNoButton() {
        #expect(twoTaps(positionOff: false, scaleOff: true) == [.resetScale, .hidden])
    }

    @Test func onlyPositionOffRecentersAndTheSecondTapFindsNoButton() {
        #expect(twoTaps(positionOff: true, scaleOff: false) == [.recenter, .hidden])
    }

    @Test func neitherOffHidesTheButton() {
        #expect(twoTaps(positionOff: false, scaleOff: false) == [.hidden, .hidden])
    }

    @Test func theSecondTapOnlyEverHandlesTheScale() {
        // 第一次归位还在飞，或人已经走开：第二次不再归位，没有比例尺可回就不动。
        #expect(RecenterStep.next(positionOff: true, scaleOff: false, tap: 2) == .none)
        #expect(RecenterStep.next(positionOff: true, scaleOff: true, tap: 2) == .resetScale)
    }

    @Test func aThirdTapStartsANewRound() {
        #expect(RecenterStep.next(positionOff: true, scaleOff: false, tap: 3) == .recenter)
        #expect(RecenterStep.next(positionOff: false, scaleOff: true, tap: 3) == .resetScale)
    }
}

/// 「回到原位」浮层：贴面板顶边上方 20，右边距也 20，两个数相等；按钮常在，占不到位置就钉在指南针下方。
struct RecenterOverlayLayoutTests {
    private let safeTop: CGFloat = 60

    @Test func theTwoGapsAreTheSameNumber() {
        // 12-08 三球：距右 20、距下方面板 20，两个数要相等。
        #expect(RecenterOverlayLayout.trailing == RecenterOverlayLayout.gap)
        #expect(RecenterOverlayLayout.trailing == 20)
    }

    @Test func compactSitsTwentyAboveThePanelTop() {
        let top = RecenterOverlayLayout.topInset(panelTop: 700, safeTop: safeTop, wideLayout: false)
        #expect(top == 636)
        #expect(top + RecenterOverlayLayout.buttonSize + RecenterOverlayLayout.gap == 700)
    }

    @Test func compactFollowsThePanelAllTheWayUp() {
        // 12-09 三球：不再有「压到指南针就钉住」那道钳位，按钮一直跟着面板走，只在安全区顶停住。
        #expect(RecenterOverlayLayout.topInset(panelTop: 220, safeTop: safeTop, wideLayout: false) == 156)
        #expect(RecenterOverlayLayout.topInset(panelTop: 200, safeTop: safeTop, wideLayout: false) == 136)
        #expect(RecenterOverlayLayout.topInset(panelTop: 184, safeTop: safeTop, wideLayout: false) == 120)
        #expect(RecenterOverlayLayout.topInset(panelTop: 100, safeTop: safeTop, wideLayout: false) == 60)
    }

    @Test func movesStrictlyWithThePanelWhileAboveTheSafeTop() {
        // 逐点拖：每多往上 1 点，按钮就跟着多往上 1 点，没有断点。
        var previous = RecenterOverlayLayout.topInset(panelTop: 400, safeTop: safeTop, wideLayout: false)
        for top in stride(from: 399.0, through: 130.0, by: -1.0) {
            let next = RecenterOverlayLayout.topInset(panelTop: top, safeTop: safeTop, wideLayout: false)
            #expect(previous - next == 1)
            previous = next
        }
    }

    @Test func compassYieldsInsteadOfPinningTheButton() {
        // 按钮顶到指南针那一格（安全区顶 + 56 + 8）以内，指南针让开；够远就留着。
        #expect(!RecenterOverlayLayout.compassYields(recenterTop: 136, safeTop: safeTop))
        #expect(!RecenterOverlayLayout.compassYields(recenterTop: 124, safeTop: safeTop))
        #expect(RecenterOverlayLayout.compassYields(recenterTop: 123, safeTop: safeTop))
        #expect(RecenterOverlayLayout.compassYields(recenterTop: 60, safeTop: safeTop))
    }

    @Test func compactWithoutAPanelPinsBelowTheCompass() {
        #expect(RecenterOverlayLayout.topInset(panelTop: nil, safeTop: safeTop, wideLayout: false) == 136)
    }

    @Test func wideHasNoFloatingPanelSoItStacksUnderTheCompass() {
        #expect(RecenterOverlayLayout.topInset(panelTop: nil, safeTop: safeTop, wideLayout: true) == 64)
        #expect(RecenterOverlayLayout.topInset(panelTop: 700, safeTop: safeTop, wideLayout: true) == 64)
    }
}

// 归位基准点：选点页是大头针，运动设置等没有大头针的页面是面板以上可见区域的中点。
struct RecenterAnchorTests {
    private let compact = PlannerMapViewport(
        bounds: CGRect(x: 0, y: 0, width: 400, height: 800),
        safeArea: UIEdgeInsets(top: 60, left: 0, bottom: 34, right: 0),
        isWideLayout: false
    )
    private let wide = PlannerMapViewport(
        bounds: CGRect(x: 0, y: 0, width: 390, height: 420),
        safeArea: UIEdgeInsets(top: 20, left: 40, bottom: 10, right: 0),
        isWideLayout: true
    )

    @Test func thePickerKeepsTheAnchorOnThePin() {
        #expect(compact.recenterAnchor(showsCenterPin: true, sheetHeight: 400) == compact.pickerAnchor)
    }

    @Test func withoutThePinItUsesTheMiddleOfWhatTheSheetLeavesVisible() {
        #expect(compact.recenterAnchor(showsCenterPin: false, sheetHeight: 550) == CGPoint(x: 200, y: 155))
        #expect(compact.recenterAnchor(showsCenterPin: false, sheetHeight: 400) == CGPoint(x: 200, y: 230))
    }

    @Test func theWideMapKeepsItsOwnSafeCenter() {
        #expect(wide.recenterAnchor(showsCenterPin: false, sheetHeight: 800) == CGPoint(x: 215, y: 215))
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

    /// 人形是装饰性图形轮廓，非文字：按 WCAG 图形标准 3:1 判（浅 #007AFF 白形 4.02、深 #0A84FF 黑形 5.76，均超）。
    @Test func avatarGlyphIsReadableInBothModes() {
        for dark in [false, true] {
            let fill = resolved(Theme.accent, dark: dark)
            let glyph = resolved(Theme.avatarGlyphUIColor, dark: dark)
            #expect(contrast(fill, glyph) >= 3.0)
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
