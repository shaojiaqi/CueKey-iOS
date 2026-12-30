import Foundation
import AVFoundation
import Speech
import CueKeyCore

/// Handles Main-App Single-Shot Voice Relay (`cuekey://voice?mode=direct|polish`) with:
/// - Zero `AVAudioSession` / `AVAudioEngine` initialization until recording actually begins
/// - Immediate, strict audio hardware teardown (`removeTap` -> `stop` -> `reset` -> `nil` ->
///   `setCategory(.ambient)` -> `setActive(false, options: .notifyOthersOnDeactivation)`)
///   synchronously on `stopAndProcess` / `cancel` so the iOS orange mic indicator disappears in <1s
/// - Local 20ms PCM Voice Activity Detection (`VoiceActivityDetector`) blocking silent/noise uploads
/// - Dual ASR engine: SiliconFlow Cloud ASR (`/v1/audio/transcriptions`) or on-device offline ASR
/// - Optional First-Person Voice Polish (`JudgeDraftPipeline.executeVoicePolish`)
@MainActor
public final class VoiceRelayManager: ObservableObject {
    public enum Stage: Equatable {
        case idle
        case recording(elapsedSeconds: Double, level01: Float, dbfs: Int)
        case processing(String)
        case completed(transcript: String, candidates: [ReplyCandidate])
        case failed(String)
    }

    private final class CaptureBuffer: @unchecked Sendable {
        private static let maxBufferBytes = 2_048_000 // ~64s at 16kHz mono PCM16
        private let lock = NSLock()
        private var data = Data()
        private var level: Float = 0
        private var dbfs: Int = -60

        func reset() {
            lock.lock()
            data.removeAll(keepingCapacity: false)
            level = 0
            dbfs = -60
            lock.unlock()
        }

        func append(_ chunk: Data, level: Float, dbfs: Int) {
            lock.lock()
            if data.count + chunk.count <= Self.maxBufferBytes {
                data.append(chunk)
            }
            self.level = level
            self.dbfs = dbfs
            lock.unlock()
        }

        func drain() -> Data {
            lock.lock()
            let out = data
            data.removeAll(keepingCapacity: false)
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

    @Published public var stage: Stage = .idle

    // Allocated lazily ONLY while recording; nilled immediately after stop so CoreAudio releases the mic.
    private var audioEngine: AVAudioEngine?
    private var tapInstalled = false
    private var didActivateAudioSession = false
    private let captureBuffer = CaptureBuffer()
    private var recordingStartDate: Date?
    private var timer: Timer?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var activeRecognitionTask: SFSpeechRecognitionTask?

    public init() {}

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        if let routeChangeObserver { NotificationCenter.default.removeObserver(routeChangeObserver) }
        if let mediaResetObserver { NotificationCenter.default.removeObserver(mediaResetObserver) }
        activeRecognitionTask?.cancel()
    }

    public func startRecording() {
        teardownAudioHardwareAndDeactivateSession()
        captureBuffer.reset()

        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self else { return }
                guard granted else {
                    self.stage = .failed("未获得麦克风权限，请在系统设置 → CueKey 中允许麦克风访问。")
                    return
                }
                self.beginAudioCapture()
            }
        }
    }

    public func stopAndProcess(mode: VoiceRelayMode, appState: AppStateStore) {
        // 1. Drain PCM and IMMEDIATELY destroy AVAudioEngine + deactivate AVAudioSession
        // BEFORE any network ASR/polish runs so the orange mic bar disappears in <1 second!
        let capturedPcm = captureBuffer.drain()
        teardownAudioHardwareAndDeactivateSession()

        let energy = VoiceActivityDetector.analyzePcmSpeechEnergy(
            pcmBytes: capturedPcm,
            sampleRate: WavEncoder.defaultSampleRate
        )
        guard energy.hasEffectiveSpeech else {
            stage = .failed("未检测到有效人声（静音或过短，已本地拦截，零 Token 消耗），请靠近麦克风重试。")
            return
        }

        let wavData = WavEncoder.encodePcm16MonoToWav(pcmBytes: capturedPcm)
        stage = .processing(appState.config.voiceEngineType == .systemOnDevice ? "正在使用端侧离线识别…" : "正在使用云端 ASR 转写…")

        Task {
            do {
                let rawTranscript: String
                if appState.config.voiceEngineType == .systemOnDevice {
                    rawTranscript = try await transcribeOnDevice(
                        wavData: wavData,
                        appLanguage: appState.config.appLanguage,
                        autoCleanFillers: appState.config.voiceAutoCleanFillers
                    )
                } else {
                    let result = await appState.apiClient.transcribeAudio(
                        wavBytes: wavData,
                        config: appState.config,
                        apiKey: appState.primaryApiKey
                    )
                    rawTranscript = try result.get()
                }

                let hotwordFixed = VoiceHotwordReplacer.applyLocalReplacements(
                    rawTranscript,
                    rawConfig: appState.config.voiceHotwordsAndReplacements
                )

                var candidates: [ReplyCandidate] = []
                if mode == .polish {
                    stage = .processing("正在按第一人称润色并生成候选…")
                    let response = try await appState.pipeline.executeVoicePolish(
                        spokenNativeThought: hotwordFixed,
                        chatContext: appState.latestScreenshotCache?.transcript ?? "",
                        existingJudge: nil,
                        persona: appState.activePersona,
                        tones: appState.activeScenarioPack.tones,
                        activeToneName: nil,
                        config: appState.config,
                        apiKey: appState.primaryApiKey,
                        selfProfile: appState.selfProfile,
                        scenarioPack: appState.activeScenarioPack
                    )
                    candidates = response.candidates
                }

                let payload = VoiceRelayPayload(
                    mode: mode,
                    rawTranscript: hotwordFixed,
                    candidates: candidates
                )
                appState.sharedStore.saveVoiceRelayPayload(payload)
                stage = .completed(transcript: hotwordFixed, candidates: candidates)
            } catch {
                stage = .failed(error.localizedDescription)
            }
        }
    }

    public func cancel() {
        captureBuffer.reset()
        teardownAudioHardwareAndDeactivateSession()
        stage = .idle
    }

    private func beginAudioCapture() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])
            didActivateAudioSession = true

            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
                  let targetFormat = AVAudioFormat(
                    commonFormat: .pcmFormatInt16,
                    sampleRate: Double(WavEncoder.defaultSampleRate),
                    channels: 1,
                    interleaved: true
                  ),
                  let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
                teardownAudioHardwareAndDeactivateSession()
                stage = .failed("无法初始化 16kHz PCM 音频格式。")
                return
            }

            let box = captureBuffer
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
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
                box.append(chunk, level: lvl, dbfs: db)
            }
            tapInstalled = true

            engine.prepare()
            try engine.start()
            audioEngine = engine
            recordingStartDate = Date()
            stage = .recording(elapsedSeconds: 0, level01: 0, dbfs: -60)
            registerSessionObservers()

            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let start = self.recordingStartDate else { return }
                    let elapsed = Date().timeIntervalSince(start)
                    let (lvl, db) = self.captureBuffer.levelSnapshot()
                    self.stage = .recording(elapsedSeconds: elapsed, level01: lvl, dbfs: db)
                }
            }
        } catch {
            teardownAudioHardwareAndDeactivateSession()
            stage = .failed("启动录音失败：\(error.localizedDescription)")
        }
    }

    private func registerSessionObservers() {
        if interruptionObserver == nil {
            interruptionObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                let typeVal = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                Task { @MainActor [weak self] in
                    guard let self, let typeVal,
                          AVAudioSession.InterruptionType(rawValue: typeVal) == .began else { return }
                    self.teardownAudioHardwareAndDeactivateSession()
                    if case .recording = self.stage {
                        self.stage = .failed("录音被系统通话或音频中断，请重新录音。")
                    }
                }
            }
        }
        if routeChangeObserver == nil {
            routeChangeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                let reasonVal = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                Task { @MainActor [weak self] in
                    guard let self, let reasonVal,
                          let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
                          (reason == .oldDeviceUnavailable || reason == .newDeviceAvailable) else { return }
                    if case .recording = self.stage {
                        self.teardownAudioHardwareAndDeactivateSession()
                        self.stage = .failed("音频设备已切换，请重新点击录音。")
                    }
                }
            }
        }
        if mediaResetObserver == nil {
            mediaResetObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.teardownAudioHardwareAndDeactivateSession()
                    if case .recording = self.stage {
                        self.stage = .failed("系统音频服务已重置，请重新点击录音。")
                    }
                }
            }
        }
    }

    /// Strict iOS audio teardown sequence to guarantee the orange mic bar disappears immediately:
    /// `removeTap` -> `engine.stop()` -> `engine.reset()` -> `audioEngine = nil` ->
    /// `AVAudioSession.setCategory(.ambient)` -> `AVAudioSession.setActive(false, options: .notifyOthersOnDeactivation)`.
    private func teardownAudioHardwareAndDeactivateSession() {
        timer?.invalidate()
        timer = nil
        recordingStartDate = nil
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
            self.routeChangeObserver = nil
        }
        if let mediaResetObserver {
            NotificationCenter.default.removeObserver(mediaResetObserver)
            self.mediaResetObserver = nil
        }

        if let engine = audioEngine {
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }
        audioEngine = nil
        tapInstalled = false

        if didActivateAudioSession {
            didActivateAudioSession = false
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.ambient, options: [.mixWithOthers])
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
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

        let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent("cuekey-voice-\(UUID().uuidString).wav")
        try wavData.write(to: tempUrl)
        defer { try? FileManager.default.removeItem(at: tempUrl) }

        let request = SFSpeechURLRecognitionRequest(url: tempUrl)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let recognized: String = try await withCheckedThrowingContinuation { continuation in
            let resumeLock = NSLock()
            var resumed = false
            var timeoutItem: DispatchWorkItem?
            var taskRef: SFSpeechRecognitionTask?

            func finish(_ result: Result<String, Error>) {
                resumeLock.lock()
                guard !resumed else {
                    resumeLock.unlock()
                    return
                }
                resumed = true
                timeoutItem?.cancel()
                timeoutItem = nil
                resumeLock.unlock()
                switch result {
                case .success(let text): continuation.resume(returning: text)
                case .failure(let err): continuation.resume(throwing: err)
                }
            }

            let timeout = DispatchWorkItem {
                taskRef?.cancel()
                finish(.failure(ApiCallError(httpCode: nil, isRetryable: true, friendlyMessage: "端侧语音识别超时，请重试或切换云端 ASR。")))
            }
            timeoutItem = timeout
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15.0, execute: timeout)

            taskRef = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    finish(.failure(error))
                    return
                }
                if let result, result.isFinal {
                    finish(.success(result.bestTranscription.formattedString))
                }
            }
            self.activeRecognitionTask = taskRef
        }
        self.activeRecognitionTask = nil

        return autoCleanFillers ? VoiceFillerCleaner.clean(recognized) : VoiceFillerCleaner.stripAsrTagsOnly(recognized)
    }
}
