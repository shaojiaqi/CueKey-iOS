import Foundation
import AVFoundation
import Speech
import CueKeyCore

/// Persistent background audio keep-alive & zero-jump voice bridge for CueKeyApp.
/// Architecture (aligned with commercial iOS keyboards):
/// 1. User activates the channel once via `cuekey://voice-activate?mode=direct|polish` (or from HomeTabView).
/// 2. Main App activates `AVAudioSession` (`.playAndRecord`, `[.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]`)
///    and plays a low-power silent looping PCM buffer so iOS keeps the audio channel alive in background
///    (auto-sleeps after 10 minutes idle to protect battery).
/// 3. Heartbeat is atomically written to App Group every 3 seconds.
/// 4. When user taps Voice in CueKeyKeyboard (while inside WeChat / WhatsApp / iMessage), keyboard does NOT
///    openURL jump back to Main App — it writes `BackgroundVoiceCommand` and fires Darwin `.voiceRequestStart`.
/// 5. Main App starts `AVAudioEngine` input tap in background, streams level updates, stops on `.voiceRequestStop`,
///    runs 20ms PCM VAD + Cloud/On-Device ASR (+ optional First-Person Polish), atomically writes result,
///    and fires Darwin `.voiceStateChanged` so keyboard inserts text or renders candidates in milliseconds.
@MainActor
public final class BackgroundVoiceBridge: ObservableObject {
    public static let idleAutoSleepSeconds: TimeInterval = 600 // 10 minutes
    private static let heartbeatIntervalSeconds: TimeInterval = 3.0

    @Published public private(set) var isChannelActive: Bool = false
    @Published public private(set) var activeSessionStatus: BackgroundVoiceStatus = .idle
    @Published public private(set) var statusBannerMessage: String = ""
    @Published public private(set) var idleRemainingSeconds: Int = Int(idleAutoSleepSeconds)
    @Published public private(set) var lastActivationMode: VoiceRelayMode?

    private weak var appState: AppStateStore?
    private let sharedStore: CueKeySharedStore

    // Silent audio keep-alive engine + capture engine
    private let keepAliveEngine = AVAudioEngine()
    private let silentPlayer = AVAudioPlayerNode()
    private var keepAliveAttached = false

    private let captureEngine = AVAudioEngine()
    private var pcmBuffer = Data()
    private let pcmLock = NSLock()
    private var activeSessionId: String?
    private var activeMode: VoiceRelayMode = .direct
    private var recordingStartDate: Date?
    private var latestLevel: Float = 0
    private var latestDbfs: Int = -60

    private var heartbeatTimer: Timer?
    private var levelTimer: Timer?
    private var lastActivityDate: Date = Date()
    private var startObserver: CueKeyDarwinObserverToken?
    private var stopObserver: CueKeyDarwinObserverToken?

    public init(sharedStore: CueKeySharedStore) {
        self.sharedStore = sharedStore
        registerDarwinObservers()
    }

    public func attach(appState: AppStateStore) {
        self.appState = appState
    }

    deinit {
        startObserver?.invalidate()
        stopObserver?.invalidate()
    }

    // MARK: - Public Controls

    /// Activates the silent background audio keep-alive channel (requires 1-time foreground activation).
    public func activateChannel(preferredMode: VoiceRelayMode? = nil) {
        lastActivationMode = preferredMode
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.isChannelActive = false
                    self.activeSessionStatus = .failed
                    self.statusBannerMessage = "未获得麦克风权限，请在系统设置 → CueKey 中允许麦克风访问。"
                    self.publishHeartbeat(isActive: false)
                    self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                        status: .failed,
                        mode: preferredMode ?? .direct,
                        statusMessage: "未授权麦克风",
                        errorMessage: self.statusBannerMessage
                    ))
                    return
                }
                self.startSilentKeepAliveEngine()
            }
        }
    }

    /// Manually stops the background audio keep-alive channel and releases `AVAudioSession`.
    public func deactivateChannel(reason: String = "后台语音通道已关闭") {
        stopCaptureEngineOnly()
        stopSilentKeepAliveEngineOnly()

        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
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

    // MARK: - Darwin IPC Handlers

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

    private func handleDarwinStartRequest() {
        guard isChannelActive else {
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                status: .failed,
                statusMessage: "通道未激活",
                errorMessage: "后台语音通道已休眠，请点键盘语音区重新激活一次。"
            ))
            return
        }
        guard activeSessionStatus != .recording && activeSessionStatus != .processing else { return }

        let cmd = sharedStore.loadVoiceCommand()
        let sessionId = cmd?.id ?? UUID().uuidString
        let mode = cmd?.mode ?? .direct
        lastActivityDate = Date()
        beginBackgroundRecording(sessionId: sessionId, mode: mode)
    }

    private func handleDarwinStopRequest() {
        guard activeSessionStatus == .recording else { return }
        lastActivityDate = Date()
        finishRecordingAndProcess()
    }

    // MARK: - Silent Audio Keep-Alive Engine

    private func startSilentKeepAliveEngine() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])

            if !keepAliveAttached {
                keepAliveEngine.attach(silentPlayer)
                keepAliveAttached = true
            }

            let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            keepAliveEngine.connect(silentPlayer, to: keepAliveEngine.mainMixerNode, format: format)
            keepAliveEngine.mainMixerNode.outputVolume = 0.0

            // 1-second zero-amplitude silent PCM loop buffer
            let frameCount = AVAudioFrameCount(16_000)
            guard let silentBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                throw NSError(domain: "BackgroundVoiceBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法分配静音保活缓冲"])
            }
            silentBuffer.frameLength = frameCount
            if let ch = silentBuffer.floatChannelData {
                memset(ch[0], 0, Int(frameCount) * MemoryLayout<Float>.size)
            }

            if !keepAliveEngine.isRunning {
                keepAliveEngine.prepare()
                try keepAliveEngine.start()
            }
            silentPlayer.stop()
            silentPlayer.scheduleBuffer(silentBuffer, at: nil, options: [.loops], completionHandler: nil)
            silentPlayer.play()

            lastActivityDate = Date()
            isChannelActive = true
            activeSessionStatus = .ready
            idleRemainingSeconds = Int(Self.idleAutoSleepSeconds)
            statusBannerMessage = "后台语音通道已就绪 · 请点左上角返回原 App，后续语音全程免跳转"

            publishHeartbeat(isActive: true)
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                status: .ready,
                mode: lastActivationMode ?? .direct,
                statusMessage: "免跳转语音已就绪"
            ))

            startHeartbeatTimer()
        } catch {
            isChannelActive = false
            activeSessionStatus = .failed
            statusBannerMessage = "激活后台语音通道失败：\(error.localizedDescription)"
            publishHeartbeat(isActive: false)
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                status: .failed,
                statusMessage: "激活失败",
                errorMessage: statusBannerMessage
            ))
        }
    }

    private func stopSilentKeepAliveEngineOnly() {
        silentPlayer.stop()
        if keepAliveEngine.isRunning {
            keepAliveEngine.stop()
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
        let remaining = max(0, Int(Self.idleAutoSleepSeconds - idleElapsed))
        idleRemainingSeconds = remaining

        if idleElapsed >= Self.idleAutoSleepSeconds {
            deactivateChannel(reason: "空闲满 10 分钟已自动休眠省电，下次点语音再激活即可")
            return
        }

        // Keep silent engine running if interrupted and resumed
        if !keepAliveEngine.isRunning {
            try? keepAliveEngine.start()
            if !silentPlayer.isPlaying {
                silentPlayer.play()
            }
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

    // MARK: - Background Recording & ASR / Polish Pipeline

    private func beginBackgroundRecording(sessionId: String, mode: VoiceRelayMode) {
        stopCaptureEngineOnly()
        pcmLock.lock()
        pcmBuffer.removeAll(keepingCapacity: false)
        pcmLock.unlock()

        activeSessionId = sessionId
        activeMode = mode
        latestLevel = 0
        latestDbfs = -60

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])

            let inputNode = captureEngine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
                  let targetFormat = AVAudioFormat(
                    commonFormat: .pcmFormatInt16,
                    sampleRate: Double(WavEncoder.defaultSampleRate),
                    channels: 1,
                    interleaved: true
                  ) else {
                throw NSError(domain: "BackgroundVoiceBridge", code: 2, userInfo: [NSLocalizedDescriptionKey: "麦克风输入格式不可用"])
            }

            let converter = AVAudioConverter(from: inputFormat, to: targetFormat)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
                guard let self, let converter else { return }
                let ratio = targetFormat.sampleRate / max(inputFormat.sampleRate, 1)
                let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
                guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

                var error: NSError?
                var didProvide = false
                converter.convert(to: converted, error: &error) { _, outStatus in
                    if didProvide {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    didProvide = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                guard error == nil, let ch = converted.int16ChannelData else { return }
                let byteCount = Int(converted.frameLength) * MemoryLayout<Int16>.size
                let chunk = Data(bytes: ch[0], count: byteCount)
                let (lvl, db) = VoiceActivityDetector.computeChunkLevel(pcmBytes: chunk)

                self.pcmLock.lock()
                self.pcmBuffer.append(chunk)
                self.pcmLock.unlock()

                Task { @MainActor [weak self] in
                    self?.latestLevel = lvl
                    self?.latestDbfs = db
                }
            }

            captureEngine.prepare()
            try captureEngine.start()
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

            levelTimer?.invalidate()
            levelTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.activeSessionStatus == .recording,
                          let sid = self.activeSessionId,
                          let start = self.recordingStartDate else { return }
                    let elapsed = Date().timeIntervalSince(start)
                    self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                        sessionId: sid,
                        status: .recording,
                        mode: self.activeMode,
                        level01: self.latestLevel,
                        dbfs: self.latestDbfs,
                        elapsedSeconds: elapsed,
                        statusMessage: String(format: "正在聆听 %.1fs", elapsed)
                    ))
                }
            }
        } catch {
            activeSessionStatus = .ready
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                sessionId: sessionId,
                status: .failed,
                mode: mode,
                statusMessage: "录音启动失败",
                errorMessage: "后台录音启动失败：\(error.localizedDescription)"
            ))
        }
    }

    private func finishRecordingAndProcess() {
        stopCaptureEngineOnly()

        let sessionId = activeSessionId ?? UUID().uuidString
        let mode = activeMode

        pcmLock.lock()
        let capturedPcm = pcmBuffer
        pcmBuffer.removeAll(keepingCapacity: false)
        pcmLock.unlock()

        let energy = VoiceActivityDetector.analyzePcmSpeechEnergy(
            pcmBytes: capturedPcm,
            sampleRate: WavEncoder.defaultSampleRate
        )
        guard energy.hasEffectiveSpeech else {
            activeSessionStatus = .ready
            statusBannerMessage = "未检测到有效人声（已本地拦截）"
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                sessionId: sessionId,
                status: .failed,
                mode: mode,
                statusMessage: "静音已拦截",
                errorMessage: "未检测到有效人声（本地 20ms VAD 已拦截，零 Token 消耗），请重试。"
            ))
            return
        }

        let wavData = WavEncoder.encodePcm16MonoToWav(pcmBytes: capturedPcm)
        let config = sharedStore.loadConfig()
        let apiKey = appState?.primaryApiKey ?? KeychainSecretStore().readPrimaryApiKey()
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
                        wavData: wavData,
                        appLanguage: config.appLanguage,
                        autoCleanFillers: config.voiceAutoCleanFillers
                    )
                } else {
                    let client = self.appState?.apiClient ?? AiApiClient()
                    let result = await client.transcribeAudio(
                        wavBytes: wavData,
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
                self.statusBannerMessage = "后台语音已完成，通道保持就绪"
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
                self.statusBannerMessage = "转写失败：\(error.localizedDescription)"
                self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                    sessionId: sessionId,
                    status: .failed,
                    mode: mode,
                    statusMessage: "转写失败",
                    errorMessage: error.localizedDescription
                ))
            }
        }
    }

    private func stopCaptureEngineOnly() {
        levelTimer?.invalidate()
        levelTimer = nil
        if captureEngine.isRunning {
            captureEngine.inputNode.removeTap(onBus: 0)
            captureEngine.stop()
        }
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
