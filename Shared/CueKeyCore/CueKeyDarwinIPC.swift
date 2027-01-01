import Foundation
import CoreFoundation

// MARK: - Darwin Cross-Process Notification Events

/// System-level Darwin notifications (`CFNotificationCenterGetDarwinNotifyCenter`)
/// enabling microsecond cross-process signaling between CueKeyApp, CueKeyKeyboard,
/// Shortcuts AppIntents, and CueKeyLiveBroadcast without UserDefaults polling.
public enum CueKeyDarwinEvent: String, CaseIterable, Sendable {
    case voiceRequestStart = "chat.jiaqi.cuekey.ipc.voiceRequestStart"
    case voiceRequestStop = "chat.jiaqi.cuekey.ipc.voiceRequestStop"
    case voiceRequestCancel = "chat.jiaqi.cuekey.ipc.voiceRequestCancel"
    case voiceRequestDeactivate = "chat.jiaqi.cuekey.ipc.voiceRequestDeactivate"
    case voiceRequestShutdown = "chat.jiaqi.cuekey.ipc.voiceRequestShutdown"
    case voiceStateChanged = "chat.jiaqi.cuekey.ipc.voiceStateChanged"
    case screenshotUpdated = "chat.jiaqi.cuekey.ipc.screenshotUpdated"
    case liveSnapshotUpdated = "chat.jiaqi.cuekey.ipc.liveSnapshotUpdated"
}

/// Lifetime token returned by `CueKeyDarwinNotifier.observe`. Automatically unregisters on `deinit`.
public final class CueKeyDarwinObserverToken: @unchecked Sendable {
    private let id: UUID
    private let event: CueKeyDarwinEvent
    private var invalidated = false
    private let lock = NSLock()

    fileprivate init(id: UUID, event: CueKeyDarwinEvent) {
        self.id = id
        self.event = event
    }

    public func invalidate() {
        lock.lock()
        guard !invalidated else {
            lock.unlock()
            return
        }
        invalidated = true
        lock.unlock()
        CueKeyDarwinNotifier.shared.removeObserver(id: id, event: event)
    }

    deinit {
        invalidate()
    }
}

/// Thread-safe wrapper over `CFNotificationCenterGetDarwinNotifyCenter()`.
public final class CueKeyDarwinNotifier: @unchecked Sendable {
    public static let shared = CueKeyDarwinNotifier()

    private let lock = NSLock()
    private var handlersByEvent: [String: [UUID: @Sendable () -> Void]] = [:]

    private init() {}

    public func post(_ event: CueKeyDarwinEvent) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(event.rawValue as CFString),
            nil,
            nil,
            true
        )
    }

    public func observe(
        _ event: CueKeyDarwinEvent,
        handler: @escaping @Sendable () -> Void
    ) -> CueKeyDarwinObserverToken {
        let id = UUID()
        lock.lock()
        defer { lock.unlock() }
        var bucket = handlersByEvent[event.rawValue] ?? [:]
        let shouldRegisterWithCF = bucket.isEmpty
        bucket[id] = handler
        handlersByEvent[event.rawValue] = bucket

        if shouldRegisterWithCF {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let observerPtr = Unmanaged.passUnretained(self).toOpaque()
            CFNotificationCenterAddObserver(
                center,
                observerPtr,
                Self.darwinCallback,
                event.rawValue as CFString,
                nil,
                .deliverImmediately
            )
        }

        return CueKeyDarwinObserverToken(id: id, event: event)
    }

    fileprivate func removeObserver(id: UUID, event: CueKeyDarwinEvent) {
        lock.lock()
        defer { lock.unlock() }
        let shouldUnregisterFromCF: Bool
        if var bucket = handlersByEvent[event.rawValue] {
            bucket.removeValue(forKey: id)
            if bucket.isEmpty {
                handlersByEvent.removeValue(forKey: event.rawValue)
                shouldUnregisterFromCF = true
            } else {
                handlersByEvent[event.rawValue] = bucket
                shouldUnregisterFromCF = false
            }
        } else {
            shouldUnregisterFromCF = false
        }

        if shouldUnregisterFromCF {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let observerPtr = Unmanaged.passUnretained(self).toOpaque()
            CFNotificationCenterRemoveObserver(
                center,
                observerPtr,
                CFNotificationName(event.rawValue as CFString),
                nil
            )
        }
    }

    private func dispatch(eventName: String) {
        lock.lock()
        let handlers = Array(handlersByEvent[eventName]?.values ?? [:].values)
        lock.unlock()
        for handler in handlers {
            handler()
        }
    }

    private static let darwinCallback: CFNotificationCallback = { _, observer, name, _, _ in
        guard let observer, let rawName = name?.rawValue as String? else { return }
        let notifier = Unmanaged<CueKeyDarwinNotifier>.fromOpaque(observer).takeUnretainedValue()
        notifier.dispatch(eventName: rawName)
    }
}

// MARK: - App Group Atomic File Store (Zero File-Lock, Mapped Read-Only)

/// Lock-free cross-process JSON storage under the App Group shared container.
/// Writes via `.atomic` (temporary file + POSIX `rename(2)`), preventing `cfprefsd` lag and
/// `0xdead10cc` suspended-file-lock terminations. Uses per-call local encoders/decoders for strict concurrency safety.
public final class CueKeyAtomicFileStore: @unchecked Sendable {
    public let baseDirectory: URL
    private let fileManager: FileManager
    private let ioQueue = DispatchQueue(label: "chat.jiaqi.cuekey.atomic.io", attributes: .concurrent)

    public init(baseDirectory: URL, fileManager: FileManager = .default) {
        self.baseDirectory = baseDirectory
        self.fileManager = fileManager
        ensureAccessibleDirectory()
    }

    public static func appGroupIPCStore(appGroupId: String = CueKeyConstants.appGroupId()) -> CueKeyAtomicFileStore? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId) else {
            return nil
        }
        let ipcDir = container.appendingPathComponent("CueKeyIPC", isDirectory: true)
        return CueKeyAtomicFileStore(baseDirectory: ipcDir)
    }

    public func fileURL(for name: String) -> URL {
        baseDirectory.appendingPathComponent(name, isDirectory: false)
    }

    private func ensureAccessibleDirectory() {
        #if os(iOS)
        let attributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true, attributes: attributes)
        try? fileManager.setAttributes(attributes, ofItemAtPath: baseDirectory.path)
        #else
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        #endif
    }

    @discardableResult
    public func write<T: Encodable>(_ value: T, fileName: String) -> Bool {
        let localEncoder = JSONEncoder()
        guard let data = try? localEncoder.encode(value) else { return false }
        let url = fileURL(for: fileName)
        return ioQueue.sync(flags: .barrier) {
            do {
                #if os(iOS)
                let dirAttributes: [FileAttributeKey: Any] = [
                    .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
                ]
                try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true, attributes: dirAttributes)
                try? fileManager.setAttributes(dirAttributes, ofItemAtPath: baseDirectory.path)
                do {
                    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                } catch {
                    try data.write(to: url, options: [.atomic])
                }
                try? fileManager.setAttributes(dirAttributes, ofItemAtPath: url.path)
                #else
                try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic])
                #endif
                return true
            } catch {
                return false
            }
        }
    }

    public func read<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        let url = fileURL(for: fileName)
        return ioQueue.sync {
            guard let data = try? Data(contentsOf: url, options: [.uncached]) else {
                return nil
            }
            let localDecoder = JSONDecoder()
            return try? localDecoder.decode(type, from: data)
        }
    }

    public func remove(fileName: String) {
        let url = fileURL(for: fileName)
        ioQueue.sync(flags: .barrier) {
            try? fileManager.removeItem(at: url)
        }
    }
}

// MARK: - Background Voice IPC Payloads

public enum BackgroundVoiceAction: String, Codable, Equatable, Sendable {
    case start
    case stop
    case cancel
}

public struct BackgroundVoiceCommand: Codable, Equatable, Sendable {
    public let id: String
    public let action: BackgroundVoiceAction
    public let mode: VoiceRelayMode
    public let requestedAtEpochMs: Int64

    public init(
        id: String = UUID().uuidString,
        action: BackgroundVoiceAction,
        mode: VoiceRelayMode,
        requestedAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.action = action
        self.mode = mode
        self.requestedAtEpochMs = requestedAtEpochMs
    }
}

public enum BackgroundVoiceStatus: String, Codable, Equatable, Sendable {
    case idle
    case ready
    case recording
    case processing
    case completed
    case failed
}

public struct BackgroundVoiceState: Codable, Equatable, Sendable {
    public let sessionId: String
    public var status: BackgroundVoiceStatus
    public var mode: VoiceRelayMode
    public var level01: Float
    public var dbfs: Int
    public var elapsedSeconds: Double
    public var statusMessage: String
    public var rawTranscript: String
    public var candidates: [ReplyCandidate]
    public var errorMessage: String?
    public var updatedAtEpochMs: Int64
    public var consumed: Bool

    public init(
        sessionId: String = UUID().uuidString,
        status: BackgroundVoiceStatus = .idle,
        mode: VoiceRelayMode = .direct,
        level01: Float = 0,
        dbfs: Int = -60,
        elapsedSeconds: Double = 0,
        statusMessage: String = "",
        rawTranscript: String = "",
        candidates: [ReplyCandidate] = [],
        errorMessage: String? = nil,
        updatedAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        consumed: Bool = false
    ) {
        self.sessionId = sessionId
        self.status = status
        self.mode = mode
        self.level01 = level01
        self.dbfs = dbfs
        self.elapsedSeconds = elapsedSeconds
        self.statusMessage = statusMessage
        self.rawTranscript = rawTranscript
        self.candidates = candidates
        self.errorMessage = errorMessage
        self.updatedAtEpochMs = updatedAtEpochMs
        self.consumed = consumed
    }

    public func isFresh(maxAgeSeconds: TimeInterval = 300, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince1970 - Double(updatedAtEpochMs) / 1000.0
        return age >= -5 && age <= maxAgeSeconds
    }
}

/// Written periodically by `BackgroundVoiceBridge` while the background voice keep-alive channel is active.
public struct BackgroundVoiceHeartbeat: Codable, Equatable, Sendable {
    public static let defaultIdleTimeoutSeconds: TimeInterval = TimeInterval(AiConfig.defaultVoiceIdleTimeoutSeconds) // 60 seconds default auto mic-off
    public static let keyboardHideShutdownSeconds: TimeInterval = 10 // Auto-shutdown within 10s after keyboard hides

    public let isActive: Bool
    public let heartbeatAtEpochMs: Int64
    public let idleTimeoutSeconds: TimeInterval

    public init(
        isActive: Bool,
        heartbeatAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        idleTimeoutSeconds: TimeInterval = BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds
    ) {
        self.isActive = isActive
        self.heartbeatAtEpochMs = heartbeatAtEpochMs
        self.idleTimeoutSeconds = idleTimeoutSeconds
    }

    public func isAlive(maxAgeSeconds: TimeInterval = 12, now: Date = Date()) -> Bool {
        guard isActive else { return false }
        let age = now.timeIntervalSince1970 - Double(heartbeatAtEpochMs) / 1000.0
        return age >= -5 && age <= maxAgeSeconds
    }
}

/// Pure Foundation state machine governing background microphone keep-alive deadlines and release.
/// Heartbeat ticks (`evaluateTick`) are non-mutating and can NEVER reset or extend `idleDeadline`.
public struct BackgroundVoiceLifecycleMachine: Equatable, Sendable {
    public enum TickDecision: Equatable, Sendable {
        case inactive
        case keepAlive(remainingSeconds: Int)
        case stopStuckRecording
        case shutdown(reason: String)
    }

    public private(set) var isActive: Bool = false
    public private(set) var isRecording: Bool = false
    public private(set) var keepAliveEnabled: Bool = false
    public private(set) var idleDeadline: Date?
    public private(set) var recordingDeadline: Date?
    public private(set) var keyboardHiddenAt: Date?

    public init() {}

    public mutating func activate(
        now: Date = Date(),
        keepAliveEnabled: Bool,
        idleTimeoutSeconds: TimeInterval = BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds
    ) {
        self.isActive = true
        self.isRecording = false
        self.keepAliveEnabled = keepAliveEnabled
        self.idleDeadline = now.addingTimeInterval(max(1, idleTimeoutSeconds))
        self.recordingDeadline = nil
        self.keyboardHiddenAt = nil
    }

    public mutating func beginRecording(
        now: Date = Date(),
        maxRecordingSeconds: TimeInterval = 60
    ) {
        guard isActive else { return }
        self.isRecording = true
        self.recordingDeadline = now.addingTimeInterval(max(5, maxRecordingSeconds))
        self.keyboardHiddenAt = nil
    }

    /// Transitions out of recording. Returns `true` when hardware MUST be torn down immediately
    /// (default zero-keep-alive mode), or `false` when optional 30s keep-alive continues.
    @discardableResult
    public mutating func finishRecording(
        now: Date = Date(),
        keepAliveEnabled: Bool,
        idleTimeoutSeconds: TimeInterval = BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds
    ) -> Bool {
        self.isRecording = false
        self.recordingDeadline = nil
        self.keepAliveEnabled = keepAliveEnabled
        if !keepAliveEnabled {
            shutdown()
            return true
        }
        self.idleDeadline = now.addingTimeInterval(max(1, idleTimeoutSeconds))
        return false
    }

    /// Transitions out of recording cleanly after cancellation (zero ASR/LLM).
    /// Resets absolute deadline if keep-alive is enabled, or releases immediately if disabled.
    @discardableResult
    public mutating func cancelRecording(
        now: Date = Date(),
        keepAliveEnabled: Bool,
        idleTimeoutSeconds: TimeInterval = BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds
    ) -> Bool {
        finishRecording(now: now, keepAliveEnabled: keepAliveEnabled, idleTimeoutSeconds: idleTimeoutSeconds)
    }

    public mutating func setKeyboardHiddenAt(_ date: Date?) {
        self.keyboardHiddenAt = date
    }

    /// Non-mutating watchdog check: NEVER resets or extends `idleDeadline`.
    public func evaluateTick(
        now: Date = Date(),
        keyboardHideGraceSeconds: TimeInterval = BackgroundVoiceHeartbeat.keyboardHideShutdownSeconds
    ) -> TickDecision {
        guard isActive else { return .inactive }

        if isRecording {
            if let recDeadline = recordingDeadline, now >= recDeadline {
                return .stopStuckRecording
            }
            let remaining = idleDeadline.map { max(0, Int(ceil($0.timeIntervalSince(now)))) } ?? 0
            return .keepAlive(remainingSeconds: remaining)
        }

        if !keepAliveEnabled {
            return .shutdown(reason: "默认零占麦模式已释放麦克风")
        }

        if let hiddenAt = keyboardHiddenAt, now.timeIntervalSince(hiddenAt) >= keyboardHideGraceSeconds {
            return .shutdown(reason: "键盘已收起满 10 秒，自动释放麦克风")
        }

        guard let deadline = idleDeadline else {
            return .shutdown(reason: "保活截止时间已失效，自动释放麦克风")
        }

        let remaining = deadline.timeIntervalSince(now)
        if remaining <= 0 {
            return .shutdown(reason: "空闲保活已到期，自动彻底释放麦克风")
        }
        return .keepAlive(remainingSeconds: Int(ceil(remaining)))
    }

    public mutating func shutdown() {
        self.isActive = false
        self.isRecording = false
        self.idleDeadline = nil
        self.recordingDeadline = nil
        self.keyboardHiddenAt = nil
    }
}

/// Pure Foundation hold-to-talk gesture state rules shared by Keyboard UI and unit tests:
/// - Dragging upward >= 60pt enters the red cancel zone.
/// - Releasing inside cancel zone -> `.slideUpCancel` (zero ASR/LLM token usage).
/// - Releasing after < 350ms -> `.tooShortCancel` (anti-accidental-tap guard).
/// - Normal release >= 350ms outside cancel zone -> `.commitStop`.
/// - System `.touchCancel`: commits if held >= 500ms outside cancel zone, otherwise cancels cleanly.
public enum HoldToTalkGestureDecision {
    public static let cancelDragThresholdPoints: Double = 60.0
    public static let minHoldDurationSeconds: TimeInterval = 0.35
    public static let touchCancelCommitThresholdSeconds: TimeInterval = 0.50

    public enum ReleaseOutcome: Equatable, Sendable {
        case commitStop
        case slideUpCancel
        case tooShortCancel
        case systemCancel
    }

    public static func isInCancelZone(upwardDragPoints: Double) -> Bool {
        upwardDragPoints >= cancelDragThresholdPoints
    }

    public static func resolveRelease(
        elapsedSeconds: TimeInterval,
        isInCancelZone: Bool,
        wasSystemCancelled: Bool
    ) -> ReleaseOutcome {
        if wasSystemCancelled {
            if !isInCancelZone && elapsedSeconds >= touchCancelCommitThresholdSeconds {
                return .commitStop
            }
            return .systemCancel
        }
        if isInCancelZone {
            return .slideUpCancel
        }
        if elapsedSeconds < minHoldDurationSeconds {
            return .tooShortCancel
        }
        return .commitStop
    }
}

// MARK: - Keyboard Security & Compliance Guard (Guideline 4.4.1)

/// Pure Foundation security guard so password-field interception and globe-key visibility
/// are strictly unit-tested in `CueKeyCoreTests`.
public enum KeyboardSecurityGuard {
    private static let sensitiveContentTypes: Set<String> = [
        "password",
        "new-password",
        "one-time-code",
        "credit-card-number",
        "credit-card-security-code"
    ]

    public static func shouldBlockAiAndClipboard(
        isSecureTextEntry: Bool,
        textContentTypeRawValue: String? = nil
    ) -> Bool {
        if isSecureTextEntry { return true }
        if let raw = textContentTypeRawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           sensitiveContentTypes.contains(raw) {
            return true
        }
        return false
    }

    public static func shouldShowInKeyboardSwitchKey(needsInputModeSwitchKey: Bool) -> Bool {
        needsInputModeSwitchKey
    }
}

// MARK: - Cross-Process Diagnostic Snapshot & UI Formatters

/// Lightweight atomic diagnostic summary written by Shortcuts AppIntent, ReplayKit Broadcast Extension,
/// and BackgroundVoiceBridge so HomeTabView can display live 1-line cross-process health.
public struct CueKeyIpcDiagnostics: Codable, Equatable, Sendable {
    public var lastShortcutRunEpochMs: Int64
    public var lastShortcutStatus: String
    public var lastLiveOcrEpochMs: Int64
    public var lastLiveOcrLineCount: Int
    public var lastLiveGatePassed: Bool
    public var lastLiveStatus: String
    public var lastVoiceError: String?

    public init(
        lastShortcutRunEpochMs: Int64 = 0,
        lastShortcutStatus: String = "未触发",
        lastLiveOcrEpochMs: Int64 = 0,
        lastLiveOcrLineCount: Int = 0,
        lastLiveGatePassed: Bool = false,
        lastLiveStatus: String = "未开启",
        lastVoiceError: String? = nil
    ) {
        self.lastShortcutRunEpochMs = lastShortcutRunEpochMs
        self.lastShortcutStatus = lastShortcutStatus
        self.lastLiveOcrEpochMs = lastLiveOcrEpochMs
        self.lastLiveOcrLineCount = lastLiveOcrLineCount
        self.lastLiveGatePassed = lastLiveGatePassed
        self.lastLiveStatus = lastLiveStatus
        self.lastVoiceError = lastVoiceError
    }
}

/// Pure formatting utilities shared across UIKit keyboard and SwiftUI app (unit-tested in CueKeyCoreTests).
public enum CueKeyFormatter {
    /// Formats the keyboard top-bar context pill title without duplicating "通用"
    /// (e.g., pack "日常朋友·通用" + generic persona -> "日常朋友 · 通用", never "日常朋友·通用 · 通用").
    public static func formatContextPillTitle(
        packName: String,
        personaName: String,
        isGenericPersona: Bool
    ) -> String {
        var basePack = packName.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["·通用", " · 通用", "· 通用", " ·通用"] {
            if basePack.hasSuffix(suffix) {
                basePack = String(basePack.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        if basePack.isEmpty {
            basePack = packName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let personaShort: String
        if isGenericPersona {
            personaShort = "通用"
        } else {
            let trimmed = personaName.trimmingCharacters(in: .whitespacesAndNewlines)
            personaShort = trimmed.isEmpty ? "通用" : String(trimmed.prefix(6))
        }
        if basePack == personaShort {
            return basePack
        }
        return "\(basePack) · \(personaShort)"
    }

    /// Maps `UIReturnKeyType.rawValue` to localized Return/Send button label across `zh-Hans`, `zh-HK`, and `en`.
    /// Stable UIKit raw values: .go=1, .next=4, .search=6, .send=7, .done=9.
    public static func returnKeyTitle(
        forReturnKeyTypeRawValue rawValue: Int,
        language: AppLanguage
    ) -> String {
        switch language {
        case .zhCN:
            switch rawValue {
            case 7: return "发送"
            case 6: return "搜索"
            case 1: return "前往"
            case 9: return "完成"
            case 4: return "下一项"
            default: return "换行"
            }
        case .zhHK:
            switch rawValue {
            case 7: return "傳送"
            case 6: return "搜尋"
            case 1: return "前往"
            case 9: return "完成"
            case 4: return "下一項"
            default: return "換行"
            }
        case .en:
            switch rawValue {
            case 7: return "Send"
            case 6: return "Search"
            case 1: return "Go"
            case 9: return "Done"
            case 4: return "Next"
            default: return "Return"
            }
        }
    }

    /// Localized keyboard toolbar Done button title matching in-app trilingual language setting.
    public static func keyboardDoneTitle(for language: AppLanguage) -> String {
        returnKeyTitle(forReturnKeyTypeRawValue: 9, language: language)
    }

    /// Formats a non-empty API key into a high-contrast masked summary (e.g. `sk-••••••9a2f`)
    /// so Light Mode & real-device screenshots never render a blank row while keeping the secret protected.
    public static func maskedApiKeyDisplay(_ rawKey: String) -> String {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count <= 4 {
            return "••••"
        }
        if trimmed.count <= 9 {
            return "\(trimmed.prefix(2))••••\(trimmed.suffix(2))"
        }
        return "\(trimmed.prefix(3))••••••\(trimmed.suffix(4))"
    }

    /// Returns true when the API key row should render the crisp masked display overlay
    /// instead of a bare unfocused `SecureField` (which iOS blanks in screenshots and may fail
    /// to repaint after programmatic paste inside a SwiftUI `Form`).
    public static func shouldShowMaskedApiKeyOverlay(
        rawKey: String,
        isRevealed: Bool,
        isFocused: Bool
    ) -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !isRevealed && !isFocused
    }
}
