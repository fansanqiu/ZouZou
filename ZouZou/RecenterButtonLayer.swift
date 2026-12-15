import SwiftUI
import UIKit

/// 按钮底：系统玻璃，和导航里那两颗圆钮同一套；开启「减弱透明度」时退回实底，保住对比度。
struct RecenterButtonSurface: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background { Circle().fill(Color(uiColor: .systemBackground)) }
        } else {
            content.glassEffect(.regular.interactive(), in: .circle)
        }
    }
}

enum RecenterButtonState: Equatable {
    /// 可点。
    case ready
    /// 权限被拒或定位关闭：图标变淡，但仍可点，点一下重试。
    case unavailable
}

/// 浮在地图上的「回到当前位置」圆形按钮：点下就动镜头，不转圈、不禁用。
struct RecenterButton: View {
    let state: RecenterButtonState
    let reduceTransparency: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "scope")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(state == .ready ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 44, height: 44)
                .modifier(RecenterButtonSurface(reduceTransparency: reduceTransparency))
                .contentShape(Circle())
        }
        .foregroundStyle(state == .ready ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("回到原位")
        .accessibilityHint("把地图移回你所在的位置")
    }
}

/// 浮在地图上的「回到原位」按钮的承载层。
///
/// 面板是 UIKit detent sheet：拖动时只有 presentation layer 在动，SwiftUI 的布局模型停在原位。
/// 要让按钮跟面板同一拍，办法是在**同一个 CADisplayLink tick** 里读面板 presentation layer、
/// 同时把按钮 frame 写回同一坐标系——读和写同频，中间不经过 @State。@State 中转会多一轮
/// 渲染排队，120Hz 真机上按钮就一读一写慢半拍地追面板，看着是抖（模拟器 19fps 吞掉看不出来）。
///
/// 所以这里不再用 SwiftUI 的 `.offset` + @State 定位，而是：承载层是一个 `UIView`
/// （`RecenterButtonLayer` 的 representable view，铺满地图），按钮那颗 SwiftUI 内容
/// hosting 成子视图，位置由面板侧的 reporter 每 tick 直接 set frame。
struct RecenterButtonLayer: UIViewRepresentable {
    let state: RecenterButtonState
    let reduceTransparency: Bool
    let action: () -> Void
    /// 布局算好的按钮上边缘（地图坐标）。首帧就靠它把按钮放到正确位置。
    let topInset: CGFloat
    /// 面板 reporter 每 tick 放按钮位置时读的容器与 hosting view；这里补引用。
    let placement: RecenterButtonPlacement

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LayerView {
        let layer = LayerView()
        layer.placement = placement
        layer.topInset = topInset
        context.coordinator.ensureHost(
            for: RecenterButton(state: state, reduceTransparency: reduceTransparency, action: action),
            in: layer
        )
        return layer
    }

    func updateUIView(_ layer: LayerView, context: Context) {
        layer.placement = placement
        if layer.topInset != topInset {
            layer.topInset = topInset
            layer.setNeedsLayout()
        }
        context.coordinator.ensureHost(
            for: RecenterButton(state: state, reduceTransparency: reduceTransparency, action: action),
            in: layer
        )
        placement.container = layer
    }

    static func dismantleUIView(_ layer: LayerView, coordinator: Coordinator) {
        coordinator.host?.view.removeFromSuperview()
        coordinator.host = nil
    }

    final class Coordinator {
        var host: UIHostingController<RecenterButton>?

        /// 建好 hosting view，顺便把两条引用交给面板 reporter。
        /// 引用必须在这里接上：`makeUIView` 之后马上就会跑一次布局，
        /// 晚一步接上，首次布局读不到 host，按钮又会停在左上角。
        func ensureHost(for button: RecenterButton, in layer: LayerView) {
            if let host {
                host.rootView = button
            } else {
                let host = UIHostingController(rootView: button)
                host.view.backgroundColor = .clear
                host.view.frame = .zero
                host.view.isUserInteractionEnabled = true
                layer.addSubview(host.view)
                self.host = host
            }
            layer.placement?.host = self.host?.view
            layer.placement?.container = layer
        }
    }

    /// 铺满地图的透明承载层：只在自己那颗按钮的范围内命中，其余让给地图。
    /// 不这么做，整片 map 的触摸都会被这块透明 view 吃掉。
    final class LayerView: UIView {
        weak var placement: RecenterButtonPlacement?
        /// 布局算好的上边缘，由 `updateUIView` 跟着面板更新。
        var topInset: CGFloat = 0

        /// 按钮落位。host 建好时 frame 是 `.zero`，不在这里放就会画在左上角：
        /// 面板侧 reporter 按值去重，面板停稳后才出现的按钮等不到它发值。
        /// 只管第一次，之后每帧由 reporter 直写，两边不会互相覆盖。
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let host = placement?.host, bounds.width > 0, host.frame.origin == .zero else { return }
            let size = RecenterOverlayLayout.buttonSize
            host.frame = CGRect(
                origin: RecenterOverlayLayout.origin(containerWidth: bounds.width, topInset: topInset),
                size: CGSize(width: size, height: size)
            )
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard let placement, let host = placement.host, host.superview === self,
                  host.frame.contains(point) else { return nil }
            let local = convert(point, to: host)
            return host.hitTest(local, with: event) ?? host
        }
    }
}

/// 让面板 reporter 能拿到「该把按钮放哪个容器、按钮的 hosting view 在哪」。
/// 两个都是弱引用持有，reporter 只是每 tick 读一下布局，不拥有。
final class RecenterButtonPlacement {
    weak var container: UIView?
    weak var host: UIView?
}