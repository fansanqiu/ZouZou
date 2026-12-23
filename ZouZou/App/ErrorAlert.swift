import SwiftUI

/// Present one native alert on the frontmost view, keeping the location-blocked notice separate from business errors.
struct ErrorAlert: ViewModifier {
    let isPresented: Bool
    let message: String
    let dismiss: () -> Void
    let plannerError: PlannerLocationError?
    let dismissPlannerError: () -> Void
    let settings: () -> Void
    var retry: (() -> Void)? = nil

    func body(content: Content) -> some View {
        let notice = plannerError?.notice
        let close = plannerError == nil ? dismiss : dismissPlannerError
        return content.alert(notice?.title ?? "提示", isPresented: Binding(
            get: { plannerError != nil || isPresented },
            // A retryable alert lets its buttons clear the failure after the tap has been handled.
            set: { if !$0, notice != nil || retry == nil { close() } }
        )) {
            if let notice {
                Button(LocationNotice.settingsButtonTitle, action: settings)
                Button(notice.cancelLabel, role: .cancel, action: close)
            } else if let retry {
                Button("重试", action: retry)
                Button("取消", role: .cancel, action: dismiss)
            } else {
                Button("好", action: dismiss)
            }
        } message: {
            if let notice {
                Text(notice.detail)
            } else {
                Text(message)
            }
        }
    }
}
