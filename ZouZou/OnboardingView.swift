import CoreLocation
import SwiftUI
import UserNotifications

/// 首次启动三屏引导：创作初衷 → 规划走（定位）→ 自由走（通知）。
/// 套全局 systemBlue 主题，插画用设计导出的三张 PNG。点主按钮逐屏推进。
struct OnboardingView: View {
    /// 引导完成后置位：主界面接管。
    var onFinish: () -> Void

    @State private var page = 0
    @State private var location = LocationService()
    @State private var notifications = UserNotificationScheduler()
    /// 定位被拒后提示去设置（硬阻拦，停本页）。
    @State private var showDeniedHint = false
    @Environment(\.openURL) private var openURL

    private enum Page {
        static let intro = 0
        static let plan = 1
        static let free = 2
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            // 顶部小标签（走走 / 规划走 / 自由走）
            Text(topLabel)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Color(.secondaryLabel))
                .padding(.bottom, 16)

            // 插画
            Image(illustrationName)
                .resizable()
                .scaledToFit()
                .frame(width: 320, height: 320)
                .accessibilityLabel(illustrationLabel)
                .padding(.bottom, 32)

            // 标题
            Text(title)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)

            // 正文
            Text(bodyText)
                .font(.system(size: 17))
                .foregroundStyle(Color(.secondaryLabel))
                .lineSpacing(6)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Spacer()

            // 底部主按钮（+ 第三屏副操作）
            VStack(spacing: 12) {
                Button(action: primaryAction) {
                    Text(primaryButtonTitle)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityIdentifier("onboarding-primary")

                if page == Page.free {
                    Button("暂不开启") {
                        onFinish()
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityIdentifier("onboarding-skip-notification")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        // 定位被拒：硬阻拦停本页，提示去设置。
        .alert("需要开启定位", isPresented: $showDeniedHint) {
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("以后再说", role: .cancel) {}
        } message: {
            Text("定位是规划路线的前提。请到系统设置里允许走走访问位置，才能继续。")
        }
        .onChange(of: location.authorizationStatus) { _, status in
            // 用户在设置里重新授权后，才放行到下一屏。
            deniedAwareAdvance(status: status)
        }
    }

    // MARK: - 文案 / 素材（design.md 定稿）

    private var topLabel: String {
        switch page {
        case Page.plan: "规划走"
        case Page.free: "自由走"
        default: "走走"
        }
    }

    private var title: String {
        switch page {
        case Page.plan: "按你有的时间，规划一条路线。"
        case Page.free: "随便走，该回去时提醒你。"
        default: "出去走走吧。"
        }
    }

    private var bodyText: String {
        switch page {
        case Page.plan:
            "想散步、跑步或骑车？选好方式和时长，走走帮你规划路线。开启定位后，可以从当前位置出发。"
        case Page.free:
            "设好最晚返回时间，走走会随你的位置更新返程估算。开启通知，锁屏时也能收到返程提醒。"
        default:
            "下班骑回家只要 15 分钟，可有时，我们还想在路上多待一会儿。午休想出去透口气，又怕来不及回来。——我们做了走走，想让忙碌的一天里，也能腾出一点时间，到外面转一圈。"
        }
    }

    private var illustrationName: String {
        switch page {
        case Page.plan: "onb-2-origin"
        case Page.free: "onb-3-return"
        default: "onb-1-street"
        }
    }

    private var illustrationLabel: String {
        switch page {
        case Page.plan: "街角的出发点，带一条规划的路线"
        case Page.free: "手机收到返程提醒"
        default: "街区的散步路线"
        }
    }

    private var primaryButtonTitle: String {
        switch page {
        case Page.plan: "开启定位"
        case Page.free: "开启返程提醒"
        default: "开始"
        }
    }

    // MARK: - 动作

    /// 主按钮动作：逐屏推进；触发定位 / 通知授权。
    private func primaryAction() {
        switch page {
        case Page.intro:
            withAnimation { page = Page.plan }
        case Page.plan:
            requestLocation()
        case Page.free:
            requestNotificationThenFinish()
        default: break
        }
    }

    /// 屏 2 开启定位：未决定就申请，通过放行到屏 3，被拒停本页提示设置。
    private func requestLocation() {
        switch location.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            withAnimation { page = Page.free }
        case .denied, .restricted:
            showDeniedHint = true
        default:
            // 不弹系统弹窗的场景兜底：这里放权由系统弹窗处理，授权状态变化再放行。
            location.requestAuthorizationIfNeeded()
        }
    }

    /// 定位状态变化后：授权通过 → 屏 3；被拒 → 停本页提示。
    private func deniedAwareAdvance(status: CLAuthorizationStatus) {
        guard page == Page.plan else { return }
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            withAnimation { page = Page.free }
        case .denied, .restricted:
            showDeniedHint = true
        default:
            break
        }
    }

    /// 屏 3 动作都直接完成引导：通知可拒绝、放行进主界面（散步模式再请求），
    /// 所以先置位 onFinish（不依赖异步权限结果，避免权限弹窗打断后 onFinish 丢失），
    /// 再发通知授权请求（弹窗照常，完成后主界面已就位）。
    private func requestNotificationThenFinish() {
        onFinish()
        Task { _ = await notifications.requestAuthorization() }
    }
}