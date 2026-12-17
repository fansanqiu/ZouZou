import SwiftUI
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

    @Test func recenterButtonTracksTheSheetAndHidesWhenTheMapIsCovered() {
        #expect(compact.recenterButtonFrame(sheetTop: 570) == CGRect(x: 336, y: 506, width: 44, height: 44))
        #expect(compact.recenterButtonFrame(sheetTop: 245) == CGRect(x: 336, y: 181, width: 44, height: 44))
        #expect(compact.recenterButtonFrame(sheetTop: 70) == nil)
        #expect(compact.recenterButtonFrame(sheetTop: nil) == nil)

        let wide = PlannerMapViewport(bounds: compact.bounds, safeArea: compact.safeArea, isWideLayout: true)
        #expect(wide.recenterButtonFrame(sheetTop: nil) == CGRect(x: 336, y: 128, width: 44, height: 44))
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

    @Test func visibleBoundsStopsAtTheLiveSheet() {
        let medium = compact.visibleBounds(sheetHeight: 400)
        let expanded = compact.visibleBounds(sheetHeight: 550)
        #expect(CGPoint(x: medium.midX, y: medium.midY) == CGPoint(x: 200, y: 230))
        #expect(CGPoint(x: expanded.midX, y: expanded.midY) == CGPoint(x: 200, y: 155))

        let wide = PlannerMapViewport(bounds: CGRect(x: 0, y: 0, width: 390, height: 420),
                                      safeArea: UIEdgeInsets(top: 20, left: 40, bottom: 10, right: 0), isWideLayout: true)
        let visible = wide.visibleBounds(sheetHeight: 800)
        #expect(CGPoint(x: visible.midX, y: visible.midY) == CGPoint(x: 215, y: 215))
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

/// 首页设置图标配色与选点面板在最大字号下的排布（纯逻辑）。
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

    @Test func headerStaysPinnedAtRegularSizes() {
        #expect(PickerLayout.pinsHeader(for: .large))
        #expect(PickerLayout.pinsHeader(for: .xxxLarge))
        #expect(PickerLayout.pinsHeader(for: .accessibility1) == false)
    }

    /// 搜索态：输入框有焦点或关键词非空。搜索态下设置图标换成关闭，下拉即退出搜索。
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
