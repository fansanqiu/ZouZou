import SwiftUI

/// 导航中的音量按钮（R4 设计稿）。档位图标与切换动效在这里；外框与定位按钮共用 `navigationRoundButton()`。
///
/// - 轻点：大 → 中 → 小 → 无 → 大，图标当即换，不弹任何东西；新档念一遍「音量：中」，
///   无档只震动不出声。
/// - 长按：什么都不做（范三球 12-07 定，小卡和胶囊都去掉）。
/// - 旁白：label「音量」、value 当前档、hint「轻点两下切换」；不做上下滑调档，没有自定义操作。
struct VoiceVolumeControl: View {
    let announcer: VoiceAnnouncer

    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hapticCount = 0

    static let iconSwapSeconds: Double = 0.22

    private var volume: VoiceVolume { announcer.volume }

    /// 新图标从 0.7 倍、40% 透明度长到原样；旧图标同时间淡出，两层叠在同一位置。
    private var iconTransition: AnyTransition {
        guard !reduceMotion else { return .identity }
        return .asymmetric(
            insertion: .scale(scale: 0.7)
                .combined(with: .modifier(active: IconOpacity(0.4), identity: IconOpacity(1))),
            removal: .opacity
        )
    }

    var body: some View {
        Button(action: cycle) {
            ZStack {
                Image(systemName: volume.symbolName)
                    .font(.system(size: 22))
                    .foregroundStyle(volume.isSpeechEnabled ? Color.primary : Color.secondary)
                    .id(volume)
                    .transition(iconTransition)
            }
            .frame(width: NavigationRoundButton.iconSize, height: NavigationRoundButton.iconSize)
            .animation(reduceMotion ? nil : .easeOut(duration: Self.iconSwapSeconds), value: volume)
        }
        .mapGlassCircleButton()
        .sensoryFeedback(.selection, trigger: hapticCount)
        .accessibilityLabel(VoiceVolume.accessibilityControlLabel(in: language))
        .accessibilityValue(volume.buttonAccessibilityValue(in: language))
        .accessibilityHint(VoiceVolume.accessibilityControlHint(in: language))
    }

    /// 点一下换档：念新档位（无档不出声），读屏念一次新档，震一下。界面上只有图标在变。
    private func cycle() {
        announcer.cycleVolume(language: language)
        hapticCount += 1
        AccessibilityNotification.Announcement(announcer.volume.accessibilityAnnouncementText(in: language)).post()
    }
}

private struct IconOpacity: ViewModifier {
    let opacity: Double
    init(_ opacity: Double) { self.opacity = opacity }
    func body(content: Content) -> some View { content.opacity(opacity) }
}
