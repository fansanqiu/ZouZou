@preconcurrency import AVFoundation
import Foundation
import Observation

/// 播报音量档位：大 / 中 / 小 / 无。无 = 完全不出声（只震动）。默认「中」。
enum VoiceVolume: String, CaseIterable, Identifiable, Sendable {
    case loud
    case medium
    case soft
    case off

    static let `default`: VoiceVolume = .medium

    var id: String { rawValue }

    /// 面板上的字：大 / 中 / 小 / 无。
    var title: String {
        switch self {
        case .loud: "大"
        case .medium: "中"
        case .soft: "小"
        case .off: "无"
        }
    }

    /// 相对系统音量的比例；无 = 0。
    var ratio: Float {
        switch self {
        case .loud: 1.0
        case .medium: 0.65
        case .soft: 0.35
        case .off: 0
        }
    }

    var isSpeechEnabled: Bool { self != .off }

    /// 点一下的循环顺序：大 → 中 → 小 → 无 → 大。
    var next: VoiceVolume {
        switch self {
        case .loud: .medium
        case .medium: .soft
        case .soft: .off
        case .off: .loud
        }
    }

    /// SF Symbols：speaker.wave.3 / 2 / 1 / slash（实心）。
    var symbolName: String {
        switch self {
        case .loud: "speaker.wave.3.fill"
        case .medium: "speaker.wave.2.fill"
        case .soft: "speaker.wave.1.fill"
        case .off: "speaker.slash.fill"
        }
    }

    /// 换档确认：出声念的那一句（无档不出声）。
    var confirmationText: String { "音量：\(title)" }

    // MARK: 读屏文案（Camo 定稿，一字不改）

    static let accessibilityControlLabel = "音量"
    static let accessibilityControlHint = "轻点两下切换"

    /// 按钮读「音量，中。轻点两下切换。」：label + value + hint。
    var buttonAccessibilityValue: String {
        isSpeechEnabled ? title : "\(title)，播报已关闭，仍然会震动"
    }

    /// 每次切档读屏主动念的这一句（Camo 定稿）。无档没有语音，全靠这句知道切成功了。
    var accessibilityAnnouncementText: String {
        "音量，\(buttonAccessibilityValue)"
    }
}

/// 播报音量的持久化。只存档位，跨启动保留；认不出的值按默认「中」。
struct VoiceVolumeStore {
    static let storageKey = "voiceVolume"

    var preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
    }

    var volume: VoiceVolume {
        get {
            guard let raw = preferences.string(forKey: Self.storageKey) else { return .default }
            return VoiceVolume(rawValue: raw) ?? .default
        }
        nonmutating set {
            preferences.set(newValue.rawValue, forKey: Self.storageKey)
        }
    }
}

/// 一条待播报的句子：文本、音量比例、中文语音标识符。
struct SpeechUtterance: Equatable, Sendable {
    let text: String
    let volume: Float
    let voiceIdentifier: String?
}

/// 语音合成接缝：测试替身只记录真正开口的句子，不碰 AVFoundation。
/// 和 VoiceAnnouncer 一样留在主线程，合成器回调也回主线程。
@MainActor
protocol SpeechSynthesizing: AnyObject {
    var isSpeaking: Bool { get }
    /// 排队的句子全部说完或被取消时调用。
    var onFinishSpeaking: (() -> Void)? { get set }
    func speak(_ utterance: SpeechUtterance)
    func stop()
}

/// 音频会话接缝：负责激活／释放，保证锁屏和侧面静音键不影响播报。
protocol AudioSessionControlling: AnyObject {
    func activate() throws
    func deactivate()
}

/// 播报用的系统音频配置：playback 让侧面静音键失效、锁屏继续播；duckOthers 沿用原有行为，播报时压低别人的音乐。
enum AnnouncementAudioConfiguration {
    static let category: AVAudioSession.Category = .playback
    static let mode: AVAudioSession.Mode = .spokenAudio
    static let options: AVAudioSession.CategoryOptions = .duckOthers
}

/// 系统语音的候选来源（纯数据，方便测试挑中文系统语音）。
enum SystemChineseVoice {
    enum Quality: Sendable {
        case system
        case enhanced
        case premium
    }

    struct Entry: Equatable, Sendable {
        let identifier: String
        let language: String
        let quality: Quality
        let isSystemBundled: Bool
    }

    /// 只用系统内置的中文语音：中文、Apple 自带、默认质量（高质量语音包需要下载，不算）。
    /// 优先 zh-CN，其次其他 zh，最后没有就交给系统默认。
    static func preferredIdentifier(from entries: [Entry]) -> String? {
        let chinese = entries.filter {
            $0.language.lowercased().hasPrefix("zh") && $0.isSystemBundled && $0.quality == .system
        }
        if let mainland = chinese.first(where: { $0.language.caseInsensitiveCompare("zh-CN") == .orderedSame }) {
            return mainland.identifier
        }
        if let simplified = chinese.first(where: { $0.language.lowercased().hasPrefix("zh-hans") }) {
            return simplified.identifier
        }
        return chinese.first?.identifier
    }

    /// 真机上的系统语音列表。
    static func systemEntries() -> [Entry] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            Entry(
                identifier: voice.identifier,
                language: voice.language,
                quality: {
                    switch voice.quality {
                    case .premium: .premium
                    case .enhanced: .enhanced
                    default: .system
                    }
                }(),
                isSystemBundled: voice.identifier.hasPrefix("com.apple.")
            )
        }
    }

    static func preferredVoiceIdentifier() -> String? {
        preferredIdentifier(from: systemEntries())
    }
}

/// 导航播报：档位、持久化、音频会话、打断恢复都收在这里。
///
/// 打断（电话、Siri、别的 App 抢音频）时立刻停止并且**丢掉**被截断的那一句，不排队重播；
/// 下一次播报前重建语音合成器并重新激活音频会话。音频会话当时回不来（比如还在通话中），
/// 这一条也丢掉，等再下一条。
@MainActor
@Observable
final class VoiceAnnouncer {
    enum AudioError: Error {
        case activationFailed
    }

    private(set) var volume: VoiceVolume

    @ObservationIgnored private let store: VoiceVolumeStore
    @ObservationIgnored private let session: AudioSessionControlling
    @ObservationIgnored private let synthesizerFactory: () -> SpeechSynthesizing
    @ObservationIgnored private let voiceIdentifier: () -> String?
    @ObservationIgnored private var synthesizer: SpeechSynthesizing
    @ObservationIgnored private var isSessionActive = false
    /// 打断后置位：下一次播报前重建合成器、重新激活会话。
    @ObservationIgnored private var needsRecovery = false
    @ObservationIgnored private var interruptionObservers: [NSObjectProtocol] = []

    init(
        store: VoiceVolumeStore,
        session: AudioSessionControlling,
        synthesizerFactory: @escaping () -> SpeechSynthesizing,
        voiceIdentifier: @escaping () -> String? = { SystemChineseVoice.preferredVoiceIdentifier() }
    ) {
        self.store = store
        self.volume = store.volume
        self.session = session
        self.synthesizerFactory = synthesizerFactory
        self.synthesizer = synthesizerFactory()
        self.voiceIdentifier = voiceIdentifier
        installSynthesizer(self.synthesizer)
    }

    convenience init(
        store: VoiceVolumeStore,
        synthesizer: SpeechSynthesizing,
        session: AudioSessionControlling,
        voiceIdentifier: @escaping () -> String? = { SystemChineseVoice.preferredVoiceIdentifier() }
    ) {
        self.init(
            store: store,
            session: session,
            synthesizerFactory: { synthesizer },
            voiceIdentifier: voiceIdentifier
        )
    }

    /// 导航开始：备好音频会话。选「无」时不激活，免得白白压住别人的音乐。
    func prepareForAnnouncements() throws {
        guard volume.isSpeechEnabled else { return }
        try session.activate()
        isSessionActive = true
    }

    /// 换档。不打断正在说的句子，新档从下一句生效（每句音量在开口时定下）。
    /// 换到「无」：空闲时立即释放音频会话；正在说就等这一句说完再释放，别人的音乐才会恢复。
    func setVolume(_ level: VoiceVolume) {
        guard level != volume else { return }
        volume = level
        store.volume = level
        if !level.isSpeechEnabled { releaseSessionWhenIdle() }
    }

    /// 点一下：切到下一档，并按新档念「音量：中」。无档不出声（震动由界面层负责）。
    @discardableResult
    func cycleVolume() -> VoiceVolume {
        setVolume(volume.next)
        announceConfirmation()
        return volume
    }

    /// 按当前档念一遍档位确认。
    func announceConfirmation() {
        announce(volume.confirmationText)
    }

    /// 播一句。选「无」时什么都不做。
    func announce(_ text: String) {
        guard volume.isSpeechEnabled else { return }
        guard recoverIfNeeded() else { return }
        if !isSessionActive {
            do {
                try session.activate()
                isSessionActive = true
            } catch {
                return
            }
        }
        synthesizer.speak(
            SpeechUtterance(
                text: text,
                volume: volume.ratio,
                voiceIdentifier: voiceIdentifier()
            )
        )
    }

    /// 导航结束：停声、释放音频会话。
    func finish() {
        synthesizer.stop()
        isSessionActive = false
        needsRecovery = false
        session.deactivate()
    }

    /// 打断开始：停掉正在说的，记下需要恢复；被截断的句子不重播。
    func handleInterruptionBegan() {
        if synthesizer.isSpeaking {
            synthesizer.stop()
        }
        isSessionActive = false
        needsRecovery = true
    }

    /// 打断结束：不自动补播，也不急着抢别人的音频；下一次播报时再恢复。
    func handleInterruptionEnded(shouldResume _: Bool) {
        needsRecovery = true
    }

    /// 真机接上系统音频会话和打断通知。
    func observeInterruptions(center: NotificationCenter = .default) {
        let began = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor in
                switch type {
                case .began:
                    self?.handleInterruptionBegan()
                case .ended:
                    self?.handleInterruptionEnded(shouldResume: false)
                default:
                    break
                }
            }
        }
        let reset = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleInterruptionBegan()
            }
        }
        interruptionObservers = [began, reset]
    }

    /// 打断后恢复：重建合成器、重新激活会话。回不来就丢掉这一条，等下一句再试。
    private func recoverIfNeeded() -> Bool {
        guard needsRecovery else { return true }
        installSynthesizer(synthesizerFactory())
        do {
            try session.activate()
            isSessionActive = true
            needsRecovery = false
            return true
        } catch {
            isSessionActive = false
            return false
        }
    }

    private func installSynthesizer(_ new: SpeechSynthesizing) {
        synthesizer.onFinishSpeaking = nil
        synthesizer = new
        new.onFinishSpeaking = { [weak self] in
            MainActor.assumeIsolated { self?.synthesizerDidFinish() }
        }
    }

    private func synthesizerDidFinish() {
        guard !volume.isSpeechEnabled else { return }
        releaseSessionWhenIdle()
    }

    private func releaseSessionWhenIdle() {
        guard !synthesizer.isSpeaking else { return }  // 说完再放，回调里会再来一次
        guard isSessionActive else { return }
        isSessionActive = false
        session.deactivate()
    }
}

extension VoiceAnnouncer {
    /// 真机：系统中文语音 + 系统音频会话；档位存在标准偏好里。
    static func system() -> VoiceAnnouncer {
        VoiceAnnouncer(
            store: VoiceVolumeStore(),
            session: SystemAudioSession(),
            synthesizerFactory: { SystemSpeechSynthesizer() }
        )
    }

    /// 不出声：单元测试和预览用。档位存在一次性的偏好里，不碰用户的设置。
    static func silent() -> VoiceAnnouncer {
        VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: UserDefaults(suiteName: "VoiceAnnouncer.silent.\(UUID().uuidString)") ?? .standard),
            session: SilentAudioSession(),
            synthesizerFactory: { SilentSpeechSynthesizer() },
            voiceIdentifier: { nil }
        )
    }
}

@MainActor
private final class SilentSpeechSynthesizer: SpeechSynthesizing {
    var isSpeaking: Bool { false }
    var onFinishSpeaking: (() -> Void)?
    func speak(_ utterance: SpeechUtterance) {}
    func stop() {}
}

private final class SilentAudioSession: AudioSessionControlling {
    func activate() throws {}
    func deactivate() {}
}

/// 真机语音合成器：AVSpeechSynthesizer 的薄壳，只认系统中文语音。
/// 句子排队说；排队的全部说完或取消后才通知 onFinishSpeaking。
@MainActor
final class SystemSpeechSynthesizer: NSObject, SpeechSynthesizing, @preconcurrency AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var pending = 0
    var onFinishSpeaking: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { pending > 0 }

    func speak(_ utterance: SpeechUtterance) {
        let speech = AVSpeechUtterance(string: utterance.text)
        if let identifier = utterance.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            speech.voice = voice
        } else {
            speech.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }
        speech.volume = utterance.volume
        speech.rate = 0.48
        pending += 1
        synthesizer.speak(speech)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        utteranceEnded()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        utteranceEnded()
    }

    private func utteranceEnded() {
        pending = max(0, pending - 1)
        if pending == 0 { onFinishSpeaking?() }
    }
}

/// 真机音频会话：playback + spokenAudio + duckOthers，侧面静音键不影响、锁屏继续播。
final class SystemAudioSession: AudioSessionControlling {
    func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            AnnouncementAudioConfiguration.category,
            mode: AnnouncementAudioConfiguration.mode,
            options: AnnouncementAudioConfiguration.options
        )
        try session.setActive(true)
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
