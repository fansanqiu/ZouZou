import SwiftUI

/// The sheet reports its displayed position and moves the button in the same display-link tick.
@MainActor
final class RecenterButtonPlacement {
    private(set) var sheetTop: CGFloat?
    weak var layer: RecenterButtonLayer.LayerView?

    func place(sheetTop: CGFloat?) {
        self.sheetTop = sheetTop
        layer?.placeButton()
    }
}

struct RecenterButtonLayer: UIViewRepresentable {
    @Environment(\.appLanguage) private var language
    let placement: RecenterButtonPlacement
    let isWideLayout: Bool
    let isAvailable: Bool
    let isDimmed: Bool
    let action: () -> Void

    func makeUIView(context: Context) -> LayerView { LayerView() }

    func updateUIView(_ view: LayerView, context: Context) {
        placement.layer = view
        view.placement = placement
        view.isWideLayout = isWideLayout
        view.isAvailable = isAvailable
        view.host.rootView = RecenterButton(isDimmed: isDimmed, language: language, action: action)
        view.placeButton()
    }

    final class LayerView: UIView {
        let host = UIHostingController(rootView: RecenterButton(isDimmed: false, language: .simplifiedChinese, action: {}))
        weak var placement: RecenterButtonPlacement?
        var isWideLayout = false
        var isAvailable = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            host.view.backgroundColor = .clear
            host.view.isHidden = true
            addSubview(host.view)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            placeButton()
        }

        func placeButton() {
            guard isAvailable, let window, !bounds.isEmpty else {
                host.view.isHidden = true
                return
            }
            let top = placement?.sheetTop.map { convert(CGPoint(x: 0, y: $0), from: window).y }
            let viewport = PlannerMapViewport(bounds: bounds, safeArea: isWideLayout ? safeAreaInsets : window.safeAreaInsets,
                                              isWideLayout: isWideLayout)
            guard let frame = viewport.recenterButtonFrame(sheetTop: top) else {
                host.view.isHidden = true
                return
            }
            host.view.frame = frame
            host.view.isHidden = false
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            !host.view.isHidden && host.view.frame.contains(point)
        }
    }
}

struct RecenterButton: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let isDimmed: Bool
    let language: AppLanguage
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "scope")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isDimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .frame(width: 44, height: 44)
                .modifier(GlassCircleSurface(reduceTransparency: reduceTransparency))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.string("map.recenter", defaultValue: "回到原位", table: "Planning"))
        .accessibilityHint(language.string("map.recenter_hint", defaultValue: "将地图移回你所在的位置", table: "Planning"))
    }
}
