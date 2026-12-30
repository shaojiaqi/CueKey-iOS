import Foundation
import AVFoundation
import Speech
import CueKeyCore

/// Optional 30-second background voice bridge (OFF by default via `AiConfig.enableBackgroundVoiceKeepAlive`):
/// - On app launch, Shortcuts runs, or standby: ZERO `AVAudioSession` or `AVAudioEngine` initialization.
/// - When `enableBackgroundVoiceKeepAlive == false` (default): immediately destroys `AVAudioEngine`
///   and deactivates `AVAudioSession` right when recording stops so the orange mic bar disappears in <1s.
/// - When `enableBackgroundVoiceKeepAlive == true` (opt-in): enforces an absolute 30-second deadline via
///   `DispatchSourceTimer` + `BackgroundVoiceLifecycleMachine` (NEVER extended by heartbeats), plus
///   automatic shutdown within 10s after keyboard `viewWillDisappear` (`voiceRequestShutdown`), plus
///   one-tap keyboard "关麦" and Main App "立即释放麦克风".
/// - Hardware teardown strictly executes:
///   `inputNode.removeTap(onBus: 0)` -> `silentPlayer.stop()` -> `engine.stop()` -> `engine.reset()` ->
///   release `AVAudioEngine` (`nil`) -> `setCategory(.ambient)` -> `setActive(false, options: .notifyOthersOnDeactivation)`.
@MainActor
public final class BackgroundVoiceBridge: ObservableObject {
    public static let idleAutoSleepSeconds: TimeInterval = BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds // 60s default
    private static let heartbeatPublishEveryTicks: Int = 3

    @Published public private(set) var isChannelActive: Bool = false
    @Published public private(set) var activeSessionStatus: BackgroundVoiceStatus = .idle
    @Published public private(set) var statusBannerMessage: String = ""
    @Published public private(set) var idleRemainingSeconds: Int = 0
    @Published public private(set) var lastActivationMode: VoiceRelayMode?
    @Published public private(set) var cancelledSessionCount: Int = 0

    private weak var appState: AppStateStore?
    private let sharedStore: CueKeySharedStore

    // Lazily allocated ONLY when the user activates keep-alive; completely nilled on teardown.
    private var audioEngine: AVAudioEngine?
    private var silentPlayer: AVAudioPlayerNode?
    private var tapInstalled = false
    private var didActivateAudioSession = false
    private var audioConverter: AVAudioConverter?
    private var targetPcmFormat: AVAudioFormat?

    // Thread-safe real-time audio capture box (accessed from CoreAudio tap thread & MainActor)
    private final class PcmCaptureBox: @unchecked Sendable {
        private static let maxBufferBytes = 2_048_000 // ~64s at 16kHz mono PCM16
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
                if buffer.count + chunk.count <= Self.maxBufferBytes {
                    buffer.append(chunk)
                }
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
    private var lifecycle = BackgroundVoiceLifecycleMachine()

    private var activeSessionId: String?
    private var activeMode: VoiceRelayMode = .direct
    private var recordingStartDate: Date?

    // GCD DispatchSourceTimer (independent of RunLoop modes; checks absolute deadline every 1s)
    private var watchdogTimer: DispatchSourceTimer?
    private var watchdogTickCounter: Int = 0
    private var levelTimer: DispatchSourceTimer?

    private var startObserver: CueKeyDarwinObserverToken?
    private var stopObserver: CueKeyDarwinObserverToken?
    private var cancelObserver: CueKeyDarwinObserverToken?
    private var deactivateObserver: CueKeyDarwinObserverToken?
    private var shutdownObserver: CueKeyDarwinObserverToken?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var activeRecognitionTask: SFSpeechRecognitionTask?
    private var activeProcessingTask: Task<Void, Never>?
    private lazy var fallbackApiClient = AiApiClient()

    public init(sharedStore: CueKeySharedStore) {
        self.sharedStore = sharedStore
        // IMPORTANT: Do NOT touch AVAudioSession or allocate AVAudioEngine in init!
        registerDarwinObservers()
    }

    public func attach(appState: AppStateStore) {
        self.appState = appState
    }

    deinit {
        startObserver?.invalidate()
        stopObserver?.invalidate()
        cancelObserver?.invalidate()
        deactivateObserver?.invalidate()
        shutdownObserver?.invalidate()
        watchdogTimer?.cancel()
        levelTimer?.cancel()
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let routeChangeObserver {
            NotificationCenter.default.removeObserver(routeChangeObserver)
        }
        if let mediaResetObserver {
            NotificationCenter.default.removeObserver(mediaResetObserver)
        }
        activeRecognitionTask?.cancel()
    }

    private func configuredIdleTimeoutSeconds() -> TimeInterval {
        TimeInterval(sharedStore.loadConfig().normalizedVoiceIdleTimeoutSeconds())
    }

    // MARK: - Public Controls

    /// Activates the optional 30-second keep-alive audio channel (only when `enableBackgroundVoiceKeepAlive == true`).
    public func activateChannel(preferredMode: VoiceRelayMode? = nil) {
        lastActivationMode = preferredMode
        let keepAliveEnabled = sharedStore.loadConfig().enableBackgroundVoiceKeepAlive
        guard keepAliveEnabled else {
            deactivateChannel(reason: "当前为默认零占麦模式，请先在「模型与语音」开启连聊保活")
            return
        }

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
                self.startUnifiedAudioEngine()
            }
        }
    }

    /// Immediately tears down `AVAudioEngine`, resets it, releases the instance, switches
    /// `AVAudioSession` back to `.ambient`, and deactivates the session so the orange bar disappears in <1s.
    public func deactivateChannel(reason: String = "已彻底释放麦克风，零后台占麦") {
        setCapturing(false, clearBuffer: true)
        stopWatchdogTimer()
        stopLevelTimer()
        lifecycle.shutdown()
        sharedStore.saveKeyboardHiddenAtEpochMs(nil)

        teardownAudioHardwareAndDeactivateSession(forceSessionDeactivate: true)

        isChannelActive = false
        activeSessionStatus = .idle
        statusBannerMessage = reason
        idleRemainingSeconds = 0

        publishHeartbeat(isActive: false)
        sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
            status: .idle,
            mode: activeMode,
            statusMessage: reason,
            consumed: true
        ))
    }

    // MARK: - Strict Hardware Teardown

    private func teardownAudioHardwareAndDeactivateSession(forceSessionDeactivate: Bool) {
        activeProcessingTask?.cancel()
        activeProcessingTask = nil
        activeRecognitionTask?.cancel()
        activeRecognitionTask = nil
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
            silentPlayer?.stop()
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }
        audioEngine = nil
        silentPlayer = nil
        audioConverter = nil
        targetPcmFormat = nil
        tapInstalled = false

        if didActivateAudioSession || forceSessionDeactivate {
            didActivateAudioSession = false
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.ambient, options: [.mixWithOthers])
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - Darwin IPC & Lazy Audio Interruption Observers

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
        cancelObserver = CueKeyDarwinNotifier.shared.observe(.voiceRequestCancel) { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleDarwinCancelRequest()
            }
        }
        deactivateObserver = CueKeyDarwinNotifier.shared.observe(.voiceRequestDeactivate) { [weak self] in
            Task { @MainActor [weak self] in
                self?.deactivateChannel(reason: "已在键盘一键关麦")
            }
        }
        shutdownObserver = CueKeyDarwinNotifier.shared.observe(.voiceRequestShutdown) { [weak self] in
            Task { @MainActor [weak self] in
                self?.deactivateChannel(reason: "键盘已收起，已自动彻底释放麦克风")
            }
        }
    }

    private func registerAudioInterruptionObserverLazily() {
        if interruptionObserver == nil {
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
        if routeChangeObserver == nil {
            routeChangeObserver = NotificationCenter.default.addObserver(
                forName: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                let reasonVal = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                Task { @MainActor [weak self] in
                    guard let self, self.isChannelActive, let reasonVal,
                          let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
                          (reason == .oldDeviceUnavailable || reason == .newDeviceAvailable) else {
                        return
                    }
                    // Audio hardware format may change (e.g. AirPods HFP 16kHz <-> built-in 48kHz).
                    // Safely rebuild engine preserving the existing absolute 60s deadline (NEVER extend timer!).
                    if self.activeSessionStatus == .recording {
                        self.finishRecordingAndProcess()
                    } else if self.sharedStore.loadConfig().enableBackgroundVoiceKeepAlive {
                        self.startUnifiedAudioEngine(preserveExistingDeadline: true)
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
                    self?.deactivateChannel(reason: "系统音频服务已重置，麦克风已安全释放")
                }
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
            // Never revive an expired or disabled channel after interruption!
            guard sharedStore.loadConfig().enableBackgroundVoiceKeepAlive else {
                deactivateChannel(reason: "中断结束后已释放麦克风")
                return
            }
            if case .shutdown(let reason) = lifecycle.evaluateTick(now: Date()) {
                deactivateChannel(reason: reason)
                return
            }
            let opts = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
            if opts.contains(.shouldResume), let engine = audioEngine {
                try? AVAudioSession.sharedInstance().setActive(true, options: [])
                if !engine.isRunning {
                    try? engine.start()
                }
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

        guard isChannelActive, audioEngine != nil else {
            publishHeartbeat(isActive: false)
            recordVoiceFailure(
                sessionId: sessionId,
                mode: mode,
                shortStatus: "通道已关闭",
                errorMessage: "后台麦克风已释放，请再点一次语音按钮开始说话。"
            )
            return
        }
        guard activeSessionStatus != .recording && activeSessionStatus != .processing else { return }

        sharedStore.saveKeyboardHiddenAtEpochMs(nil)
        lifecycle.beginRecording(now: Date())
        beginBackgroundCapture(sessionId: sessionId, mode: mode)
    }

    private func handleDarwinStopRequest() {
        guard activeSessionStatus == .recording else { return }
        finishRecordingAndProcess()
    }

    /// Immediately discards captured PCM buffer with ZERO VAD / ASR / LLM network calls.
    public func handleDarwinCancelRequest() {
        stopLevelTimer()
        _ = drainCapturedPcm()
        cancelledSessionCount += 1

        let config = sharedStore.loadConfig()
        let timeout = TimeInterval(config.normalizedVoiceIdleTimeoutSeconds())
        let shouldReleaseImmediately = lifecycle.cancelRecording(
            now: Date(),
            keepAliveEnabled: config.enableBackgroundVoiceKeepAlive,
            idleTimeoutSeconds: timeout
        )
        if shouldReleaseImmediately || !isChannelActive {
            stopWatchdogTimer()
            teardownAudioHardwareAndDeactivateSession(forceSessionDeactivate: true)
            isChannelActive = false
            activeSessionStatus = .idle
            idleRemainingSeconds = 0
            statusBannerMessage = "已取消录音并释放麦克风"
            publishHeartbeat(isActive: false)
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                sessionId: activeSessionId ?? UUID().uuidString,
                status: .idle,
                mode: activeMode,
                statusMessage: "已取消录音",
                consumed: true
            ))
        } else {
            activeSessionStatus = .ready
            idleRemainingSeconds = Int(timeout)
            statusBannerMessage = "已取消录音（零 Token 消耗），\(Int(timeout)) 秒无操作自动关麦"
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                sessionId: activeSessionId ?? UUID().uuidString,
                status: .ready,
                mode: activeMode,
                statusMessage: "已取消录音",
                consumed: true
            ))
        }
    }

    // MARK: - Single Unified Audio Engine (Allocated Lazily, Destroyed Completely on Teardown)

    private func startUnifiedAudioEngine(preserveExistingDeadline: Bool = false) {
        // Always start from a clean slate
        let preservedDeadline = preserveExistingDeadline ? lifecycle.idleDeadline : nil
        teardownAudioHardwareAndDeactivateSession(forceSessionDeactivate: false)
        if !preserveExistingDeadline {
            sharedStore.saveKeyboardHiddenAtEpochMs(nil)
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .default,
                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])
            didActivateAudioSession = true
            registerAudioInterruptionObserverLazily()

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)

            let playbackFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)
            engine.mainMixerNode.outputVolume = 0.0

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
                throw NSError(domain: "BackgroundVoiceBridge", code: 2, userInfo: [NSLocalizedDescriptionKey: "麦克风输入格式不可用"])
            }
            self.targetPcmFormat = targetFormat
            self.audioConverter = converter

            let box = captureBox
            inputNode.removeTap(onBus: 0)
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

            engine.prepare()
            try engine.start()
            player.scheduleBuffer(silentBuffer, at: nil, options: [.loops], completionHandler: nil)
            player.play()

            self.audioEngine = engine
            self.silentPlayer = player

            let timeout = configuredIdleTimeoutSeconds()
            setCapturing(false, clearBuffer: true)
            if let existingDeadline = preservedDeadline {
                let remaining = max(1.0, existingDeadline.timeIntervalSinceNow)
                lifecycle.activate(
                    now: Date(),
                    keepAliveEnabled: true,
                    idleTimeoutSeconds: remaining
                )
                idleRemainingSeconds = Int(remaining.rounded(.up))
            } else {
                lifecycle.activate(
                    now: Date(),
                    keepAliveEnabled: true,
                    idleTimeoutSeconds: timeout
                )
                idleRemainingSeconds = Int(timeout)
            }
            isChannelActive = true
            activeSessionStatus = .ready
            statusBannerMessage = "免跳转语音通道已就绪 · 请点左上角返回原 App（\(Int(timeout)) 秒无操作或收起键盘 10 秒自动关麦）"

            publishHeartbeat(isActive: true)
            sharedStore.updateIpcDiagnostics { diag in
                diag.lastVoiceError = nil
            }
            sharedStore.saveBackgroundVoiceState(BackgroundVoiceState(
                status: .ready,
                mode: lastActivationMode ?? .direct,
                statusMessage: "免跳转语音已就绪（\(Int(timeout))秒自动关麦）"
            ))

            startWatchdogTimer()
        } catch {
            teardownAudioHardwareAndDeactivateSession(forceSessionDeactivate: true)
            lifecycle.shutdown()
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

    // MARK: - Absolute Deadline DispatchSourceTimer Watchdog (NEVER Extends Deadline)

    private func startWatchdogTimer() {
        stopWatchdogTimer()
        watchdogTickCounter = 0
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.tickWatchdog()
            }
        }
        watchdogTimer = timer
        timer.resume()
    }

    private func stopWatchdogTimer() {
        watchdogTimer?.setEventHandler {}
        watchdogTimer?.cancel()
        watchdogTimer = nil
    }

    private func stopLevelTimer() {
        levelTimer?.setEventHandler {}
        levelTimer?.cancel()
        levelTimer = nil
    }

    private func tickWatchdog() {
        guard isChannelActive else {
            stopWatchdogTimer()
            return
        }

        // Sync optional keyboard-hidden timestamp written by KeyboardViewController.viewWillDisappear
        if let hiddenMs = sharedStore.loadKeyboardHiddenAtEpochMs(), hiddenMs > 0 {
            lifecycle.setKeyboardHiddenAt(Date(timeIntervalSince1970: Double(hiddenMs) / 1000.0))
        } else {
            lifecycle.setKeyboardHiddenAt(nil)
        }

        let now = Date()
        switch lifecycle.evaluateTick(now: now) {
        case .inactive:
            stopWatchdogTimer()
            return

        case .stopStuckRecording:
            // Safety guard: prevent a missed stop signal from keeping the mic open indefinitely
            finishRecordingAndProcess()
            return

        case .shutdown(let reason):
            deactivateChannel(reason: reason)
            return

        case .keepAlive(let remainingSeconds):
            idleRemainingSeconds = remainingSeconds
            watchdogTickCounter += 1

            if let engine = audioEngine, !engine.isRunning {
                do {
                    try engine.start()
                    if let player = silentPlayer, !player.isPlaying {
                        player.play()
                    }
                } catch {
                    deactivateChannel(reason: "音频通道被系统中断，已释放麦克风")
                    return
                }
            }

            // Heartbeat publication NEVER mutates or extends lifecycle.idleDeadline!
            if watchdogTickCounter % Self.heartbeatPublishEveryTicks == 0 {
                publishHeartbeat(isActive: true)
            }
        }
    }

    private func publishHeartbeat(isActive: Bool) {
        sharedStore.saveBackgroundVoiceHeartbeat(BackgroundVoiceHeartbeat(
            isActive: isActive,
            heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            idleTimeoutSeconds: configuredIdleTimeoutSeconds()
        ))
    }

    // MARK: - Background Capture & ASR / Polish Pipeline

    private func beginBackgroundCapture(sessionId: String, mode: VoiceRelayMode) {
        guard let engine = audioEngine else {
            deactivateChannel(reason: "后台音频引擎未就绪，已释放麦克风")
            return
        }
        if !engine.isRunning {
            do {
                try engine.start()
                if let player = silentPlayer, !player.isPlaying {
                    player.play()
                }
            } catch {
                deactivateChannel(reason: "后台音频引擎已暂停，请重新开启")
                recordVoiceFailure(
                    sessionId: sessionId,
                    mode: mode,
                    shortStatus: "通道中断",
                    errorMessage: "后台音频引擎已暂停（\(error.localizedDescription)），请再点一次语音。"
                )
                return
            }
        }

        activeSessionId = sessionId
        activeMode = mode
        recordingStartDate = Date()
        audioConverter?.reset()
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

        stopLevelTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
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
        levelTimer = timer
        timer.resume()
    }

    private func finishRecordingAndProcess() {
        stopLevelTimer()

        let sessionId = activeSessionId ?? UUID().uuidString
        let mode = activeMode
        let capturedPcm = drainCapturedPcm()
        let config = sharedStore.loadConfig()
        let timeout = TimeInterval(config.normalizedVoiceIdleTimeoutSeconds())

        // Evaluate immediate-release vs keep-alive synchronously BEFORE network ASR!
        let shouldReleaseImmediately = lifecycle.finishRecording(
            now: Date(),
            keepAliveEnabled: config.enableBackgroundVoiceKeepAlive,
            idleTimeoutSeconds: timeout
        )
        if shouldReleaseImmediately {
            stopWatchdogTimer()
            teardownAudioHardwareAndDeactivateSession(forceSessionDeactivate: true)
            isChannelActive = false
            idleRemainingSeconds = 0
            publishHeartbeat(isActive: false)
        } else {
            idleRemainingSeconds = Int(timeout)
        }

        let energy = VoiceActivityDetector.analyzePcmSpeechEnergy(
            pcmBytes: capturedPcm,
            sampleRate: WavEncoder.defaultSampleRate
        )
        guard energy.hasEffectiveSpeech else {
            activeSessionStatus = isChannelActive ? .ready : .idle
            let msg = capturedPcm.isEmpty
                ? "未采集到音频数据，请确认麦克风权限或重新说话。"
                : "未检测到有效人声（本地 20ms VAD 已拦截，零 Token 消耗），请靠近麦克风重试。"
            statusBannerMessage = msg
            recordVoiceFailure(sessionId: sessionId, mode: mode, shortStatus: "静音已拦截", errorMessage: msg)
            return
        }

        let apiKey = (appState?.primaryApiKey.isEmpty == false ? appState?.primaryApiKey : nil)
            ?? KeychainSecretStore().readPrimaryApiKey()

        if (config.voiceEngineType == .cloudASR || mode == .polish) && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeSessionStatus = isChannelActive ? .ready : .idle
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

        activeProcessingTask?.cancel()
        activeProcessingTask = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                let rawTranscript: String
                if config.voiceEngineType == .systemOnDevice {
                    rawTranscript = try await self.transcribeOnDevice(
                        wavData: wavData,
                        appLanguage: config.appLanguage,
                        autoCleanFillers: config.voiceAutoCleanFillers
                    )
                } else {
                    let client = self.appState?.apiClient ?? self.fallbackApiClient
                    let result = await client.transcribeAudio(
                        wavBytes: wavData,
                        config: config,
                        apiKey: apiKey
                    )
                    rawTranscript = try result.get()
                }
                try Task.checkCancellation()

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
                    let pipeline = self.appState?.pipeline ?? JudgeDraftPipeline(gateway: self.fallbackApiClient)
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

                self.activeSessionStatus = self.isChannelActive ? .ready : .idle
                self.statusBannerMessage = self.isChannelActive
                    ? "语音已完成（\(hotwordFixed.prefix(12))），剩余约 \(self.idleRemainingSeconds) 秒自动关麦"
                    : "语音已完成（\(hotwordFixed.prefix(12))），麦克风已彻底释放"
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
                self.activeSessionStatus = self.isChannelActive ? .ready : .idle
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
