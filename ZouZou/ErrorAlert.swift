import SwiftUI

/// Present one native alert on the frontmost view, keeping recenter failures separate from business errors.
struct ErrorAlert: ViewModifier {
    let isPresented: Bool
    let message: String
    let dismiss: () -> Void
    let plannerError: PlannerLocationError?
    let dismissPlannerError: () -> Void
    let retry: () -> Void
    let settings: () -> Void

    func body(content: Content) -> some View {
        let currentError = plannerError
        let notice = currentError?.notice
        let generic = currentError?.genericMessage
        let close = currentError == nil ? dismiss : dismissPlannerError
        return content.alert(notice?.title ?? generic?.title ?? "提示", isPresented: Binding(
            get: { currentError != nil || isPresented }, set: { if !$0 { close() } }
        )) {
            if let notice {
                Button("在设置中打开", action: settings)
                Button(notice.cancelLabel, role: .cancel, action: close)
            } else if currentError != nil {
                Button("重试", action: retry)
                Button("取消", role: .cancel, action: close)
            } else {
                Button("好", action: dismiss)
            }
        } message: {
            if let notice {
                Text(notice.detail)
            } else if let generic {
                Text(generic.detail)
            } else {
                Text(message)
            }
        }
    }
}
