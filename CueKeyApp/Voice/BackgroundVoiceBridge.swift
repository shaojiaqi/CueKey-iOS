import Foundation
import AVFoundation
import Speech
import CueKeyCore

/// Commercial-grade zero-jump background voice bridge modeled after silent-WAV keep-alive architecture:
/// - **Idle keep-alive (NO orange mic status bar!)**: Loops an in-memory 0.1s all-zero silent 16kHz WAV
///   via `AVAudioPlayer` (`volume = 0.0`, `numberOfLoops = -1`) under `.playAndRecord` with `.mixWithOthers`,
///   `.defaultToSpeaker`, `.allowBluetoothHFP`. Zero microphone hardware / `inputNode` is engaged while idle!
/// - **On-demand recording ONLY while speaking**: Starts an `AVAudioRecorder` (16kHz 16-bit mono PCM WAV)
///   when Darwin `.voiceRequestStart` arrives, and immediately calls `recorder.stop()` + releases the recorder
///   on `.voiceRequestStop` so iOS drops the microphone indicator instantly.
/// - **Restrained 3-minute idle auto-sleep**: Automatically stops silent playback and deactivates
///   `AVAudioSession` after 3 minutes without voice requests to protect battery and yield system audio cleanly.
@MainActor
public final class BackgroundVoiceBridge: ObservableObject {
    public static let idleAutoSleepSeconds: TimeInterval = BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds // 180s (3 min)
    private static let heartbeatIntervalSeconds: TimeInterval = 3.0

    @Published public private(set) var isChannelActive: Bool = false
    @Published public private(set) var activeSessionStatus: BackgroundVoiceStatus = .idle
    @Published public private(set) var statusBannerMessage: String = ""
    @Published public private(set) var idleRemainingSeconds: Int = Int(idleAutoSleepSeconds)
    @Published public private(set) var lastActivationMode: VoiceRelayMode?

    private weak var appState: AppStateStore?
    private let sharedStore: CueKeySharedStore

    // Silent playback keep-alive (does NOT engage microphone hardware)
    private var silentPlayer: AVAudioPlayer?

    // On-demand microphone recorder (engaged ONLY during active speech)
    private var audioRecorder: AVAudioRecorder?
    private var activeRecordingURL: URL?
    private var activeSessionId: String?
    private var activeMode: VoiceRelayMode = .direct
    private var recordingStartDate: Date?

    private var heartbeatTimer: Timer?
    private var meterTimer: Timer?
    private var lastActivityDate: Date = Date()
    private var startObserver: CueKeyDarwinObserverToken?
    private var stopObserver: CueKeyDarwinObserverToken?
    private var interruptionObserver: NSObjectProtocol?

    public init(sharedStore: CueKeySharedStore) {
        self.sharedStore = sharedStore
        registerDarwinObservers()
        registerAudioInterruptionObserver()
    }

    public func attach(appState: AppStateStore) {
        self.appState = appState
    }

    deinit {
        startObserver?.invalidate()
        stopObserver?.invalidate()
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    // MARK: - Public Controls

    /// Activates the silent-WAV background keep-alive channel (requires 1-time foreground activation).
    public func activateChannel(preferredMode: VoiceRelayMode? = nil) {
        lastActivationMode = preferredMode
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    let msg = "未获得麦克风权限，请在系统设置 → CueKey 中允许麦克风访问。"
                    self.isChannelActive = false
                    self.activeSessionStatus = .failed
                    self.statusBannerMessage = msg
                    self.publishHeartbeat(isActive: false)
                    self.recordVoiceFailure(
                        sessionId: UUID().uuidString,
                        mode: preferredMode ?? .direct,
                        shortStatus: "未授权麦克风",
                        errorMessage: msg
                    )
                    return
                }
                self.startSilentPlaybackKeepAlive()
            }
        }
    }

    /// Manually stops the silent keep-alive channel and releases `AVAudioSession`.
    public func deactivateChannel(reason: String = "后台语音通道已关闭") {
        stopActiveRecorderAndCleanup(deleteFile: true)
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil

        silentPlayer?.stop()
        silentPlayer = nil

        isChannelActive = false
        activeSessionStatus = .idle
        statusBannerMessage = reason
        idleRemainingSeconds = 0

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        publishHeartbeat(isActive: false)
        sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
            status: .idle,
            mode: activeMode,
            statusMessage: reason
        ))
    }

    // MARK: - Darwin IPC & Audio Interruption Observers

    private func registerDarwinObservers() {
        startObserver = CueKeyDarwinNotifier.shared.observe(.voiceRequestStart) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleDarwinStartRequest()
            }
        }
        stopObserver = CueKeyDarwinNotifier.shared.observe(.voiceRequestStop) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleDarwinStopRequest()
            }
        }
    }

    private func registerAudioInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let typeVal = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsVal = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleAudioInterruption(typeRaw: typeVal, optionsRaw: optionsVal)
            }
        }
    }

    private func handleAudioInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard isChannelActive, let typeRaw,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            if activeSessionStatus == .recording {
                finishRecordingAndProcess()
            }
        case .ended:
            let opts = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
            if opts.contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true, options: [])
                if let player = silentPlayer, !player.isPlaying {
                    player.play()
                }
            }
        @unknown default:
            break
        }
    }

    private func handleDarwinStartRequest() {
        let cmd = sharedStore.loadVoiceCommand()
        let sessionId = cmd?.id ?? UUID().uuidString
        let mode = cmd?.mode ?? .direct

        guard isChannelActive else {
            recordVoiceFailure(
                sessionId: sessionId,
                mode: mode,
                shortStatus: "通道未激活",
                errorMessage: "后台语音通道已休眠，请点键盘语音区重新激活一次。"
            )
            return
        }
        guard activeSessionStatus != .recording && activeSessionStatus != .processing else { return }

        lastActivityDate = Date()
        beginOnDemandRecording(sessionId: sessionId, mode: mode)
    }

    private func handleDarwinStopRequest() {
        guard activeSessionStatus == .recording else { return }
        lastActivityDate = Date()
        finishRecordingAndProcess()
    }

    // MARK: - Silent WAV Playback Keep-Alive (Zero Mic Engagement While Idle)

    private func startSilentPlaybackKeepAlive() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])

            let silentWav = WavEncoder.generateSilentWav(
                durationSeconds: 0.1,
                sampleRate: WavEncoder.defaultSampleRate
            )
            let player = try AVAudioPlayer(data: silentWav, fileTypeHint: AVFileType.wav.rawValue)
            player.numberOfLoops = -1
            player.volume = 0.0
            guard player.prepareToPlay(), player.play() else {
                throw NSError(domain: "BackgroundVoiceBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "静音保活播放器启动失败"])
            }
            silentPlayer?.stop()
            silentPlayer = player

            lastActivityDate = Date()
            isChannelActive = true
            activeSessionStatus = .ready
            idleRemainingSeconds = Int(Self.idleAutoSleepSeconds)
            statusBannerMessage = "后台语音通道已就绪（空闲不占麦）· 请点左上角返回原 App"

            publishHeartbeat(isActive: true)
            sharedStore.updateIpcDiagnostics { diag in
                diag.lastVoiceError = nil
            }
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                status: .ready,
                mode: lastActivationMode ?? .direct,
                statusMessage: "免跳转语音已就绪"
            ))

            startHeartbeatTimer()
        } catch {
            let msg = "激活后台语音通道失败：\(error.localizedDescription)"
            isChannelActive = false
            activeSessionStatus = .failed
            statusBannerMessage = msg
            publishHeartbeat(isActive: false)
            recordVoiceFailure(
                sessionId: UUID().uuidString,
                mode: lastActivationMode ?? .direct,
                shortStatus: "激活失败",
                errorMessage: msg
            )
        }
    }

    private func startHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: Self.heartbeatIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickHeartbeat()
            }
        }
    }

    private func tickHeartbeat() {
        guard isChannelActive else { return }
        if activeSessionStatus == .recording || activeSessionStatus == .processing {
            lastActivityDate = Date()
        }
        let idleElapsed = Date().timeIntervalSince(lastActivityDate)
        idleRemainingSeconds = max(0, Int(Self.idleAutoSleepSeconds - idleElapsed))

        if idleElapsed >= Self.idleAutoSleepSeconds {
            deactivateChannel(reason: "空闲满 3 分钟已自动休眠省电，下次点语音再激活即可")
            return
        }

        if let player = silentPlayer, !player.isPlaying {
            player.play()
        }
        publishHeartbeat(isActive: true)
    }

    private func publishHeartbeat(isActive: Bool) {
        sharedStore.saveBackgroundVoiceHeartbeat(BackgroundVoiceHeartbeat(
            isActive: isActive,
            heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            idleTimeoutSeconds: Self.idleAutoSleepSeconds
        ))
    }

    // MARK: - On-Demand AVAudioRecorder (Engages Mic ONLY While Speaking)

    private func beginOnDemandRecording(sessionId: String, mode: VoiceRelayMode) {
        stopActiveRecorderAndCleanup(deleteFile: true)

        let recURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cuekey-bg-rec-\(sessionId).wav")
        try? FileManager.default.removeItem(at: recURL)

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: Double(WavEncoder.defaultSampleRate),
            AVNumberOfChannelsKey: WavEncoder.channelsMono,
            AVLinearPCMBitDepthKey: WavEncoder.bitsPerSample,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]

        do {
            // Keep AVAudioSession active and open on-demand AVAudioRecorder only for the speech window
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])

            let recorder = try AVAudioRecorder(url: recURL, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                try? FileManager.default.removeItem(at: recURL)
                let msg = "系统拒绝后台启动麦克风，请点键盘语音按钮重新激活一次通道。"
                statusBannerMessage = msg
                isChannelActive = false
                activeSessionStatus = .idle
                publishHeartbeat(isActive: false)
                recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "需重新激活", errorMessage: msg)
                return
            }

            audioRecorder = recorder
            activeRecordingURL = recURL
            activeSessionId = sessionId
            activeMode = mode
            recordingStartDate = Date()
            activeSessionStatus = .recording
            statusBannerMessage = "正在后台录音（\(mode == .direct ? "直出" : "润色")）…"

            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                sessionId: sessionId,
                status: .recording,
                mode: mode,
                level01: 0,
                dbfs: -60,
                elapsedSeconds: 0,
                statusMessage: "正在聆听…"
            ))

            meterTimer?.invalidate()
            meterTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.activeSessionStatus == .recording,
                          let recorder = self.audioRecorder,
                          let sid = self.activeSessionId,
                          let start = self.recordingStartDate else { return }
                    recorder.updateMeters()
                    let avgPower = recorder.averagePower(forChannel: 0)
                    let dbfs = min(max(Int(avgPower), -60), 0)
                    let level01 = min(max((avgPower + 52.0) / 40.0, 0), 1)
                    let elapsed = Date().timeIntervalSince(start)
                    self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                        sessionId: sid,
                        status: .recording,
                        mode: self.activeMode,
                        level01: level01,
                        dbfs: dbfs,
                        elapsedSeconds: elapsed,
                        statusMessage: String(format: "正在聆听 %.1fs", elapsed)
                    ))
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: recURL)
            let msg = "后台启动录音失败（\(error.localizedDescription)），请点语音按钮重新激活一次。"
            statusBannerMessage = msg
            activeSessionStatus = .ready
            recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "启动录音失败", errorMessage: msg)
        }
    }

    private func finishRecordingAndProcess() {
        let sessionId = activeSessionId ?? UUID().uuidString
        let mode = activeMode
        let recURL = activeRecordingURL

        // Release microphone hardware IMMEDIATELY so iOS drops the orange mic indicator right away!
        stopActiveRecorderAndCleanup(deleteFile: false)

        defer {
            if let recURL {
                try? FileManager.default.removeItem(at: recURL)
            }
        }

        // Ensure silent playback keep-alive remains active for the next speech turn
        if let player = silentPlayer, !player.isPlaying {
            player.play()
        }

        guard let recURL, let rawWav = try? Data(contentsOf: recURL), !rawWav.isEmpty else {
            activeSessionStatus = .ready
            let msg = "未采集到录音文件，请确认麦克风权限或重新激活通道。"
            statusBannerMessage = msg
            recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "无录音数据", errorMessage: msg)
            return
        }

        let capturedPcm = WavEncoder.extractPcm16FromWav(rawWav)
        let energy = VoiceActivityDetector.analyzePcmSpeechEnergy(
            pcmBytes: capturedPcm,
            sampleRate: WavEncoder.defaultSampleRate
        )
        guard energy.hasEffectiveSpeech else {
            activeSessionStatus = .ready
            let msg = "未检测到有效人声（本地 20ms VAD 已拦截，零 Token 消耗），请靠近麦克风重试。"
            statusBannerMessage = msg
            recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "静音已拦截", errorMessage: msg)
            return
        }

        let config = sharedStore.loadConfig()
        let apiKey = (appState?.primaryApiKey.isEmpty == false ? appState?.primaryApiKey : nil)
            ?? KeychainSecretStore().readPrimaryApiKey()

        if (config.voiceEngineType == .cloudASR || mode == .polish) && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeSessionStatus = .ready
            let msg = "尚未配置 API Key，请前往 CueKey 主 App → 模型与语音填入密钥。"
            statusBannerMessage = msg
            recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "缺少 API Key", errorMessage: msg)
            return
        }

        // Re-encode clean 44-byte RIFF/WAVE so Cloud ASR & SFSpeechRecognizer get clean headers
        let cleanWavData = WavEncoder.encodePcm16MonoToWav(pcmBytes: capturedPcm)
        let selfProfile = sharedStore.loadSelfProfile()
        let activePersona = sharedStore.activePersona()
        let activePack = sharedStore.activeScenarioPack()
        let latestShot = sharedStore.loadScreenshotCache()?.transcript ?? ""

        activeSessionStatus = .processing
        let procMsg = config.voiceEngineType == .systemOnDevice ? "正在离线转写…" : "正在云端转写…"
        statusBannerMessage = procMsg
        sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
            sessionId: sessionId,
            status: .processing,
            mode: mode,
            statusMessage: procMsg
        ))

        Task { [weak self] in
            guard let self else { return }
            do {
                let rawTranscript: String
                if config.voiceEngineType == .systemOnDevice {
                    rawTranscript = try await self.transcribeOnDevice(
                        wavData: cleanWavData,
                        appLanguage: config.appLanguage,
                        autoCleanFillers: config.voiceAutoCleanFillers
                    )
                } else {
                    let client = self.appState?.apiClient ?? AiApiClient()
                    let result = await client.transcribeAudio(
                        wavBytes: cleanWavData,
                        config: config,
                        apiKey: apiKey
                    )
                    rawTranscript = try result.get()
                }

                let hotwordFixed = VoiceHotwordReplacer.applyLocalReplacements(
                    rawTranscript,
                    rawConfig: config.voiceHotwordsAndReplacements
                )

                var candidates: [ReplyCandidate] = []
                if mode == .polish {
                    self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                        sessionId: sessionId,
                        status: .processing,
                        mode: mode,
                        statusMessage: "正在第一人称润色…"
                    ))
                    let pipeline = self.appState?.pipeline ?? JudgeDraftPipeline(gateway: AiApiClient())
                    let response = try await pipeline.executeVoicePolish(
                        spokenNativeThought: hotwordFixed,
                        chatContext: latestShot,
                        existingJudge: nil,
                        persona: activePersona,
                        tones: activePack.tones,
                        activeToneName: nil,
                        config: config,
                        apiKey: apiKey,
                        selfProfile: selfProfile,
                        scenarioPack: activePack
                    )
                    candidates = response.candidates
                }

                self.lastActivityDate = Date()
                self.activeSessionStatus = .ready
                self.statusBannerMessage = "语音已完成（\(hotwordFixed.prefix(12))），通道空闲待命"
                self.sharedStore.updateIpcDiagnostics { diag in
                    diag.lastVoiceError = nil
                }
                self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                    sessionId: sessionId,
                    status: .completed,
                    mode: mode,
                    statusMessage: "语音完成",
                    rawTranscript: hotwordFixed,
                    candidates: candidates,
                    consumed: false
                ))
            } catch {
                self.lastActivityDate = Date()
                self.activeSessionStatus = .ready
                let msg = "转写/润色失败：\(error.localizedDescription)"
                self.statusBannerMessage = msg
                self.recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "转写失败", errorMessage: msg)
            }
        }
    }

    private func stopActiveRecorderAndCleanup(deleteFile: Bool) {
        meterTimer?.invalidate()
        meterTimer = nil
        if let recorder = audioRecorder {
            if recorder.isRecording {
                recorder.stop()
            }
            audioRecorder = nil
        }
        if deleteFile, let url = activeRecordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        activeRecordingURL = nil
    }

    private func recordVoiceFailure(sessionId: String, mode: VoiceRelayMode, shortStatus: String, errorMessage: String) {
        sharedStore.updateIpcDiagnostics { diag in
            diag.lastVoiceError = errorMessage
        }
        sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
            sessionId: sessionId,
            status: .failed,
            mode: mode,
            statusMessage: shortStatus,
            errorMessage: errorMessage,
            consumed: false
        ))
    }

    private func transcribeOnDevice(
        wavData: Data,
        appLanguage: AppLanguage,
        autoCleanFillers: Bool
    ) async throws -> String {
        let authStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard authStatus == .authorized else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "未授权系统语音识别权限，请在设置中开启。")
        }

        let localeId: String
        switch appLanguage {
        case .zhCN: localeId = "zh-CN"
        case .zhHK: localeId = "zh-HK"
        case .en: localeId = "en-US"
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId)), recognizer.isAvailable else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "端侧离线语音识别当前不可用，请切换云端 ASR 重试。")
        }

        let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent("cuekey-bg-voice-\(UUID().uuidString).wav")
        try wavData.write(to: tempUrl)
        defer { try? FileManager.default.removeItem(at: tempUrl) }

        let request = SFSpeechURLRecognitionRequest(url: tempUrl)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let recognized: String = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed else { return }
                if let error {
                    resumed = true
                    continuation.resume(throwing: error)
                    return
                }
                if let result, result.isFinal {
                    resumed = true
                    continuation.resume(returning: result.bestTranscription.formattedString)
                }
            }
        }

        return autoCleanFillers ? VoiceFillerCleaner.clean(recognized) : VoiceFillerCleaner.stripAsrTagsOnly(recognized)
    }
}
