import SwiftUI
import UIKit

/// 面板被 UIKit 拖动时，SwiftUI 的布局模型停在原来的位置，动的只是 presentation layer。
/// 所以 `onGeometryChange` 在拖动中隔一阵才跳一次，靠它定位的浮层就会「落后再追上」——看着是抖。
/// 这里挂一个 CADisplayLink 每帧读 presentation layer，和屏幕上的位置同一帧。
///
/// 读不到（不是 sheet、或者还没上屏）时给 nil，调用方退回 `onGeometryChange` 那次测量。
struct SheetTopReporter: UIViewRepresentable {
    /// 面板卡片顶边在窗口里的位置；读不到时 nil。
    var onChange: (CGFloat?) -> Void
    /// 面板呈现动画已停稳时回报 true，正在弹出/收起或逐帧位移中回报 false。
    var onSettledChange: ((Bool) -> Void)? = nil

    func makeUIView(context: Context) -> ReporterView {
        let view = ReporterView()
        view.onChange = onChange
        view.onSettledChange = onSettledChange
        return view
    }

    func updateUIView(_ view: ReporterView, context: Context) {
        view.onChange = onChange
        view.onSettledChange = onSettledChange
    }

    static func dismantleUIView(_ view: ReporterView, coordinator: ()) {
        view.stop()
    }

    final class ReporterView: UIView {
        var onChange: ((CGFloat?) -> Void)?
        var onSettledChange: ((Bool) -> Void)?
        private var link: CADisplayLink?
        private weak var sheet: UIViewController?
        private var lastReported: CGFloat?
        private var previousTickTop: CGFloat?
        private var lastSettled: Bool?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                stop()
            } else if link == nil {
                let link = CADisplayLink(target: self, selector: #selector(tick))
                link.add(to: .main, forMode: .common)
                self.link = link
            }
        }

        func stop() {
            link?.invalidate()
            link = nil
            sheet = nil
            lastReported = nil
            previousTickTop = nil
            lastSettled = nil
        }

        /// 从这个视图往上找承载它的视图控制器，条件是它自己是被 present 出来的那一个。
        private static func enclosingSheetController(from view: UIView) -> UIViewController? {
            var responder: UIResponder? = view
            while let current = responder {
                if let controller = current as? UIViewController, controller.presentingViewController != nil {
                    return controller
                }
                responder = current.next
            }
            return nil
        }

        @objc private func tick() {
            // sheet 可能在首次挂载那几帧还没 present 完（首启引导切主界面时常见），
            // 每帧重找，直到找到为止；只找一次的话从此永远读不到，按钮会停在初始位置。
            if sheet == nil {
                sheet = Self.enclosingSheetController(from: self)
            }
            guard let sheet, let window, let presented = sheet.view.layer.presentation() else {
                previousTickTop = nil
                reportSettled(false)
                report(nil)
                return
            }
            // 一定要落到 window.layer：面板控制器的 view 在容器里，模型坐标是 0，
            // 换算到容器上会得到 0，按钮会被当成「贴不到面板」钉到指南针那边去。
            let inWindow = presented.convert(presented.bounds, to: window.layer)
            let top = inWindow.minY
            let isStill = !sheet.isBeingPresented
                && !sheet.isBeingDismissed
                && top.isFinite
                && top > 0
                && previousTickTop.map { abs(top - $0) < 0.5 } == true
            previousTickTop = top
            reportSettled(isStill)
            report(top)
        }

        /// 位置没变就不写状态，免得每帧都让 SwiftUI 重算一遍。
        private func report(_ value: CGFloat?) {
            if let value, let lastReported, abs(value - lastReported) < 0.5 { return }
            guard value != lastReported else { return }
            lastReported = value
            onChange?(value)
        }

        private func reportSettled(_ settled: Bool) {
            guard settled != lastSettled else { return }
            lastSettled = settled
            onSettledChange?(settled)
        }
    }
}
