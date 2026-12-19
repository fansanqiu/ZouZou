import SwiftUI

/// Present one native alert on the frontmost view, keeping the location-blocked notice separate from business errors.
struct ErrorAlert: ViewModifier {
    let isPresented: Bool
    let message: String
    let dismiss: () -> Void
    let plannerError: PlannerLocationError?
    let dismissPlannerError: () -> Void
    let settings: () -> Void

    func body(content: Content) -> some View {
        let notice = plannerError?.notice
        let close = plannerError == nil ? dismiss : dismissPlannerError
        return content.alert(notice?.title ?? "提示", isPresented: Binding(
            get: { plannerError != nil || isPresented }, set: { if !$0 { close() } }
        )) {
            if let notice {
                Button(LocationNotice.settingsButtonTitle, action: settings)
                Button(notice.cancelLabel, role: .cancel, action: close)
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
