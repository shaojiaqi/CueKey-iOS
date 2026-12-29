import Foundation
import AVFoundation
import Speech
import CueKeyCore

/// Handles Main-App Voice Relay (`cuekey://voice?mode=direct|polish`) with:
/// - `AVAudioSession` `.playAndRecord` + `.mixWithOthers` + short background keep-alive
/// - 16kHz 16-bit mono PCM capture via `AVAudioEngine`
/// - Local 20ms PCM Voice Activity Detection (`VoiceActivityDetector`) blocking silent/noise uploads
/// - Dual ASR engine: SiliconFlow Cloud ASR (`/v1/audio/transcriptions`) or Apple `SFSpeechRecognizer` on-device offline ASR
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

    @Published public var stage: Stage = .idle

    private let audioEngine = AVAudioEngine()
    private var pcmBuffer = Data()
    private let pcmLock = NSLock()
    private var recordingStartDate: Date?
    private var timer: Timer?
    private var latestLevel: Float = 0
    private var latestDbfs: Int = -60

    public init() {}

    public func startRecording() {
        stopEngineIfRunning()
        pcmLock.lock()
        pcmBuffer.removeAll(keepingCapacity: false)
        pcmLock.unlock()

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
        stopEngineIfRunning()

        pcmLock.lock()
        let capturedPcm = pcmBuffer
        pcmBuffer.removeAll(keepingCapacity: false)
        pcmLock.unlock()

        let energy = VoiceActivityDetector.analyzePcmSpeechEnergy(
            pcmBytes: capturedPcm,
            sampleRate: WavEncoder.defaultSampleRate
        )
        guard energy.hasEffectiveSpeech else {
            stage = .failed("未检测到有效人声（静音或过短，已本地拦截，零 Token 消耗），请靠近麦克风重试。")
            return
        }

        let wavData = WavEncoder.encodePcm16MonoToWav(pcmBytes: capturedPcm)
        stage = .processing(appState.config.voiceEngineType == .systemOnDevice ? "正在使用 Apple 端侧离线识别…" : "正在使用云端 ASR 转写…")

        Task {
            do {
                let rawTranscript: String
                if appState.config.voiceEngineType == .systemOnDevice {
                    rawTranscript = try await transcribeWithAppleSpeech(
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
        stopEngineIfRunning()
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
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let inputNode = audioEngine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: Double(WavEncoder.defaultSampleRate),
                channels: 1,
                interleaved: true
            ) else {
                stage = .failed("无法初始化 16kHz PCM 音频格式。")
                return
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

                Task { @MainActor in
                    self.latestLevel = lvl
                    self.latestDbfs = db
                }
            }

            audioEngine.prepare()
            try audioEngine.start()
            recordingStartDate = Date()
            stage = .recording(elapsedSeconds: 0, level01: 0, dbfs: -60)

            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let start = self.recordingStartDate else { return }
                    let elapsed = Date().timeIntervalSince(start)
                    self.stage = .recording(elapsedSeconds: elapsed, level01: self.latestLevel, dbfs: self.latestDbfs)
                }
            }
        } catch {
            stage = .failed("启动录音失败：\(error.localizedDescription)")
        }
    }

    private func stopEngineIfRunning() {
        timer?.invalidate()
        timer = nil
        if audioEngine.isRunning {
            audioEngine.inputNode.removeTap(onBus: 0)
            audioEngine.stop()
        }
    }

    private func transcribeWithAppleSpeech(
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
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "未授权 Apple 语音识别权限，请在系统设置中开启。")
        }

        let localeId: String
        switch appLanguage {
        case .zhCN: localeId = "zh-CN"
        case .zhHK: localeId = "zh-HK"
        case .en: localeId = "en-US"
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId)), recognizer.isAvailable else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "Apple 端侧语音识别当前不可用，请切换云端 ASR 重试。")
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
