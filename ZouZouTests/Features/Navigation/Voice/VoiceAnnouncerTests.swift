import Foundation
import Testing
@testable import ZouZou

/// 播报音量的纯逻辑与接缝：档位映射、循环顺序、持久化、静音、打断恢复、被打断的播报不重放。
@MainActor
struct VoiceAnnouncerTests {
    // MARK: - 档位

    @Test func volumeRatiosMatchLevels() {
        #expect(VoiceVolume.loud.ratio == 1.0)
        #expect(VoiceVolume.medium.ratio == 0.65)
        #expect(VoiceVolume.soft.ratio == 0.35)
        #expect(VoiceVolume.off.ratio == 0)
    }

    @Test func levelsAreExactlyFourInOrder() {
        #expect(VoiceVolume.allCases == [.loud, .medium, .soft, .off])
        #expect(VoiceVolume.allCases.map(\.title) == ["大", "中", "小", "无"])
    }

    @Test func tappingCyclesLoudToMediumToSoftToOffAndBack() {
        #expect(VoiceVolume.loud.next == .medium)
        #expect(VoiceVolume.medium.next == .soft)
        #expect(VoiceVolume.soft.next == .off)
        #expect(VoiceVolume.off.next == .loud)
    }

    @Test func offIsTheOnlyLevelThatSuppressesSpeech() {
        #expect(VoiceVolume.loud.isSpeechEnabled)
        #expect(VoiceVolume.medium.isSpeechEnabled)
        #expect(VoiceVolume.soft.isSpeechEnabled)
        #expect(!VoiceVolume.off.isSpeechEnabled)
    }

    @Test func symbolsFollowSpeakerWaveScale() {
        #expect(VoiceVolume.loud.symbolName == "speaker.wave.3.fill")
        #expect(VoiceVolume.medium.symbolName == "speaker.wave.2.fill")
        #expect(VoiceVolume.soft.symbolName == "speaker.wave.1.fill")
        #expect(VoiceVolume.off.symbolName == "speaker.slash.fill")
    }

    @Test func eachLevelHasItsOwnConfirmationSentence() {
        #expect(VoiceVolume.loud.confirmationText == "音量：大")
        #expect(VoiceVolume.medium.confirmationText == "音量：中")
        #expect(VoiceVolume.soft.confirmationText == "音量：小")
        #expect(VoiceVolume.off.confirmationText == "音量：无")
        #expect(VoiceVolume.off.confirmationText.isEmpty == false)  // 给 VoiceOver 读；无档不出声，只震动
    }

    @Test func voiceOverButtonReadsLevelAndHint() {
        #expect(VoiceVolume.accessibilityControlLabel == "音量")
        #expect(VoiceVolume.accessibilityControlHint == "轻点两下切换")
        #expect(VoiceVolume.loud.buttonAccessibilityValue == "大")
        #expect(VoiceVolume.medium.buttonAccessibilityValue == "中")
        #expect(VoiceVolume.soft.buttonAccessibilityValue == "小")
        #expect(VoiceVolume.off.buttonAccessibilityValue == "无，播报已关闭，仍然会震动")
    }

    @Test func voiceOverAnnouncementNamesTheNewLevel() {
        #expect(VoiceVolume.loud.accessibilityAnnouncementText == "音量，大")
        #expect(VoiceVolume.medium.accessibilityAnnouncementText == "音量，中")
        #expect(VoiceVolume.soft.accessibilityAnnouncementText == "音量，小")
        #expect(VoiceVolume.off.accessibilityAnnouncementText == "音量，无，播报已关闭，仍然会震动")
    }

    @Test func cyclingAdvancesPersistsAndConfirmsAtTheNewLevel() {
        let preferences = isolatedPreferences()
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(store: VoiceVolumeStore(preferences: preferences), synthesizer: synth, session: FakeAudioSession())

        announcer.cycleVolume()  // 中 -> 小
        #expect(announcer.volume == .soft)
        #expect(VoiceVolumeStore(preferences: preferences).volume == .soft)
        announcer.cycleVolume()  // 小 -> 无：只震动，不出声
        #expect(announcer.volume == .off)
        announcer.cycleVolume()  // 无 -> 大
        #expect(announcer.volume == .loud)

        #expect(synth.spoken.map(\.text) == ["音量：小", "音量：大"])
        #expect(synth.spoken.map(\.volume) == [0.35, 1.0])
        #expect(synth.stopCount == 0)
    }

    // MARK: - 持久化

    @Test func defaultVolumeIsMedium() {
        #expect(VoiceVolumeStore(preferences: isolatedPreferences()).volume == .medium)
        #expect(VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: FakeSpeechSynthesizer(),
            session: FakeAudioSession()
        ).volume == .medium)
    }

    @Test func volumeRoundTripsThroughPreferences() {
        let preferences = isolatedPreferences()
        let store = VoiceVolumeStore(preferences: preferences)

        store.volume = .soft
        #expect(VoiceVolumeStore(preferences: preferences).volume == .soft)

        store.volume = .off
        #expect(VoiceVolumeStore(preferences: preferences).volume == .off)

        store.volume = .loud
        #expect(VoiceVolumeStore(preferences: preferences).volume == .loud)
    }

    @Test func unknownStoredValueFallsBackToMedium() {
        let preferences = isolatedPreferences()
        preferences.set("吼", forKey: VoiceVolumeStore.storageKey)
        #expect(VoiceVolumeStore(preferences: preferences).volume == .medium)
    }

    // MARK: - 无档不出声

    @Test func offProducesNoSpeech() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        announcer.setVolume(.off)

        announcer.announce("前方 50 米，右转")
        announcer.announceConfirmation()

        #expect(synth.spoken.isEmpty)
        #expect(synth.stopCount == 0)
    }

    @Test func eachLevelScalesTheUtteranceVolume() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)

        for level in [VoiceVolume.loud, .medium, .soft] {
            announcer.setVolume(level)
            announcer.announce("语音")
        }

        #expect(synth.spoken.map(\.text) == ["语音", "语音", "语音"])
        #expect(synth.spoken.map(\.volume) == [1.0, 0.65, 0.35])
    }

    @Test func confirmationIsSpokenAtTheNewLevel() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)

        announcer.setVolume(.soft)
        announcer.announceConfirmation()

        #expect(synth.spoken.map(\.text) == ["音量：小"])
        #expect(synth.spoken.map(\.volume) == [0.35])
    }

    @Test func originalInstructionUsesTheSystemFallbackForItsLanguage() {
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: synth,
            session: FakeAudioSession(),
            voiceEntries: { [.init(identifier: "ja", language: "ja-JP", quality: .system, isSystemBundled: true)] }
        )
        let instruction = "Continue onto 新宿通り"
        let controller = NavigationController(usesSystemServices: false, announcer: announcer)
        let context = makeContext(steps: [.init(shapeIndex: 0, instruction: instruction)])

        controller.start(context: context, currentLocation: context.origin)

        #expect(synth.spoken.first?.text == instruction)
        #expect(synth.spoken.first?.voiceIdentifier == nil)
        #expect(synth.spoken.first?.voiceLanguage == "en-US")
    }

    @Test(arguments: [
        (SystemSpeechVoice.Quality.premium, "b-mandarin"),
        (.enhanced, "a-enhanced")
    ])
    func mandarinPrefersHigherQualityAppleVoicesInItsRegion(
        _ quality: SystemSpeechVoice.Quality,
        _ expectedIdentifier: String
    ) {
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: synth,
            session: FakeAudioSession(),
            voiceEntries: { [
                .init(identifier: "c-mandarin", language: "zh-CN", quality: quality, isSystemBundled: true),
                .init(identifier: "b-mandarin", language: "zh-CN", quality: quality, isSystemBundled: true),
                .init(identifier: "a-enhanced", language: "zh-CN", quality: .enhanced, isSystemBundled: true),
                .init(identifier: "system", language: "zh-CN", quality: .system, isSystemBundled: true),
                .init(identifier: "0-third-party", language: "zh-CN", quality: .premium, isSystemBundled: false)
            ] }
        )

        announcer.announce("前方 200 米，右转", language: "zh-Hans")

        #expect(synth.spoken.map(\.voiceIdentifier) == [expectedIdentifier])
    }

    @Test func chineseSystemVoiceIsUsed() {
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: synth,
            session: FakeAudioSession(),
            voiceEntries: { [
                .init(identifier: "com.apple.voice.compact.zh-CN.Tingting", language: "zh-CN", quality: .system, isSystemBundled: true)
            ] }
        )

        announcer.announce("语音")

        #expect(synth.spoken.first?.voiceIdentifier == "com.apple.voice.compact.zh-CN.Tingting")
    }

    @Test(arguments: [
        ("zh-CN", [
            SystemSpeechVoice.Entry(identifier: "cn", language: "zh-CN", quality: .system, isSystemBundled: true),
            .init(identifier: "tw-premium", language: "zh-TW", quality: .premium, isSystemBundled: true)
        ], "cn"),
        ("zh-CN", [
            .init(identifier: "a-tw-premium", language: "zh-TW", quality: .premium, isSystemBundled: true),
            .init(identifier: "tw", language: "zh-TW", quality: .system, isSystemBundled: true)
        ], "tw"),
        ("zh-TW", [
            .init(identifier: "cn", language: "zh-CN", quality: .system, isSystemBundled: true)
        ], nil),
        ("zh-CN", [
            .init(identifier: "third-party", language: "zh-CN", quality: .system, isSystemBundled: false)
        ], nil),
        ("zh-CN", [], nil)
    ])
    func chineseAnnouncementsKeepExistingVoiceFallbacks(
        _ language: String,
        _ entries: [SystemSpeechVoice.Entry],
        _ expectedIdentifier: String?
    ) {
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: synth,
            session: FakeAudioSession(),
            voiceEntries: { entries }
        )

        announcer.announce("右转", language: language)

        #expect(synth.spoken.map(\.voiceIdentifier) == [expectedIdentifier])
    }

    @Test func englishAnnouncementStillPrefersItsSystemVoice() {
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: synth,
            session: FakeAudioSession(),
            voiceEntries: { [
                .init(identifier: "a-en-premium", language: "en-US", quality: .premium, isSystemBundled: true),
                .init(identifier: "en", language: "en-US", quality: .system, isSystemBundled: true),
                .init(identifier: "cn-premium", language: "zh-CN", quality: .premium, isSystemBundled: true)
            ] }
        )

        announcer.announce("Continue onto Main Street", language: "en")

        #expect(synth.spoken.map(\.voiceIdentifier) == ["en"])
    }

    // MARK: - 换档不打断当前句

    @Test func switchingLevelMidAnnouncementDoesNotInterrupt() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        announcer.announce("前方 200 米，右转")

        announcer.setVolume(.soft)
        announcer.announce("前方 50 米，右转")

        #expect(synth.stopCount == 0)
        #expect(synth.spoken.map(\.volume) == [0.65, 0.35])  // 默认「中」→ 切「小」
    }

    @Test func switchingToOffMidAnnouncementLetsTheSentenceFinishThenReleasesAudio() {
        let preferences = isolatedPreferences()
        let session = FakeAudioSession()
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(store: VoiceVolumeStore(preferences: preferences), synthesizer: synth, session: session)
        try? announcer.prepareForAnnouncements()
        announcer.announce("前方 200 米，右转")

        announcer.setVolume(.off)
        #expect(synth.stopCount == 0)  // 不打断当前句
        #expect(session.deactivateCount == 0)

        synth.finishSpeaking()
        #expect(session.deactivateCount == 1)  // 说完再放掉，别人的音乐恢复

        announcer.announce("前方 50 米，右转")
        #expect(synth.spoken.count == 1)
    }

    @Test func rapidLevelChangesKeepTheLastOne() {
        let preferences = isolatedPreferences()
        let synth = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(store: VoiceVolumeStore(preferences: preferences), synthesizer: synth, session: FakeAudioSession())

        for level in [VoiceVolume.loud, .off, .soft, .loud, .off, .medium] {
            announcer.setVolume(level)
        }
        announcer.announce("语音")

        #expect(announcer.volume == .medium)
        #expect(VoiceVolumeStore(preferences: preferences).volume == .medium)
        #expect(synth.spoken.map(\.volume) == [0.65])
    }

    // MARK: - 音频会话

    @Test func sessionUsesPlaybackSoTheSilentSwitchIsIgnored() {
        #expect(AnnouncementAudioConfiguration.category == .playback)
        #expect(AnnouncementAudioConfiguration.mode == .spokenAudio)
        #expect(AnnouncementAudioConfiguration.options.contains(.duckOthers))
    }

    @Test func prepareActivatesTheSession() {
        let session = FakeAudioSession()
        let announcer = makeAnnouncer(synthesizer: FakeSpeechSynthesizer(), session: session)

        try? announcer.prepareForAnnouncements()

        #expect(session.activateCount == 1)
    }

    @Test func offKeepsTheAudioSessionInactive() {
        let session = FakeAudioSession()
        let announcer = makeAnnouncer(synthesizer: FakeSpeechSynthesizer(), session: session)
        announcer.setVolume(.off)

        try? announcer.prepareForAnnouncements()

        #expect(session.activateCount == 0)
    }

    @Test func turningOffWhileIdleReleasesTheAudioSessionSoMusicResumes() {
        let session = FakeAudioSession()
        let announcer = makeAnnouncer(synthesizer: FakeSpeechSynthesizer(), session: session)
        try? announcer.prepareForAnnouncements()
        #expect(session.activateCount == 1)

        announcer.setVolume(.off)

        #expect(session.deactivateCount == 1)
    }

    @Test func turningOffDuringAnInterruptionDoesNotReactivateAudio() {
        let session = FakeAudioSession()
        let announcer = makeAnnouncer(synthesizer: FakeSpeechSynthesizer(), session: session)
        try? announcer.prepareForAnnouncements()

        announcer.handleInterruptionBegan()
        announcer.setVolume(.off)
        announcer.handleInterruptionEnded(shouldResume: true)
        announcer.announce("语音")

        #expect(session.activateCount == 1)
        #expect(announcer.volume == .off)
    }

    // MARK: - 打断与恢复

    @Test func interruptionStopsSpeechImmediately() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        announcer.announce("前方 200 米，右转")

        announcer.handleInterruptionBegan()

        #expect(synth.stopCount == 1)
    }

    @Test func afterInterruptionTheSynthesizerAndSessionAreRecreated() {
        let session = FakeAudioSession()
        var made = 0
        let first = FakeSpeechSynthesizer()
        let second = FakeSpeechSynthesizer()
        let announcer = VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            session: session,
            synthesizerFactory: {
                made += 1
                return made == 1 ? first : second
            }
        )
        try? announcer.prepareForAnnouncements()
        announcer.handleInterruptionBegan()
        announcer.handleInterruptionEnded(shouldResume: true)

        announcer.announce("已回到路线")

        #expect(made >= 2)
        #expect(session.activateCount == 2)  // 开始一次 + 打断后重激活一次
        #expect(second.spoken.map(\.text) == ["已回到路线"])
        #expect(first.spoken.map(\.text) == [])
    }

    @Test func announcementCutOffByInterruptionIsNotReplayed() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)

        announcer.announce("前方 200 米，右转")
        announcer.handleInterruptionBegan()
        announcer.handleInterruptionEnded(shouldResume: true)

        // 打断结束后不自动补播；只有下一条真正的新播报才出声。
        #expect(synth.spoken.map(\.text) == ["前方 200 米，右转"])

        announcer.announce("前方 50 米，右转")
        #expect(synth.spoken.map(\.text) == ["前方 200 米，右转", "前方 50 米，右转"])
    }

    @Test func interruptionWhileOffStaysQuietAfterwards() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        announcer.setVolume(.off)
        announcer.handleInterruptionBegan()
        announcer.handleInterruptionEnded(shouldResume: true)

        announcer.announce("前方 50 米，右转")

        #expect(synth.spoken.isEmpty)
    }

    @Test func recoveryRetriesOnNextAnnouncementWhenActivationFails() {
        let session = FakeAudioSession()
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth, session: session)
        announcer.handleInterruptionBegan()
        announcer.handleInterruptionEnded(shouldResume: false)
        session.failNextActivation = true

        announcer.announce("前方 50 米，右转")
        #expect(synth.spoken.isEmpty)  // 音频会话还没回来：这一条丢掉，不排队

        announcer.announce("前方 50 米，右转")
        #expect(synth.spoken.map(\.text) == ["前方 50 米，右转"])
    }

    @Test func interruptionWithoutEndNotificationStillRecovers() {
        let session = FakeAudioSession()
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth, session: session)
        announcer.handleInterruptionBegan()

        announcer.announce("已回到路线")

        #expect(synth.spoken.map(\.text) == ["已回到路线"])
        #expect(session.activateCount == 1)
    }

    // MARK: - 与导航控制器的关系

    @Test func navigationControllerSpeaksThroughTheAnnouncer() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        let controller = NavigationController(usesSystemServices: false, announcer: announcer)

        controller.start(context: makeContext(), currentLocation: Coordinate(latitude: 0, longitude: 0), now: .now)

        #expect(controller.lastSpokenText == "开始导航")
        #expect(synth.spoken.map(\.text) == ["开始导航"])
    }

    @Test func navigationControllerStaysQuietAtOff() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        announcer.setVolume(.off)
        let controller = NavigationController(usesSystemServices: false, announcer: announcer)

        controller.start(context: makeContext(), currentLocation: Coordinate(latitude: 0, longitude: 0), now: .now)

        #expect(controller.lastSpokenText == "开始导航")
        #expect(synth.spoken.isEmpty)
    }

    @Test func selectedLanguageSpeaksTheStartAndDistanceBeforeTheOriginalAppleTurn() {
        let synth = FakeSpeechSynthesizer()
        let announcer = makeAnnouncer(synthesizer: synth)
        let controller = NavigationController(usesSystemServices: false, announcer: announcer)
        let turn = "右に曲がって桜通りに入ります"
        let context = makeContext(steps: [
            NavigationStep(shapeIndex: 0, instruction: "开始步行导航，沿路线前进", kind: .syntheticStart),
            NavigationStep(shapeIndex: 1, instruction: turn)
        ])
        controller.language = .english

        controller.start(context: context, currentLocation: context.origin)
        controller.update(location: Coordinate(latitude: 0, longitude: 0.0085))

        #expect(controller.currentInstruction == turn)
        #expect(synth.spoken.map(\.text) == ["Start walking navigation. Follow the route.", "In 200 meters", turn])
        #expect(synth.spoken.map(\.voiceLanguage) == ["en-US", "en-US", "ja-JP"])
    }

    @Test(arguments: ["Keep left", "Keep right"])
    func englishKeepManeuverUsesEnglishForAJapaneseRoadName(_ prefix: String) {
        #expect(SystemSpeechVoice.language(of: "\(prefix) to stay on 首都高速都心環状線外回り") == "en")
    }

    @Test(arguments: [("直行進入中山路", "zh-TW"), ("直行进入中山路", "zh-CN")])
    func chineseManeuverVoiceUsesScriptFromTheOriginalInstruction(_ instruction: String, _ expectedVoice: String) {
        let synth = FakeSpeechSynthesizer()
        let controller = NavigationController(usesSystemServices: false, announcer: makeAnnouncer(synthesizer: synth))
        let context = makeContext(steps: [NavigationStep(shapeIndex: 0, instruction: instruction)])

        controller.start(context: context, currentLocation: context.origin)

        #expect(synth.spoken.first?.text == instruction)
        #expect(synth.spoken.first?.voiceLanguage == expectedVoice)
    }

    @Test func automaticSummaryKeepsOnlyArrivalSpeechUntilTheAudioSessionCanRelease() {
        let synth = FakeSpeechSynthesizer()
        let session = FakeAudioSession()
        let announcer = makeAnnouncer(synthesizer: synth, session: session)
        let controller = NavigationController(usesSystemServices: false, announcer: announcer)
        let context = makeContext()
        let now = Date.now

        controller.start(context: context, currentLocation: context.origin, now: now)
        controller.update(location: context.destination.coordinate, now: now.addingTimeInterval(30))
        #expect(controller.state == .arrived)
        #expect(synth.stopCount == 1)
        #expect(synth.spoken.map(\.text) == ["开始导航", "已到达目的地"])

        controller.stop(preservingArrivalAnnouncement: true)
        #expect(controller.state == .idle)
        #expect(synth.isSpeaking)
        #expect(session.deactivateCount == 0)

        synth.finishSpeaking()
        #expect(session.deactivateCount == 1)
    }

    @Test(arguments: [false, true])
    func manualStopAndNewNavigationInterruptArrivalSpeech(_ startsNewNavigation: Bool) {
        let synth = FakeSpeechSynthesizer()
        let session = FakeAudioSession()
        let controller = NavigationController(usesSystemServices: false, announcer: makeAnnouncer(synthesizer: synth, session: session))
        let context = makeContext()
        let now = Date.now

        controller.start(context: context, currentLocation: context.origin, now: now)
        controller.update(location: context.destination.coordinate, now: now.addingTimeInterval(30))
        #expect(controller.state == .arrived)

        if startsNewNavigation {
            controller.stop(preservingArrivalAnnouncement: true)
            controller.start(context: context, currentLocation: context.origin)
            #expect(synth.spoken.last?.text == "开始导航")
            #expect(session.activateCount == 2)
            synth.finishSpeaking()
        } else {
            controller.stop()
            #expect(!synth.isSpeaking)
        }
        #expect(synth.stopCount == 2)
        #expect(session.deactivateCount == 1)
    }

    // MARK: - 工具

    private func isolatedPreferences() -> UserDefaults {
        UserDefaults(suiteName: "VoiceAnnouncerTests.\(UUID().uuidString)")!
    }

    private func makeAnnouncer(
        synthesizer: FakeSpeechSynthesizer,
        session: FakeAudioSession = FakeAudioSession()
    ) -> VoiceAnnouncer {
        VoiceAnnouncer(
            store: VoiceVolumeStore(preferences: isolatedPreferences()),
            synthesizer: synthesizer,
            session: session
        )
    }

    private func makeContext(steps: [NavigationStep]? = nil) -> NavigationContext {
        let start = Coordinate(latitude: 0, longitude: 0)
        let end = Coordinate(latitude: 0, longitude: 0.01)
        let route = RouteCandidate(
            distanceMeters: 1_100,
            durationSeconds: 800,
            coordinates: [start, end],
            navigationSteps: steps ?? [
                NavigationStep(shapeIndex: 0, instruction: "开始导航"),
                NavigationStep(shapeIndex: 1, instruction: "到达终点")
            ]
        )
        return NavigationContext(
            route: route,
            origin: start,
            destination: Place(id: "d", name: "终点", subtitle: "", coordinate: end),
            activity: .walking,
            pace: Pace(activity: .walking, value: 12),
            targetDurationSeconds: 0
        )
    }
}

/// 语音合成接缝：不碰 AVFoundation，只记下真正开口的句子。
@MainActor
final class FakeSpeechSynthesizer: SpeechSynthesizing {
    struct Spoken: Equatable {
        let text: String
        let volume: Float
        let voiceIdentifier: String?
        let voiceLanguage: String
    }

    private(set) var spoken: [Spoken] = []
    private(set) var stopCount = 0
    var onFinishSpeaking: (() -> Void)?
    private(set) var isSpeaking = false

    func speak(_ utterance: SpeechUtterance) {
        spoken.append(Spoken(text: utterance.text, volume: utterance.volume, voiceIdentifier: utterance.voiceIdentifier,
                             voiceLanguage: utterance.voiceLanguage))
        isSpeaking = true
    }

    func stop() {
        stopCount += 1
        if isSpeaking {
            isSpeaking = false
        }
    }

    /// 模拟这一句自然说完。
    func finishSpeaking() {
        isSpeaking = false
        onFinishSpeaking?()
    }
}

/// 音频会话接缝。
final class FakeAudioSession: AudioSessionControlling {
    private(set) var activateCount = 0
    private(set) var deactivateCount = 0
    var failNextActivation = false

    func activate() throws {
        activateCount += 1
        if failNextActivation {
            failNextActivation = false
            throw VoiceAnnouncer.AudioError.activationFailed
        }
    }

    func deactivate() {
        deactivateCount += 1
    }
}
