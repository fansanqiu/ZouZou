import CoreLocation
import Observation
import SwiftUI
import UserNotifications

/// 首次启动三屏引导：创作初衷 → 规划走（定位）→ 自由走（通知）。
/// 套全局 systemBlue 主题，插画用设计导出的三张 PNG。点主按钮逐屏推进。
struct OnboardingView: View {
    /// 根视图持有的引导完成标记：第三屏主按钮置位后，根视图切到主界面。
    let onboarding: OnboardingState

    @State private var page = 0
    @State private var location = LocationService()
    @State private var notifications = UserNotificationScheduler()
    /// 定位被拒后提示去设置（硬阻拦，停本页）。
    @State private var showDeniedHint = false
    @Environment(\.openURL) private var openURL
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Page {
        static let intro = 0
        static let plan = 1
        static let free = 2
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(topLabel)
                    .font(.body)
                    .foregroundStyle(Color(.secondaryLabel))

                Image(illustrationName)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? 160 : 320)
                    .accessibilityLabel(illustrationLabel)
                    .padding(.bottom, 16)

                Text(title)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)

                Text(bodyText)
                    .font(.body)
                    .foregroundStyle(Color(.secondaryLabel))
                    .lineSpacing(6)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .id(page)
        .defaultScrollAnchor(.center, for: .alignment)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: primaryAction) {
                Text(primaryButtonTitle)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .accessibilityIdentifier("onboarding-primary")
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Color(.systemBackground))
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        // 定位被拒：硬阻拦停本页，提示去设置。
        .alert(localized("onboarding.location.required", "需要开启定位"), isPresented: $showDeniedHint) {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Text(localized("onboarding.location.settings", "去设置"))
            }
            Button(role: .cancel) {} label: {
                Text(localized("onboarding.location.cancel", "以后再说"))
            }
        } message: {
            Text(localized("onboarding.location.message", "定位是规划路线的前提。请到系统设置里允许走走访问位置，才能继续。"))
        }
        .onChange(of: location.authorizationStatus) { _, status in
            // 用户在设置里重新授权后，才放行到下一屏。
            deniedAwareAdvance(status: status)
        }
    }

    // MARK: - 文案 / 素材（design.md 定稿）

    private func localized(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        language.string(key, defaultValue: defaultValue, table: "Onboarding")
    }

    private var topLabel: String {
        switch page {
        case Page.plan: localized("onboarding.plan.label", "规划走")
        case Page.free: localized("onboarding.free.label", "自由走")
        default: localized("onboarding.intro.label", "走走")
        }
    }

    private var title: String {
        switch page {
        case Page.plan: localized("onboarding.plan.title", "按你有的时间，规划一条路线。")
        case Page.free: localized("onboarding.free.title", "随便走，该回去时提醒你。")
        default: localized("onboarding.intro.title", "出去走走吧。")
        }
    }

    private var bodyText: String {
        switch page {
        case Page.plan:
            localized("onboarding.plan.body", "想散步、跑步或骑车？选好方式和时长，走走帮你规划路线。开启定位后，可以从当前位置出发。")
        case Page.free:
            localized("onboarding.free.body", "设好最晚返回时间，走走会随你的位置更新返程估算。开启通知，锁屏时也能收到返程提醒。")
        default:
            localized(
                "onboarding.intro.body",
                "下班骑回家只要 15 分钟，可有时，我们还想在路上多待一会儿。午休想出去透口气，又怕来不及回来。——我们做了走走，想让忙碌的一天里，也能腾出一点时间，到外面转一圈。"
            )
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
        case Page.plan: localized("onboarding.plan.illustration", "街角的出发点，带一条规划的路线")
        case Page.free: localized("onboarding.free.illustration", "手机收到返程提醒")
        default: localized("onboarding.intro.illustration", "街区的散步路线")
        }
    }

    private var primaryButtonTitle: String {
        switch page {
        case Page.plan: localized("onboarding.plan.action", "开启定位")
        case Page.free: localized("onboarding.free.action", "开启返程提醒")
        default: localized("onboarding.intro.action", "开始")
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

    /// 屏 3 主按钮：先完成引导，再请求通知授权。
    /// 授权允许、拒绝或系统弹窗没出现，都离开引导；弹窗照常出现。
    private func requestNotificationThenFinish() {
        let scheduler = notifications
        onboarding.completeAndRequestNotifications { await scheduler.requestAuthorization() }
    }
}

/// 引导完成标记：可观察、落盘，只用于下次启动跳过引导。
@MainActor
@Observable
final class OnboardingState {
    /// 沿用旧键，已看过引导的用户不重看。
    static let storageKey = "walking.hasSeenOnboarding"

    private(set) var isComplete: Bool
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isComplete = defaults.bool(forKey: Self.storageKey)
    }

    /// 点第三屏主按钮即完成；通知、定位等权限结果都不参与。
    func complete() {
        isComplete = true
        defaults.set(true, forKey: Self.storageKey)
    }

    /// 第三屏主按钮：先完成引导，再请求通知授权。
    /// 授权允许、拒绝或系统弹窗没出现，完成标记都已落盘。
    @discardableResult
    func completeAndRequestNotifications(
        _ requestAuthorization: @escaping @MainActor () async -> Bool
    ) -> Task<Void, Never> {
        complete()
        return Task { _ = await requestAuthorization() }
    }
}
