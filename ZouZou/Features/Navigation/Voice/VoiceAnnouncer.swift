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

/// 一条待播报的句子及其语音。标识符不可用时按语言请求系统语音。
struct SpeechUtterance: Equatable, Sendable {
    let text: String
    let volume: Float
    let voiceIdentifier: String?
    let voiceLanguage: String
}

enum NavigationSpeech {
    case start, distance(Int), offRoute(Int), backOnRoute, rerouting, updated, fastest, rerouteFailed, arrived, refreshed

    enum Language: String {
        case zh, en, ja

        init?(locale: String) {
            self.init(rawValue: SystemSpeechVoice.languageCode(locale))
        }
    }

    func text(in language: Language) -> String {
        let copy: (zh: String, en: String, ja: String)
        switch self {
        case .start:
            copy = ("开始导航", "Starting navigation.", "ナビを開始します。")
        case .distance(let meters):
            copy = ("前方 \(meters) 米", "In \(meters) meters", "\(meters)メートル先")
        case .offRoute(let meters):
            copy = ("已偏离路线，请返回，约 \(meters) 米", "Off route. Return to the route, about \(meters) meters away.",
                    "ルートを外れました。約\(meters)メートル先のルートに戻ってください。")
        case .backOnRoute:
            copy = ("已回到路线", "Back on route.", "ルートに戻りました。")
        case .rerouting:
            copy = ("已偏离路线，正在重算路线", "Off route. Recalculating.", "ルートを外れました。再検索します。")
        case .updated:
            copy = ("路线已更新。", "Route updated.", "ルートを更新しました。")
        case .fastest:
            copy = ("已超出计划时长，改为最快路线", "Planned time exceeded. Taking the fastest route.",
                    "予定時間を過ぎました。最速ルートに切り替えます。")
        case .rerouteFailed:
            copy = ("路线重算失败，请返回原路线", "Couldn't recalculate. Return to the original route.",
                    "ルートを再検索できませんでした。元のルートに戻ってください。")
        case .arrived:
            copy = ("已到达目的地", "You've arrived at your destination.", "目的地に到着しました。")
        case .refreshed:
            copy = ("已换一条路线", "Switched to a different route.", "別のルートに切り替えました。")
        }
        return switch language {
        case .zh: copy.zh
        case .en: copy.en
        case .ja: copy.ja
        }
    }

    func text(in language: Language, then instruction: String?) -> String {
        let prefix = text(in: language)
        switch (self, language, instruction) {
        case (.distance, .ja, let instruction): return prefix + "。" + (instruction ?? "")
        case (.distance, .zh, let instruction?): return prefix + "，" + instruction
        case (.distance, _, let instruction?): return prefix + ", " + instruction
        case (.distance, _, nil): return prefix + "."
        case (.updated, .zh, nil): return prefix + "继续沿路线前进"
        case (_, _, nil): return prefix
        case (_, .zh, let instruction?), (_, .ja, let instruction?): return prefix + instruction
        case (_, _, let instruction?): return prefix + " " + instruction
        }
    }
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
        if let maneuver = NavigationTurnText.maneuver(for: text) { return maneuver.language }
        let action = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if action.range(of: #"^(?:turn (?:left|right)|take a (?:left|right)|head (?:north|south|east|west)|continue (?:onto|on|along|straight)|at the roundabout)\b"#,
                        options: .regularExpression) != nil { return "en" }
        if action.range(of: #"^(?:向?[左右][转轉]|(?:继续|繼續)?直行)"#, options: .regularExpression) != nil { return "zh" }
        if action.range(of: #"[ぁ-ゖァ-ヺ]"#, options: .regularExpression) != nil { return "ja" }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return nil }
        return language.rawValue
    }

    static func locale(for language: String, deviceLanguage: String) -> String {
        switch language {
        case "zh-Hans", "zh-Hant", "zh": "zh-CN"
        case languageCode(deviceLanguage): deviceLanguage
        case "en": "en-US"
        case "ja": "ja-JP"
        default: language
        }
    }

    static func preferredIdentifier(from entries: [Entry], language: String) -> String? {
        let code = languageCode(language)
        let matching = entries.filter { $0.isSystemBundled && languageCode($0.language) == code }
            .sorted { $0.identifier < $1.identifier }
        func best(in voices: [Entry]) -> Entry? {
            let exact = voices.first { $0.language.caseInsensitiveCompare(language) == .orderedSame }
            if let exact { return exact }
            if code == "zh" {
                let script = Locale.Language(identifier: language).script
                if let sameScript = voices.first(where: { Locale.Language(identifier: $0.language).script == script }) {
                    return sameScript
                }
            }
            return voices.first
        }
        return (best(in: matching.filter { $0.quality == .system }) ?? best(in: matching))?.identifier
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
    @ObservationIgnored private let deviceLanguage: () -> String
    @ObservationIgnored private var synthesizer: SpeechSynthesizing
    @ObservationIgnored private var isSessionActive = false
    /// 打断后置位：下一次播报前重建合成器、重新激活会话。
    @ObservationIgnored private var needsRecovery = false
    @ObservationIgnored private var interruptionObservers: [NSObjectProtocol] = []

    init(
        store: VoiceVolumeStore,
        session: AudioSessionControlling,
        synthesizerFactory: @escaping () -> SpeechSynthesizing,
        voiceEntries: @escaping () -> [SystemSpeechVoice.Entry] = { SystemSpeechVoice.systemEntries() },
        deviceLanguage: @escaping () -> String = { AVSpeechSynthesisVoice.currentLanguageCode() }
    ) {
        self.store = store
        self.volume = store.volume
        self.session = session
        self.synthesizerFactory = synthesizerFactory
        self.synthesizer = synthesizerFactory()
        self.voiceEntries = voiceEntries
        self.deviceLanguage = deviceLanguage
        installSynthesizer(self.synthesizer)
    }

    convenience init(
        store: VoiceVolumeStore,
        synthesizer: SpeechSynthesizing,
        session: AudioSessionControlling,
        voiceEntries: @escaping () -> [SystemSpeechVoice.Entry] = { SystemSpeechVoice.systemEntries() },
        deviceLanguage: @escaping () -> String = { AVSpeechSynthesisVoice.currentLanguageCode() }
    ) {
        self.init(
            store: store,
            session: session,
            synthesizerFactory: { synthesizer },
            voiceEntries: voiceEntries,
            deviceLanguage: deviceLanguage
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
        announce(volume.confirmationText, language: "zh-CN")
    }

    /// 播一句。选「无」时什么都不做。
    func announce(_ text: String, language: String? = nil) {
        guard volume.isSpeechEnabled else { return }
        let device = deviceLanguage()
        let locale = SystemSpeechVoice.locale(for: language ?? SystemSpeechVoice.language(of: text) ?? device, deviceLanguage: device)
        speak([utterance(text, locale: locale, voices: voiceEntries())])
    }

    func announce(_ prompt: NavigationSpeech, instruction: String? = nil, languageHint: String?) -> String {
        let device = deviceLanguage()
        let language = instruction.flatMap(SystemSpeechVoice.language) ?? languageHint ?? device
        let instructionLocale = SystemSpeechVoice.locale(for: language, deviceLanguage: device)
        let voices = volume.isSpeechEnabled ? voiceEntries() : []
        let promptLocale = localizedPromptLocale(preferred: instructionLocale, device: device, voices: voices)
        let copyLanguage = NavigationSpeech.Language(locale: promptLocale) ?? .en
        if let instruction, copyLanguage != NavigationSpeech.Language(locale: instructionLocale) {
            // 保留原指令的语言设置，让系统分别处理提示和路名。
            let prefix = prompt.text(in: copyLanguage, then: nil)
            speak([utterance(prefix, locale: promptLocale, voices: voices),
                   utterance(instruction, locale: instructionLocale, voices: voices)])
            return "\(prefix) \(instruction)"
        }
        let text = prompt.text(in: copyLanguage, then: instruction)
        speak([utterance(text, locale: promptLocale, voices: voices)])
        return text
    }

    private func localizedPromptLocale(preferred: String, device: String, voices: [SystemSpeechVoice.Entry]) -> String {
        if NavigationSpeech.Language(locale: preferred) != nil { return preferred }
        let supported = [device, "en-US", "zh-CN", "ja-JP"]
            .filter { NavigationSpeech.Language(locale: $0) != nil }
        if let available = supported.first(where: { SystemSpeechVoice.preferredIdentifier(from: voices, language: $0) != nil }) {
            return available
        }
        return NavigationSpeech.Language(locale: device) != nil ? device : supported.first ?? "en-US"
    }

    private func utterance(_ text: String, locale: String, voices: [SystemSpeechVoice.Entry]) -> SpeechUtterance {
        SpeechUtterance(text: text, volume: volume.ratio,
                        voiceIdentifier: SystemSpeechVoice.preferredIdentifier(from: voices, language: locale),
                        voiceLanguage: locale)
    }

    private func speak(_ utterances: [SpeechUtterance]) {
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
        for utterance in utterances { synthesizer.speak(utterance) }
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
            voiceEntries: { [] },
            deviceLanguage: { "zh-CN" }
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
            speech.voice = AVSpeechSynthesisVoice(language: utterance.voiceLanguage)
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
