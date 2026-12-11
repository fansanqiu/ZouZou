import SwiftUI
import UIKit

/// 面板被 UIKit 拖动时，SwiftUI 的布局模型停在原来的位置，动的只是 presentation layer。
/// 所以 `onGeometryChange` 在拖动中隔一阵才跳一次，靠它定位的浮层就会「落后再追上」——看着是抖。
/// 这里挂一个 CADisplayLink 每帧读 presentation layer，和屏幕上的位置同一帧。
///
/// 读不到（不是 sheet、或者还没上屏）时给 nil，调用方退回 `onGeometryChange` 那次测量。
struct SheetTopReporter: UIViewRepresentable {
    /// 面板卡片顶边在窗口里的位置；读不到时 nil。
    var onSettled: ((Bool) -> Void)? = nil
    var onChange: (CGFloat?) -> Void

    func makeUIView(context: Context) -> ReporterView {
        let view = ReporterView()
        view.onChange = onChange
        view.onSettled = onSettled
        return view
    }

    func updateUIView(_ view: ReporterView, context: Context) {
        view.onChange = onChange
        view.onSettled = onSettled
    }

    static func dismantleUIView(_ view: ReporterView, coordinator: ()) {
        view.stop()
    }

    final class ReporterView: UIView {
        var onChange: ((CGFloat?) -> Void)?
        var onSettled: ((Bool) -> Void)?
        private var link: CADisplayLink?
        private weak var sheet: UIViewController?
        private var lastReported: CGFloat?
        private var candidateTop: CGFloat?
        private var candidateSince: CFTimeInterval = 0
        private var isSettled = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                stop()
            } else if link == nil {
                let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
                link.add(to: .main, forMode: .common)
                self.link = link
            }
        }

        func stop() {
            link?.invalidate()
            link = nil
            sheet = nil
            lastReported = nil
            candidateTop = nil
            isSettled = false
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

        @objc private func tick(_ link: CADisplayLink) {
            // sheet 可能在首次挂载那几帧还没 present 完（首启引导切主界面时常见），
            // 每帧重找，直到找到为止；只找一次的话从此永远读不到，按钮会停在初始位置。
            if sheet == nil {
                sheet = Self.enclosingSheetController(from: self)
            }
            guard let sheet, let window, let presented = sheet.view.layer.presentation() else {
                report(nil)
                updateSettled(top: nil, time: link.timestamp)
                return
            }
            // 一定要落到 window.layer：面板控制器的 view 在容器里，模型坐标是 0，
            // 换算到容器上会得到 0，按钮会被当成「贴不到面板」钉到指南针那边去。
            let inWindow = presented.convert(presented.bounds, to: window.layer)
            report(inWindow.minY)
            if onSettled != nil {
                let visible = inWindow.minY > 0 && inWindow.minY < window.bounds.maxY - 80
                // Read the visible sheet instead of waiting for UIKit's spring to finish
                // reporting a presentation that has already visually stopped.
                updateSettled(top: visible ? inWindow.minY : nil, time: link.timestamp)
            }
        }

        /// Require the visible panel to stay at the same on-screen position across display frames.
        private func updateSettled(top: CGFloat?, time: CFTimeInterval) {
            let ready: Bool
            if let top, let candidateTop, abs(top - candidateTop) < 1 {
                ready = time - candidateSince >= 0.075
            } else {
                candidateTop = top
                candidateSince = time
                ready = false
            }
            guard ready != isSettled else { return }
            isSettled = ready
            onSettled?(ready)
        }

        /// 位置没变就不写状态，免得每帧都让 SwiftUI 重算一遍。
        private func report(_ value: CGFloat?) {
            if let value, let lastReported, abs(value - lastReported) < 0.5 { return }
            guard value != lastReported else { return }
            lastReported = value
            onChange?(value)
        }
    }
}
