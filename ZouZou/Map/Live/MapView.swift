import MapKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct RouteMapView: UIViewRepresentable {
    let routes: [RouteCandidate]
    let selectedRouteID: UUID?
    let origin: Coordinate?
    let destination: Coordinate?
    /// 运动设置页终点上的针，与终点圆点并存；其余页面为 nil。
    let destinationPin: Coordinate?
    let showsUserLocation: Bool
    let showsCenterPin: Bool
    /// What the pin sits on, for VoiceOver: the map element reads as 「地图，针在…」.
    let centerPinAccessibilityName: String?
    let centerTarget: Coordinate?
    /// Bumped once per chosen search result: move `centerTarget` under the pin even after a gesture.
    var pickerFocusRequest = 0
    let followsUser: Bool
    /// 导航镜头：跟随、总览或手动。只在 `followsUser`（导航中）时生效。
    let navigationCamera: NavigationCameraMachine.Mode
    /// 总览要框住的剩余路线。
    let navigationOverviewBox: NavigationOverview.Box?
    let plannerPage: PlannerPage
    let isWideLayout: Bool
    let plannerSheetHeight: CGFloat
    let plannerMapInteractive: Bool
    let plannerTransitionDetentFraction: CGFloat?
    let navigationObscuredTop: CGFloat
    let navigationObscuredBottom: CGFloat
    let reduceMotion: Bool
    let onUserCameraGesture: () -> Void
    let onCameraMove: () -> Void
    let onCameraIdle: (Coordinate) -> Void
    let onSelectRoute: (UUID) -> Void
    let onNavigationGesture: (NavigationGesture) -> Void

    /// 导航中地图上的手势：按下、松手，或 MapKit 自己停了跟随。
    enum NavigationGesture { case began, ended, trackingLost }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LayoutMap {
        let map = LayoutMap(frame: .zero)
        let config = MKStandardMapConfiguration(elevationStyle: .flat)
        map.preferredConfiguration = config
        map.isPitchEnabled = false
        map.showsCompass = true
        map.showsScale = true
        // 当前位置蓝点保持系统蓝；不复用 Theme.origin。
        map.tintColor = .systemBlue
        let coordinator = context.coordinator
        coordinator.install(on: map)
        map.delegate = coordinator
        return map
    }

    func updateUIView(_ map: LayoutMap, context: Context) {
        context.coordinator.update(self, on: map)
    }

    static func dismantleUIView(_ map: LayoutMap, coordinator: Coordinator) {
        map.delegate = nil
        map.onLayoutChange = nil
        map.showsUserLocation = false
        coordinator.invalidate()
    }

    final class LayoutMap: MKMapView {
        var onLayoutChange: (() -> Void)?
        private var lastBounds = CGRect.zero
        private var lastSafeArea = UIEdgeInsets.zero
        private var lastWindowSafeArea = UIEdgeInsets.zero

        override func layoutSubviews() {
            super.layoutSubviews()
            let windowSafeArea = window?.safeAreaInsets ?? .zero
            guard bounds != lastBounds || safeAreaInsets != lastSafeArea || windowSafeArea != lastWindowSafeArea else { return }
            lastBounds = bounds
            lastSafeArea = safeAreaInsets
            lastWindowSafeArea = windowSafeArea
            onLayoutChange?()
        }
    }

    final class RouteLine: MKPolyline {
        var routeID: UUID?
        var highlighted = false
    }

    final class Endpoint: MKPointAnnotation {}

    final class DestinationPin: MKPointAnnotation {}
}
