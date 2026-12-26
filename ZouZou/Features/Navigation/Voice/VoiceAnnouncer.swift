@preconcurrency import AVFoundation
import Foundation
import NaturalLanguage
import Observation

/// 播报音量档位：大 / 中 / 小 / 无。无 = 完全不出声（只震动）。默认「中」。
enum VoiceVolume: String, CaseIterable, Identifiable, Sendable {
    case loud
    case medium
    case soft
    case off

    static let `default`: VoiceVolume = .medium

    var id: String { rawValue }

    var title: String { title(in: .simplifiedChinese) }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .loud: language.navigationString("nav.volume.loud", "大")
        case .medium: language.navigationString("nav.volume.medium", "中")
        case .soft: language.navigationString("nav.volume.soft", "小")
        case .off: language.navigationString("nav.volume.off", "无")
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

    var confirmationText: String { confirmationText(in: .simplifiedChinese) }
    var buttonAccessibilityValue: String { buttonAccessibilityValue(in: .simplifiedChinese) }
    var accessibilityAnnouncementText: String { accessibilityAnnouncementText(in: .simplifiedChinese) }
    static var accessibilityControlLabel: String { accessibilityControlLabel(in: .simplifiedChinese) }
    static var accessibilityControlHint: String { accessibilityControlHint(in: .simplifiedChinese) }

    func confirmationText(in language: AppLanguage) -> String {
        language.navigationString("nav.volume.confirmation", "音量：\(title(in: language))")
    }

    static func accessibilityControlLabel(in language: AppLanguage) -> String {
        language.navigationString("nav.volume.label", "音量")
    }

    static func accessibilityControlHint(in language: AppLanguage) -> String {
        language.navigationString("nav.volume.hint", "轻点两下切换")
    }

    func buttonAccessibilityValue(in language: AppLanguage) -> String {
        isSpeechEnabled ? title(in: language) : language.navigationString("nav.volume.muted", "无，播报已关闭，仍然会震动")
    }

    func accessibilityAnnouncementText(in language: AppLanguage) -> String {
        language.navigationString("nav.volume.announcement", "音量，\(buttonAccessibilityValue(in: language))")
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

/// 一条待播报的句子：文本、音量比例、语音标识符和备用语言。
struct SpeechUtterance: Equatable, Sendable {
    let text: String
    let volume: Float
    let voiceIdentifier: String?
    let voiceLanguage: String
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

/// 系统语音列表与语言匹配。
enum SystemSpeechVoice {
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

    static func languageCode(_ identifier: String) -> String {
        Locale.Language(identifier: identifier).languageCode?.identifier ?? identifier
    }

    static func language(of text: String) -> String? {
        let maneuver = NavigationTurnText.maneuver(for: text)
        if let maneuver, maneuver.language != "zh" {
            return maneuver.language
        }
        let action = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if maneuver?.language == "zh"
            || action.range(of: #"^(?:向?[左右][转轉]|(?:继续|繼續)?直行)"#, options: .regularExpression) != nil {
            // 拆分动作和路名时会移除「進入」等能区分繁简的字。
            let isTraditional = text.range(of: #"[轉繼]|進入|沿著|環島"#, options: .regularExpression) != nil
            return isTraditional ? "zh-Hant" : "zh-Hans"
        }
        if action.range(of: #"^(?:(?:turn|keep) (?:left|right)|take a (?:left|right)|head (?:north|south|east|west)|continue (?:onto|on|along|straight)|at the roundabout)\b"#,
                        options: .regularExpression) != nil { return "en" }
        if action.range(of: #"[ぁ-ゖァ-ヺ]"#, options: .regularExpression) != nil { return "ja" }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }

    static func locale(for language: String) -> String {
        let tag = Locale.Language(identifier: language)
        if tag.region != nil { return language }
        if languageCode(language) == "zh" {
            return tag.script == .hanTraditional ? "zh-TW" : "zh-CN"
        }
        switch language {
        case "en": return "en-US"
        case "ja": return "ja-JP"
        case "es": return "es-ES"
        case "pt": return "pt-BR"
        default: return language
        }
    }

    static func preferredIdentifier(from entries: [Entry], language: String) -> String? {
        let code = languageCode(language)
        let matching = entries.filter { $0.isSystemBundled && languageCode($0.language) == code }
            .sorted { $0.identifier < $1.identifier }
        let exact = matching.filter { $0.language.caseInsensitiveCompare(language) == .orderedSame }
        if language.caseInsensitiveCompare("zh-CN") == .orderedSame,
           let voice = exact.first(where: { $0.quality == .premium }) ?? exact.first(where: { $0.quality == .enhanced }) {
            return voice.identifier
        }
        let script = Locale.Language(identifier: language).script
        let sameScript = matching.filter { Locale.Language(identifier: $0.language).script == script }
        let candidateGroups = script == .hanTraditional ? [exact, sameScript] : [exact, sameScript, matching]
        for candidates in candidateGroups {
            if let voice = candidates.first(where: { $0.quality == .system }) ?? candidates.first {
                return voice.identifier
            }
        }
        return nil
    }

    /// 真机上的系统语音列表（首次读取后缓存，避免每次播报重复跨进程枚举阻塞主线程）。
    private static let cachedSystemEntries: [Entry] = AVSpeechSynthesisVoice.speechVoices().map { voice in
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

    static func systemEntries() -> [Entry] {
        cachedSystemEntries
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
    @ObservationIgnored private let voiceEntries: () -> [SystemSpeechVoice.Entry]
    @ObservationIgnored private var synthesizer: SpeechSynthesizing
    @ObservationIgnored private var isSessionActive = false
    @ObservationIgnored private var isFinishingArrival = false
    /// 打断后置位：下一次播报前重建合成器、重新激活会话。
    @ObservationIgnored private var needsRecovery = false
    @ObservationIgnored private var interruptionObservers: [NSObjectProtocol] = []

    init(
        store: VoiceVolumeStore,
        session: AudioSessionControlling,
        synthesizerFactory: @escaping () -> SpeechSynthesizing,
        voiceEntries: @escaping () -> [SystemSpeechVoice.Entry] = { SystemSpeechVoice.systemEntries() }
    ) {
        self.store = store
        self.volume = store.volume
        self.session = session
        self.synthesizerFactory = synthesizerFactory
        self.synthesizer = synthesizerFactory()
        self.voiceEntries = voiceEntries
        installSynthesizer(self.synthesizer)
    }

    convenience init(
        store: VoiceVolumeStore,
        synthesizer: SpeechSynthesizing,
        session: AudioSessionControlling,
        voiceEntries: @escaping () -> [SystemSpeechVoice.Entry] = { SystemSpeechVoice.systemEntries() }
    ) {
        self.init(
            store: store,
            session: session,
            synthesizerFactory: { synthesizer },
            voiceEntries: voiceEntries
        )
    }

    /// 导航开始：备好音频会话。选「无」时不激活，免得白白压住别人的音乐。
    func prepareForAnnouncements() throws {
        if isFinishingArrival { finish() }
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
    func cycleVolume(language: AppLanguage = .simplifiedChinese) -> VoiceVolume {
        setVolume(volume.next)
        announceConfirmation(language: language)
        return volume
    }

    /// 按当前档念一遍档位确认。
    func announceConfirmation(language: AppLanguage = .simplifiedChinese) {
        announce(volume.confirmationText(in: language), language: language.rawValue)
    }

    func announce(_ text: String, language: String = "zh-CN") {
        announce([(text, language)])
    }

    func announce(_ parts: [(text: String, language: String)]) {
        guard !isFinishingArrival, volume.isSpeechEnabled, recoverIfNeeded() else { return }
        if !isSessionActive {
            do {
                try session.activate()
                isSessionActive = true
            } catch {
                return
            }
        }
        let voices = voiceEntries()
        for (text, language) in parts {
            let locale = SystemSpeechVoice.locale(for: language)
            synthesizer.speak(SpeechUtterance(
                text: text,
                volume: volume.ratio,
                voiceIdentifier: SystemSpeechVoice.preferredIdentifier(from: voices, language: locale),
                voiceLanguage: locale
            ))
        }
    }

    /// 到达提示替换尚未播完的导航指令，播完后释放会话。
    func announceArrival(_ text: String, language: String) {
        if synthesizer.isSpeaking { synthesizer.stop() }
        announce(text, language: language)
        isFinishingArrival = synthesizer.isSpeaking
        releaseSessionWhenIdle()
    }

    /// 导航结束：停声、释放音频会话。
    func finish() {
        isFinishingArrival = false
        needsRecovery = false
        synthesizer.stop()
        releaseSessionWhenIdle()
    }

    /// 打断开始：停掉正在说的，记下需要恢复；被截断的句子不重播。
    func handleInterruptionBegan() {
        isFinishingArrival = false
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
        guard !synthesizer.isSpeaking, isFinishingArrival || !volume.isSpeechEnabled else { return }
        isFinishingArrival = false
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
    /// 真机：系统语音 + 系统音频会话；档位存在标准偏好里。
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
            voiceEntries: { [] }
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

/// 真机语音合成器：AVSpeechSynthesizer 的薄壳。
/// 句子排队说；排队的全部说完或取消后才通知 onFinishSpeaking。
@MainActor
final class SystemSpeechSynthesizer: NSObject, SpeechSynthesizing, @preconcurrency AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var pending: Set<ObjectIdentifier> = []
    var onFinishSpeaking: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isSpeaking: Bool { !pending.isEmpty }

    func speak(_ utterance: SpeechUtterance) {
        let speech = AVSpeechUtterance(string: utterance.text)
        if let identifier = utterance.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            speech.voice = voice
        } else {
            speech.voice = AVSpeechSynthesisVoice(language: utterance.voiceLanguage)
        }
        speech.volume = utterance.volume
        speech.rate = 0.48
        pending.insert(ObjectIdentifier(speech))
        synthesizer.speak(speech)
    }

    func stop() {
        pending.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        utteranceEnded(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        utteranceEnded(utterance)
    }

    private func utteranceEnded(_ utterance: AVSpeechUtterance) {
        if pending.remove(ObjectIdentifier(utterance)) != nil, pending.isEmpty { onFinishSpeaking?() }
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
