import SwiftUI

/// Present one native alert on the frontmost view, keeping the location-blocked notice separate from business errors.
struct ErrorAlert: ViewModifier {
    @Environment(\.appLanguage) private var language
    let isPresented: Bool
    let message: String
    let dismiss: () -> Void
    let plannerError: PlannerLocationError?
    let dismissPlannerError: () -> Void
    let settings: () -> Void
    var retry: (() -> Void)? = nil

    func body(content: Content) -> some View {
        let notice = plannerError?.notice(language: language)
        let close = plannerError == nil ? dismiss : dismissPlannerError
        return content.alert(notice?.title ?? language.string("error.alert_title", defaultValue: "提示", table: "Planning"), isPresented: Binding(
            get: { plannerError != nil || isPresented },
            // Retry buttons handle the failure before clearing it.
            set: { if !$0, notice != nil || retry == nil { close() } }
        )) {
            if let notice {
                Button(LocationNotice.settingsButtonTitle(language: language), action: settings)
                Button(notice.cancelLabel, role: .cancel, action: close)
            } else if let retry {
                Button(language.string("plan.retry", defaultValue: "重试", table: "Planning"), action: retry)
                Button(language.string("plan.cancel", defaultValue: "取消", table: "Planning"), role: .cancel, action: dismiss)
            } else {
                Button(language.string("error.dismiss", defaultValue: "好", table: "Planning"), action: dismiss)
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
