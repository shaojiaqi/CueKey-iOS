import Foundation
import AVFoundation
import Speech
import CueKeyCore

/// Persistent single-engine background audio keep-alive & zero-jump voice bridge for CueKeyApp.
/// Key architectural invariant (fixes iOS background dual-AVAudioEngine failure):
/// - Uses ONE single `AVAudioEngine` started in foreground with BOTH:
///   1. A silent looping `AVAudioPlayerNode` (volume 0.0) keeping iOS background audio alive;
///   2. A persistent lightweight input tap on `audioEngine.inputNode` installed in foreground.
/// - While idle (`isCapturingPcm == false`), the input tap returns immediately with zero allocations.
/// - When the keyboard posts Darwin `.voiceRequestStart` while user is in WeChat/WhatsApp, we simply
///   flip `isCapturingPcm = true` — ZERO `AVAudioSession` reconfiguration and ZERO new `AVAudioEngine.start()`
///   in background!
/// - Auto-sleeps after 10 minutes idle to protect battery, and always surfaces any error back to
///   App Group `BackgroundVoiceState` + `CueKeyIpcDiagnostics` + Darwin `.voiceStateChanged`.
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

    // Single unified audio engine for both silent keep-alive playback and background mic capture
    private let audioEngine = AVAudioEngine()
    private let silentPlayer = AVAudioPlayerNode()
    private var audioGraphConfigured = false
    private var tapInstalled = false
    private var audioConverter: AVAudioConverter?
    private var targetPcmFormat: AVAudioFormat?

    // Thread-safe real-time audio capture box (accessed from CoreAudio render/tap thread & MainActor)
    private final class PcmCaptureBox: @unchecked Sendable {
        private let lock = NSLock()
        private var capturing = false
        private var buffer = Data()
        private var level: Float = 0
        private var dbfs: Int = -60

        func isCapturing() -> Bool {
            lock.lock()
            let val = capturing
            lock.unlock()
            return val
        }

        func setCapturing(_ active: Bool, clearBuffer: Bool) {
            lock.lock()
            capturing = active
            if clearBuffer {
                buffer.removeAll(keepingCapacity: false)
                level = 0
                dbfs = -60
            }
            lock.unlock()
        }

        func appendIfCapturing(chunk: Data, level: Float, dbfs: Int) {
            lock.lock()
            if capturing {
                buffer.append(chunk)
                self.level = level
                self.dbfs = dbfs
            }
            lock.unlock()
        }

        func drain() -> Data {
            lock.lock()
            capturing = false
            let out = buffer
            buffer.removeAll(keepingCapacity: false)
            level = 0
            dbfs = -60
            lock.unlock()
            return out
        }

        func levelSnapshot() -> (Float, Int) {
            lock.lock()
            let snap = (level, dbfs)
            lock.unlock()
            return snap
        }
    }

    private let captureBox = PcmCaptureBox()

    private var activeSessionId: String?
    private var activeMode: VoiceRelayMode = .direct
    private var recordingStartDate: Date?

    private var heartbeatTimer: Timer?
    private var levelTimer: Timer?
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

    /// Activates the single-engine silent audio + mic-ready channel (requires 1-time foreground activation).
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
                    self.recordVoiceFailure(sessionId: UUID().uuidString, mode: preferredMode ?? .direct, shortStatus: "未授权麦克风", errorMessage: msg)
                    return
                }
                self.startUnifiedAudioEngine()
            }
        }
    }

    /// Manually stops the background audio keep-alive channel and releases `AVAudioSession`.
    public func deactivateChannel(reason: String = "后台语音通道已关闭") {
        setCapturing(false, clearBuffer: true)
        levelTimer?.invalidate()
        levelTimer = nil
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil

        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        silentPlayer.stop()
        if audioEngine.isRunning {
            audioEngine.stop()
        }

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

    // MARK: - Darwin IPC & Audio Session Interruption Observers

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
                if !audioEngine.isRunning {
                    try? audioEngine.start()
                }
                if !silentPlayer.isPlaying {
                    silentPlayer.play()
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
        beginBackgroundCapture(sessionId: sessionId, mode: mode)
    }

    private func handleDarwinStopRequest() {
        guard activeSessionStatus == .recording else { return }
        lastActivityDate = Date()
        finishRecordingAndProcess()
    }

    // MARK: - Single Unified Audio Engine (Silent Keep-Alive + Persistent Mic Tap)

    private func startUnifiedAudioEngine() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])

            if !audioGraphConfigured {
                audioEngine.attach(silentPlayer)
                audioGraphConfigured = true
            }

            let playbackFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            audioEngine.connect(silentPlayer, to: audioEngine.mainMixerNode, format: playbackFormat)
            audioEngine.mainMixerNode.outputVolume = 0.0

            // Install persistent lightweight input tap in foreground so CoreAudio opens the mic IO unit
            // while foregrounded — subsequent background recordings never need to restart AVAudioEngine!
            let inputNode = audioEngine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
                  let targetFormat = AVAudioFormat(
                    commonFormat: .pcmFormatInt16,
                    sampleRate: Double(WavEncoder.defaultSampleRate),
                    channels: 1,
                    interleaved: true
                  ),
                  let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                throw NSError(domain: "BackgroundVoiceBridge", code: 2, userInfo: [NSLocalizedDescriptionKey: "麦克风输入格式不可用"])
            }
            self.targetPcmFormat = targetFormat
            self.audioConverter = converter

            if tapInstalled {
                inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            let box = captureBox
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
                Self.processIncomingAudioBuffer(
                    buffer,
                    box: box,
                    inputFormat: inputFormat,
                    targetFormat: targetFormat,
                    converter: converter
                )
            }
            tapInstalled = true

            // 1-second zero-amplitude silent PCM loop buffer
            let frameCount = AVAudioFrameCount(16_000)
            guard let silentBuffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: frameCount) else {
                throw NSError(domain: "BackgroundVoiceBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法分配静音保活缓冲"])
            }
            silentBuffer.frameLength = frameCount
            if let ch = silentBuffer.floatChannelData {
                memset(ch[0], 0, Int(frameCount) * MemoryLayout<Float>.size)
            }

            if !audioEngine.isRunning {
                audioEngine.prepare()
                try audioEngine.start()
            }
            silentPlayer.stop()
            silentPlayer.scheduleBuffer(silentBuffer, at: nil, options: [.loops], completionHandler: nil)
            silentPlayer.play()

            setCapturing(false, clearBuffer: true)
            lastActivityDate = Date()
            isChannelActive = true
            activeSessionStatus = .ready
            idleRemainingSeconds = Int(Self.idleAutoSleepSeconds)
            statusBannerMessage = "后台语音通道已就绪 · 请点左上角返回原 App，后续语音全程免跳转"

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
            recordVoiceFailure(sessionId: UUID().uuidString, mode: lastActivationMode ?? .direct, shortStatus: "激活失败", errorMessage: msg)
        }
    }

    private nonisolated static func processIncomingAudioBuffer(
        _ buffer: AVAudioPCMBuffer,
        box: PcmCaptureBox,
        inputFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        converter: AVAudioConverter
    ) {
        guard box.isCapturing() else { return }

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
        guard byteCount > 0 else { return }
        let chunk = Data(bytes: ch[0], count: byteCount)
        let (lvl, db) = VoiceActivityDetector.computeChunkLevel(pcmBytes: chunk)
        box.appendIfCapturing(chunk: chunk, level: lvl, dbfs: db)
    }

    private func setCapturing(_ capturing: Bool, clearBuffer: Bool) {
        captureBox.setCapturing(capturing, clearBuffer: clearBuffer)
    }

    private func drainCapturedPcm() -> Data {
        captureBox.drain()
    }

    private func currentLevelSnapshot() -> (Float, Int) {
        captureBox.levelSnapshot()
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
            deactivateChannel(reason: "空闲满 10 分钟已自动休眠省电，下次点语音再激活即可")
            return
        }

        if !audioEngine.isRunning {
            do {
                try audioEngine.start()
                if !silentPlayer.isPlaying {
                    silentPlayer.play()
                }
            } catch {
                deactivateChannel(reason: "音频通道被系统中断，请重新激活")
                return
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

    // MARK: - Zero-Jump Background Capture & ASR / Polish Pipeline

    private func beginBackgroundCapture(sessionId: String, mode: VoiceRelayMode) {
        // Ensure the unified engine is still running; do NOT spin up a second AVAudioEngine!
        if !audioEngine.isRunning {
            do {
                try audioEngine.start()
                if !silentPlayer.isPlaying {
                    silentPlayer.play()
                }
            } catch {
                recordVoiceFailure(
                    sessionId: sessionId,
                    mode: mode,
                    shortStatus: "通道中断",
                    errorMessage: "后台音频引擎已暂停（\(error.localizedDescription)），请点语音重新激活一次。"
                )
                isChannelActive = false
                publishHeartbeat(isActive: false)
                return
            }
        }

        activeSessionId = sessionId
        activeMode = mode
        recordingStartDate = Date()
        setCapturing(true, clearBuffer: true)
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
                let (lvl, db) = self.currentLevelSnapshot()
                self.sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                    sessionId: sid,
                    status: .recording,
                    mode: self.activeMode,
                    level01: lvl,
                    dbfs: db,
                    elapsedSeconds: elapsed,
                    statusMessage: String(format: "正在聆听 %.1fs", elapsed)
                ))
            }
        }
    }

    private func finishRecordingAndProcess() {
        levelTimer?.invalidate()
        levelTimer = nil

        let sessionId = activeSessionId ?? UUID().uuidString
        let mode = activeMode
        let capturedPcm = drainCapturedPcm()

        let energy = VoiceActivityDetector.analyzePcmSpeechEnergy(
            pcmBytes: capturedPcm,
            sampleRate: WavEncoder.defaultSampleRate
        )
        guard energy.hasEffectiveSpeech else {
            activeSessionStatus = .ready
            let msg = capturedPcm.isEmpty
                ? "未采集到音频数据，请确认麦克风权限正常或重新激活通道。"
                : "未检测到有效人声（本地 20ms VAD 已拦截，零 Token 消耗），请靠近麦克风重试。"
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

        let wavData = WavEncoder.encodePcm16MonoToWav(pcmBytes: capturedPcm)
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
                self.statusBannerMessage = "语音已完成（\(hotwordFixed.prefix(12))），通道保持就绪"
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
