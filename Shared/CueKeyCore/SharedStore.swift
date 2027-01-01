import Foundation

public enum CueKeyConstants {
    public static let defaultBundlePrefix = "chat.jiaqi.cuekey"
    public static let defaultAppGroupId = "group.chat.jiaqi.cuekey"
    public static let defaultBroadcastBundleId = "chat.jiaqi.cuekey.live"
    public static let urlScheme = "cuekey"

    public static func appGroupId() -> String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "CueKeyAppGroupId") as? String,
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !configured.contains("$(") {
            return configured
        }
        return defaultAppGroupId
    }

    public static func broadcastExtensionBundleId() -> String {
        if let configured = Bundle.main.object(forInfoDictionaryKey: "CueKeyBroadcastBundleId") as? String,
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !configured.contains("$(") {
            return configured
        }
        return defaultBroadcastBundleId
    }

    /// Validates an explicit Apple Keychain Access Group string (`<10-char TeamID>.<suffix>`).
    /// Rejects unexpanded Xcode variables (`$(...)`), empty prefixes (`.chat.jiaqi.cuekey.shared`
    /// when `DEVELOPMENT_TEAM` is empty), and bare suffixes missing a Team ID prefix
    /// (`chat.jiaqi.cuekey.shared` when `$(AppIdentifierPrefix)` expands to `""` in Info.plist),
    /// preventing `errSecMissingEntitlement (-34018)` failures on Keychain IPC.
    public static func normalizeKeychainAccessGroup(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("$(") {
            return nil
        }
        guard let dotIndex = trimmed.firstIndex(of: ".") else {
            return nil
        }
        let prefix = trimmed[..<dotIndex]
        let suffix = trimmed[trimmed.index(after: dotIndex)...]
        guard prefix.count == 10,
              prefix.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }),
              !suffix.isEmpty,
              !suffix.hasPrefix(".") else {
            return nil
        }
        return trimmed
    }

    public static func resolvedKeychainAccessGroup() -> String? {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CueKeyKeychainAccessGroup") as? String
        return normalizeKeychainAccessGroup(raw)
    }
}

// MARK: - App Group Cross-Process Payloads

/// OCR result written by Shortcuts / Back Tap `AnalyzeScreenshotIntent` (never saved to Photos).
public struct SharedScreenshotCache: Codable, Equatable, Sendable {
    public let transcript: String
    public let detectedContactName: String?
    public let timestamps: [String]
    public let totalCharCount: Int
    public let looksLikeImageHeavy: Bool
    public let isGroupChat: Bool
    public let capturedAtEpochMs: Int64
    public let sourceLabel: String

    public init(
        transcript: String,
        detectedContactName: String? = nil,
        timestamps: [String] = [],
        totalCharCount: Int = 0,
        looksLikeImageHeavy: Bool = false,
        isGroupChat: Bool = false,
        capturedAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        sourceLabel: String = "Shortcuts"
    ) {
        self.transcript = transcript
        self.detectedContactName = detectedContactName
        self.timestamps = timestamps
        self.totalCharCount = totalCharCount
        self.looksLikeImageHeavy = looksLikeImageHeavy
        self.isGroupChat = isGroupChat
        self.capturedAtEpochMs = capturedAtEpochMs
        self.sourceLabel = sourceLabel
    }

    public func isFresh(maxAgeSeconds: TimeInterval = 180, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince1970 - Double(capturedAtEpochMs) / 1000.0
        return age >= -5 && age <= maxAgeSeconds
    }
}

/// Records which screenshot cache was already consumed in which host text input (`documentIdentifier`),
/// preventing cross-conversation leakage even if iOS recreates the keyboard extension between chats.
public struct ScreenshotConsumptionRecord: Codable, Equatable, Sendable {
    public let screenshotEpochMs: Int64
    public let documentId: String
    public let contactName: String?
    public let consumedAtEpochMs: Int64

    public init(
        screenshotEpochMs: Int64,
        documentId: String,
        contactName: String? = nil,
        consumedAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.screenshotEpochMs = screenshotEpochMs
        self.documentId = documentId
        self.contactName = contactName
        self.consumedAtEpochMs = consumedAtEpochMs
    }
}

public enum ScreenshotCacheValidation: Equatable, Sendable {
    case valid(SharedScreenshotCache)
    case missing
    case expired(ageSeconds: Int)
    case alreadyConsumedInOtherConversation(previousContact: String?)
}

/// Deterministic anti-leakage guard for `SharedScreenshotCache`.
/// Enforces:
/// 1. Strict active freshness window (default 60s) to block stale screenshots.
/// 2. Cross-conversation consumption blocking via iOS 16+ `UITextDocumentProxy.documentIdentifier`.
public enum ScreenshotCacheGuard {
    public static let activeMaxAgeSeconds: TimeInterval = 60

    public static func validate(
        cache: SharedScreenshotCache?,
        currentDocumentId: String?,
        lastConsumption: ScreenshotConsumptionRecord?,
        maxAgeSeconds: TimeInterval = activeMaxAgeSeconds,
        now: Date = Date()
    ) -> ScreenshotCacheValidation {
        guard let cache,
              !cache.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .missing
        }

        if let consumption = lastConsumption,
           consumption.screenshotEpochMs == cache.capturedAtEpochMs,
           let currentDoc = currentDocumentId, !currentDoc.isEmpty,
           !consumption.documentId.isEmpty,
           consumption.documentId != currentDoc {
            return .alreadyConsumedInOtherConversation(previousContact: consumption.contactName ?? cache.detectedContactName)
        }

        let age = now.timeIntervalSince1970 - Double(cache.capturedAtEpochMs) / 1000.0
        if age < -5 || age > maxAgeSeconds {
            return .expired(ageSeconds: max(Int(age), Int(maxAgeSeconds) + 1))
        }

        return .valid(cache)
    }
}

/// Live screen reading snapshot written by `CueKeyLiveBroadcast` (ReplayKit Broadcast Upload Extension).
/// Only updated with conversation content when two-sided bubbles (`hasTwoSidedConversation`) are detected.
public struct LiveScreenSnapshot: Codable, Equatable, Sendable {
    public var isBroadcasting: Bool
    public var heartbeatAtEpochMs: Int64
    public var updatedAtEpochMs: Int64
    public var detectedContactName: String?
    public var formattedTranscript: String
    public var recentOtherMessages: [String]
    public var isGroupChat: Bool

    public init(
        isBroadcasting: Bool = false,
        heartbeatAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        updatedAtEpochMs: Int64 = 0,
        detectedContactName: String? = nil,
        formattedTranscript: String = "",
        recentOtherMessages: [String] = [],
        isGroupChat: Bool = false
    ) {
        self.isBroadcasting = isBroadcasting
        self.heartbeatAtEpochMs = heartbeatAtEpochMs
        self.updatedAtEpochMs = updatedAtEpochMs
        self.detectedContactName = detectedContactName
        self.formattedTranscript = formattedTranscript
        self.recentOtherMessages = recentOtherMessages
        self.isGroupChat = isGroupChat
    }

    public var isBroadcastActive: Bool {
        get { isBroadcasting }
        set { isBroadcasting = newValue }
    }

    public var latestOtherMessage: String? {
        recentOtherMessages.last(where: { !ChatScreenshotLayoutParser.isOcrNoiseFragment($0) })
    }

    public func isHeartbeatAlive(maxAgeSeconds: TimeInterval = 15, now: Date = Date()) -> Bool {
        guard isBroadcasting, heartbeatAtEpochMs > 0 else { return false }
        let age = now.timeIntervalSince1970 - Double(heartbeatAtEpochMs) / 1000.0
        return age >= -5 && age <= maxAgeSeconds
    }
}

public enum VoiceRelayMode: String, Codable, Sendable {
    case direct
    case polish
}

/// Voice handoff payload written by Main App after `cuekey://voice?mode=direct|polish` completes,
/// automatically picked up by Keyboard Extension on next appearance.
public struct VoiceRelayPayload: Codable, Equatable, Sendable {
    public let id: String
    public let mode: VoiceRelayMode
    public let rawTranscript: String
    public let candidates: [ReplyCandidate]
    public let createdAtEpochMs: Int64
    public var consumed: Bool

    public init(
        id: String = UUID().uuidString,
        mode: VoiceRelayMode,
        rawTranscript: String,
        candidates: [ReplyCandidate] = [],
        createdAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        consumed: Bool = false
    ) {
        self.id = id
        self.mode = mode
        self.rawTranscript = rawTranscript
        self.candidates = candidates
        self.createdAtEpochMs = createdAtEpochMs
        self.consumed = consumed
    }

    public func isFresh(maxAgeSeconds: TimeInterval = 300, now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince1970 - Double(createdAtEpochMs) / 1000.0
        return !consumed && age >= -5 && age <= maxAgeSeconds
    }
}

// MARK: - App Group Shared Store

/// Non-secret shared state store with automatic dual-backend support:
/// 1. Paid Apple Developer Team (App Groups enabled): uses App Group `UserDefaults(suiteName:)`.
/// 2. Free Personal Team (App Groups unavailable): automatically mirrors and reads cross-process
///    state via shared Keychain (`keychain-access-groups`), enabling full App ↔ Keyboard ↔ LiveBroadcast
///    sync without requiring a paid Developer account.
/// All API keys remain strictly isolated in `KeychainSecretStore` under a separate service namespace.
public final class CueKeySharedStore: @unchecked Sendable {
    private enum Keys {
        static let config = "cuekey.v1.config"
        static let selfProfile = "cuekey.v1.selfProfile"
        static let personas = "cuekey.v1.personas"
        static let activePersonaId = "cuekey.v1.activePersonaId"
        static let scenarioPacks = "cuekey.v1.scenarioPacks"
        static let activeScenarioPackId = "cuekey.v1.activeScenarioPackId"
        static let screenshotCache = "cuekey.v1.screenshotCache"
        static let screenshotCacheClearedAt = "cuekey.v1.screenshotCacheClearedAt"
        static let screenshotConsumption = "cuekey.v1.screenshotConsumption"
        static let liveScreenSnapshot = "cuekey.v1.liveScreenSnapshot"
        static let voiceRelayPayload = "cuekey.v1.voiceRelayPayload"
        static let voiceCommand = "cuekey.v1.voiceCommand"
        static let backgroundVoiceState = "cuekey.v1.backgroundVoiceState"
        static let backgroundVoiceHeartbeat = "cuekey.v1.backgroundVoiceHeartbeat"
        static let keyboardHiddenAtEpochMs = "cuekey.v1.keyboardHiddenAtEpochMs"
        static let ipcDiagnostics = "cuekey.v1.ipcDiagnostics"
        static let keyboardHasFullAccess = "cuekey.v1.keyboardHasFullAccess"
        static let keyboardLastSeenEpochMs = "cuekey.v1.keyboardLastSeenEpochMs"
    }

    private enum AtomicFiles {
        static let screenshotCache = "screenshot_cache.json"
        static let screenshotCacheClearedAt = "screenshot_cleared_at.json"
        static let screenshotConsumption = "screenshot_consumption.json"
        static let liveScreenSnapshot = "live_snapshot.json"
        static let voiceRelayPayload = "voice_relay.json"
        static let voiceCommand = "voice_command.json"
        static let backgroundVoiceState = "voice_state.json"
        static let backgroundVoiceHeartbeat = "voice_heartbeat.json"
        static let keyboardHiddenAt = "keyboard_hidden_at.json"
        static let ipcDiagnostics = "ipc_diagnostics.json"
        static let diagShortcut = "diag_shortcut.json"
        static let diagLive = "diag_live.json"
        static let diagVoice = "diag_voice.json"
    }

    private struct ShortcutDiagPayload: Codable {
        var lastShortcutRunEpochMs: Int64
        var lastShortcutStatus: String
    }

    private struct LiveDiagPayload: Codable {
        var lastLiveOcrEpochMs: Int64
        var lastLiveOcrLineCount: Int
        var lastLiveGatePassed: Bool
        var lastLiveStatus: String
    }

    private struct VoiceDiagPayload: Codable {
        var lastVoiceError: String?
    }

    public static let sharedStateKeychainService = "chat.jiaqi.cuekey.sharedstate"
    /// Upper byte bound for Keychain IPC mirror items so oversized OCR captures never bloat
    /// `securityd` SQLite storage, trigger `errSecParam`, or spike `.appex` extension memory.
    public static let maxKeychainMirrorBytes = 12_288

    private let stateLock = NSLock()
    private let dynamicSuiteName: String?
    private let containerURLProvider: (@Sendable (String) -> URL?)?
    private var defaultsStorage: UserDefaults
    private var hasAppGroupAccessStorage: Bool
    private var atomicStoreStorage: CueKeyAtomicFileStore?
    private let keychainFallback: KeychainSecretStore?
    /// Cross-process mirror (Shared Keychain in production; injectable in tests) used to guarantee
    /// screenshot/live/diagnostic delivery even if App Group container access differs across targets
    /// or fails transiently on a keyboard extension.
    private let ipcMirror: SharedKeyValueMirror?
    private var encoder: JSONEncoder { JSONEncoder() }
    private var decoder: JSONDecoder { JSONDecoder() }

    public init(
        suiteName: String = CueKeyConstants.appGroupId(),
        containerURLProvider: (@Sendable (String) -> URL?)? = nil,
        sharedMirror: SharedKeyValueMirror? = nil
    ) {
        let provider: @Sendable (String) -> URL? = containerURLProvider ?? {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
        self.dynamicSuiteName = suiteName
        self.containerURLProvider = provider
        let containerURL = provider(suiteName)
        let mirror: SharedKeyValueMirror = sharedMirror ?? KeychainSecretStore(service: Self.sharedStateKeychainService)
        self.ipcMirror = mirror
        if let containerURL, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaultsStorage = suiteDefaults
            self.hasAppGroupAccessStorage = true
            self.keychainFallback = nil
            self.atomicStoreStorage = CueKeyAtomicFileStore(
                baseDirectory: containerURL.appendingPathComponent("CueKeyIPC", isDirectory: true)
            )
        } else {
            self.defaultsStorage = .standard
            self.hasAppGroupAccessStorage = false
            self.keychainFallback = mirror as? KeychainSecretStore
            self.atomicStoreStorage = nil
        }
    }

    public init(
        userDefaults: UserDefaults,
        keychainFallback: KeychainSecretStore? = nil,
        ipcDirectory: URL? = nil,
        sharedMirror: SharedKeyValueMirror? = nil
    ) {
        self.dynamicSuiteName = nil
        self.containerURLProvider = nil
        self.defaultsStorage = userDefaults
        self.hasAppGroupAccessStorage = (keychainFallback == nil)
        self.keychainFallback = keychainFallback
        self.ipcMirror = sharedMirror ?? keychainFallback
        self.atomicStoreStorage = ipcDirectory.map { CueKeyAtomicFileStore(baseDirectory: $0) }
    }

    private func resolveBackends() -> (defaults: UserDefaults, atomicStore: CueKeyAtomicFileStore?, hasAppGroupAccess: Bool) {
        stateLock.lock()
        defer { stateLock.unlock() }
        if atomicStoreStorage == nil,
           let suiteName = dynamicSuiteName,
           let provider = containerURLProvider,
           let containerURL = provider(suiteName) {
            atomicStoreStorage = CueKeyAtomicFileStore(
                baseDirectory: containerURL.appendingPathComponent("CueKeyIPC", isDirectory: true)
            )
            if let suiteDefaults = UserDefaults(suiteName: suiteName) {
                defaultsStorage = suiteDefaults
            }
            hasAppGroupAccessStorage = true
        }
        return (defaultsStorage, atomicStoreStorage, hasAppGroupAccessStorage)
    }

    public var isUsingKeychainFallback: Bool {
        let backends = resolveBackends()
        return !backends.hasAppGroupAccess && (keychainFallback != nil || ipcMirror != nil)
    }

    public var isAppGroupAvailable: Bool {
        let backends = resolveBackends()
        return backends.hasAppGroupAccess && backends.atomicStore != nil
    }

    public var ipcDirectoryPath: String? {
        resolveBackends().atomicStore?.baseDirectory.path
    }

    private func writeData(_ data: Data, forKey key: String) {
        let backends = resolveBackends()
        backends.defaults.set(data, forKey: key)
        if !backends.hasAppGroupAccess || keychainFallback != nil {
            ipcMirror?.saveData(data, account: key)
        }
    }

    private func readData(forKey key: String) -> Data? {
        let backends = resolveBackends()
        if (!backends.hasAppGroupAccess || keychainFallback != nil),
           let mirrored = ipcMirror?.readData(account: key) {
            return mirrored
        }
        return backends.defaults.data(forKey: key)
    }

    private func writeString(_ value: String, forKey key: String) {
        let backends = resolveBackends()
        backends.defaults.set(value, forKey: key)
        if (!backends.hasAppGroupAccess || keychainFallback != nil), let data = value.data(using: .utf8) {
            ipcMirror?.saveData(data, account: key)
        }
    }

    private func readString(forKey key: String) -> String? {
        let backends = resolveBackends()
        if (!backends.hasAppGroupAccess || keychainFallback != nil),
           let data = ipcMirror?.readData(account: key),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return backends.defaults.string(forKey: key)
    }

    private func removeValue(forKey key: String) {
        let backends = resolveBackends()
        backends.defaults.removeObject(forKey: key)
        ipcMirror?.deleteSecret(account: key)
    }

    // MARK: Config & Profiles

    public func loadConfig() -> AiConfig {
        guard let data = readData(forKey: Keys.config),
              let cfg = try? decoder.decode(AiConfig.self, from: data) else {
            return AiConfig()
        }
        return cfg.withNormalizedKeyboardHeight()
    }

    public func saveConfig(_ config: AiConfig) {
        if let data = try? encoder.encode(config.withNormalizedKeyboardHeight()) {
            writeData(data, forKey: Keys.config)
        }
    }

    public func loadSelfProfile() -> SelfProfile {
        guard let data = readData(forKey: Keys.selfProfile),
              let profile = try? decoder.decode(SelfProfile.self, from: data) else {
            return SelfProfile()
        }
        return profile
    }

    public func saveSelfProfile(_ profile: SelfProfile) {
        if let data = try? encoder.encode(profile) {
            writeData(data, forKey: Keys.selfProfile)
        }
    }

    public func loadPersonas() -> [PersonaProfile] {
        guard let data = readData(forKey: Keys.personas),
              let list = try? decoder.decode([PersonaProfile].self, from: data),
              !list.isEmpty else {
            return PersonaProfile.defaults()
        }
        return list
    }

    public func savePersonas(_ personas: [PersonaProfile]) {
        if let data = try? encoder.encode(personas) {
            writeData(data, forKey: Keys.personas)
        }
    }

    public func loadActivePersonaId() -> String {
        readString(forKey: Keys.activePersonaId) ?? PersonaProfile.genericId
    }

    public func saveActivePersonaId(_ id: String) {
        writeString(id, forKey: Keys.activePersonaId)
    }

    public func activePersona() -> PersonaProfile {
        let activeId = loadActivePersonaId()
        if activeId == PersonaProfile.genericId { return .generic }
        return loadPersonas().first(where: { $0.id == activeId }) ?? .generic
    }

    public func loadScenarioPacks() -> [ScenarioPack] {
        guard let data = readData(forKey: Keys.scenarioPacks),
              let stored = try? decoder.decode([ScenarioPack].self, from: data),
              !stored.isEmpty else {
            return BuiltInScenarioPacks.all()
        }
        // Ensure all 6 built-in packs exist while preserving user edits & custom packs
        var merged = stored
        for builtIn in BuiltInScenarioPacks.all() {
            if !merged.contains(where: { $0.id == builtIn.id }) {
                merged.append(builtIn)
            }
        }
        return merged
    }

    public func saveScenarioPacks(_ packs: [ScenarioPack]) {
        if let data = try? encoder.encode(packs) {
            writeData(data, forKey: Keys.scenarioPacks)
        }
    }

    public func loadActiveScenarioPackId() -> String {
        readString(forKey: Keys.activeScenarioPackId) ?? BuiltInScenarioPacks.idFriends
    }

    public func saveActiveScenarioPackId(_ id: String) {
        writeString(id, forKey: Keys.activeScenarioPackId)
    }

    public func activeScenarioPack() -> ScenarioPack {
        let id = loadActiveScenarioPackId()
        return loadScenarioPacks().first(where: { $0.id == id }) ?? BuiltInScenarioPacks.friends
    }

    // MARK: Backup Export & Import

    public func exportBackupBundle() -> AppBackupBundle {
        AppBackupBundle(
            config: loadConfig(),
            selfProfile: loadSelfProfile(),
            personas: loadPersonas(),
            activePersonaId: loadActivePersonaId(),
            scenarioPacks: loadScenarioPacks(),
            activeScenarioPackId: loadActiveScenarioPackId()
        )
    }

    public func applyBackupBundle(_ bundle: AppBackupBundle) {
        saveConfig(bundle.config)
        saveSelfProfile(bundle.selfProfile)
        savePersonas(bundle.personas)
        saveActivePersonaId(bundle.activePersonaId)
        saveScenarioPacks(bundle.scenarioPacks)
        saveActiveScenarioPackId(bundle.activeScenarioPackId)
    }

    // MARK: Shortcuts Screenshot Cache (Triple-Channel: Atomic File + App Group Defaults + Shared Keychain + Darwin Notify)

    private func boundedMirrorData(for cache: SharedScreenshotCache) -> Data? {
        guard let fullData = try? encoder.encode(cache) else { return nil }
        if fullData.count <= Self.maxKeychainMirrorBytes {
            return fullData
        }
        let cappedTimestamps = Array(cache.timestamps.suffix(12))
        var maxChars = min(cache.transcript.count, 3_000)
        while maxChars >= 64 {
            let trimmed = SharedScreenshotCache(
                transcript: String(cache.transcript.suffix(maxChars)),
                detectedContactName: cache.detectedContactName.map { String($0.prefix(64)) },
                timestamps: cappedTimestamps,
                totalCharCount: cache.totalCharCount,
                looksLikeImageHeavy: cache.looksLikeImageHeavy,
                isGroupChat: cache.isGroupChat,
                capturedAtEpochMs: cache.capturedAtEpochMs,
                sourceLabel: cache.sourceLabel
            )
            if let encoded = try? encoder.encode(trimmed), encoded.count <= Self.maxKeychainMirrorBytes {
                return encoded
            }
            if maxChars == 64 { break }
            maxChars = max(64, maxChars * 2 / 3)
        }
        let minimal = SharedScreenshotCache(
            transcript: String(cache.transcript.suffix(64)),
            detectedContactName: cache.detectedContactName.map { String($0.prefix(32)) },
            timestamps: [],
            totalCharCount: cache.totalCharCount,
            looksLikeImageHeavy: cache.looksLikeImageHeavy,
            isGroupChat: cache.isGroupChat,
            capturedAtEpochMs: cache.capturedAtEpochMs,
            sourceLabel: cache.sourceLabel
        )
        return try? encoder.encode(minimal)
    }

    private func boundedMirrorData(for snapshot: LiveScreenSnapshot) -> Data? {
        guard let fullData = try? encoder.encode(snapshot) else { return nil }
        if fullData.count <= Self.maxKeychainMirrorBytes {
            return fullData
        }
        let cappedMessages = snapshot.recentOtherMessages.suffix(6).map { String($0.suffix(300)) }
        var maxChars = min(snapshot.formattedTranscript.count, 2_400)
        while maxChars >= 64 {
            let trimmed = LiveScreenSnapshot(
                isBroadcasting: snapshot.isBroadcasting,
                heartbeatAtEpochMs: snapshot.heartbeatAtEpochMs,
                updatedAtEpochMs: snapshot.updatedAtEpochMs,
                detectedContactName: snapshot.detectedContactName.map { String($0.prefix(64)) },
                formattedTranscript: String(snapshot.formattedTranscript.suffix(maxChars)),
                recentOtherMessages: cappedMessages,
                isGroupChat: snapshot.isGroupChat
            )
            if let encoded = try? encoder.encode(trimmed), encoded.count <= Self.maxKeychainMirrorBytes {
                return encoded
            }
            if maxChars == 64 { break }
            maxChars = max(64, maxChars * 2 / 3)
        }
        let minimal = LiveScreenSnapshot(
            isBroadcasting: snapshot.isBroadcasting,
            heartbeatAtEpochMs: snapshot.heartbeatAtEpochMs,
            updatedAtEpochMs: snapshot.updatedAtEpochMs,
            detectedContactName: snapshot.detectedContactName.map { String($0.prefix(32)) },
            formattedTranscript: String(snapshot.formattedTranscript.suffix(64)),
            recentOtherMessages: Array(cappedMessages.suffix(3)),
            isGroupChat: snapshot.isGroupChat
        )
        return try? encoder.encode(minimal)
    }

    private func loadScreenshotCacheClearedAtEpochMs(
        backends: (defaults: UserDefaults, atomicStore: CueKeyAtomicFileStore?, hasAppGroupAccess: Bool)
    ) -> Int64 {
        var maxClearedAt: Int64 = 0
        if let atomicStore = backends.atomicStore,
           let val = atomicStore.read(Int64.self, fileName: AtomicFiles.screenshotCacheClearedAt) {
            maxClearedAt = max(maxClearedAt, val)
        }
        if let str = backends.defaults.string(forKey: Keys.screenshotCacheClearedAt),
           let val = Int64(str) {
            maxClearedAt = max(maxClearedAt, val)
        }
        if let data = ipcMirror?.readData(account: Keys.screenshotCacheClearedAt),
           let str = String(data: data, encoding: .utf8),
           let val = Int64(str) {
            maxClearedAt = max(maxClearedAt, val)
        }
        return maxClearedAt
    }

    private func clearScreenshotCacheTombstone(
        backends: (defaults: UserDefaults, atomicStore: CueKeyAtomicFileStore?, hasAppGroupAccess: Bool)
    ) {
        backends.atomicStore?.remove(fileName: AtomicFiles.screenshotCacheClearedAt)
        backends.defaults.removeObject(forKey: Keys.screenshotCacheClearedAt)
        ipcMirror?.deleteSecret(account: Keys.screenshotCacheClearedAt)
    }

    public func saveScreenshotCache(_ cache: SharedScreenshotCache, notify: Bool = true) {
        let backends = resolveBackends()
        if loadScreenshotCacheClearedAtEpochMs(backends: backends) >= cache.capturedAtEpochMs {
            clearScreenshotCacheTombstone(backends: backends)
        }
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(cache, fileName: AtomicFiles.screenshotCache)
        }
        if let data = try? encoder.encode(cache) {
            backends.defaults.set(data, forKey: Keys.screenshotCache)
            if let mirrorData = boundedMirrorData(for: cache) {
                ipcMirror?.saveData(mirrorData, account: Keys.screenshotCache)
            }
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.screenshotUpdated)
        }
    }

    public func loadScreenshotCache() -> SharedScreenshotCache? {
        let backends = resolveBackends()
        let maxClearedAt = loadScreenshotCacheClearedAtEpochMs(backends: backends)
        var candidates: [SharedScreenshotCache] = []
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(SharedScreenshotCache.self, fileName: AtomicFiles.screenshotCache) {
            candidates.append(loaded)
        }
        if let data = backends.defaults.data(forKey: Keys.screenshotCache),
           let decoded = try? decoder.decode(SharedScreenshotCache.self, from: data) {
            candidates.append(decoded)
        }
        if let mirroredData = ipcMirror?.readData(account: Keys.screenshotCache),
           let decoded = try? decoder.decode(SharedScreenshotCache.self, from: mirroredData) {
            candidates.append(decoded)
        }
        guard let best = candidates.max(by: { lhs, rhs in
            if lhs.capturedAtEpochMs != rhs.capturedAtEpochMs {
                return lhs.capturedAtEpochMs < rhs.capturedAtEpochMs
            }
            return lhs.transcript.count < rhs.transcript.count
        }) else {
            return nil
        }
        if maxClearedAt > 0 && best.capturedAtEpochMs <= maxClearedAt {
            return nil
        }
        return best
    }

    public func clearScreenshotCache() {
        let backends = resolveBackends()
        let existingMaxCapturedAt = loadScreenshotCache()?.capturedAtEpochMs ?? 0
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let tombstone = max(existingMaxCapturedAt, nowMs)

        backends.atomicStore?.remove(fileName: AtomicFiles.screenshotCache)
        backends.defaults.removeObject(forKey: Keys.screenshotCache)
        ipcMirror?.deleteSecret(account: Keys.screenshotCache)

        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(tombstone, fileName: AtomicFiles.screenshotCacheClearedAt)
        }
        let tombstoneStr = String(tombstone)
        backends.defaults.set(tombstoneStr, forKey: Keys.screenshotCacheClearedAt)
        if let data = tombstoneStr.data(using: .utf8) {
            ipcMirror?.saveData(data, account: Keys.screenshotCacheClearedAt)
        }
    }

    public func saveScreenshotConsumption(_ record: ScreenshotConsumptionRecord) {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(record, fileName: AtomicFiles.screenshotConsumption)
        }
        if let data = try? encoder.encode(record) {
            backends.defaults.set(data, forKey: Keys.screenshotConsumption)
            ipcMirror?.saveData(data, account: Keys.screenshotConsumption)
        }
    }

    public func loadScreenshotConsumption() -> ScreenshotConsumptionRecord? {
        let backends = resolveBackends()
        var candidates: [ScreenshotConsumptionRecord] = []
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(ScreenshotConsumptionRecord.self, fileName: AtomicFiles.screenshotConsumption) {
            candidates.append(loaded)
        }
        if let data = backends.defaults.data(forKey: Keys.screenshotConsumption),
           let decoded = try? decoder.decode(ScreenshotConsumptionRecord.self, from: data) {
            candidates.append(decoded)
        }
        if let mirroredData = ipcMirror?.readData(account: Keys.screenshotConsumption),
           let decoded = try? decoder.decode(ScreenshotConsumptionRecord.self, from: mirroredData) {
            candidates.append(decoded)
        }
        return candidates.max(by: { $0.consumedAtEpochMs < $1.consumedAtEpochMs })
    }

    public func clearScreenshotConsumption() {
        let backends = resolveBackends()
        backends.atomicStore?.remove(fileName: AtomicFiles.screenshotConsumption)
        backends.defaults.removeObject(forKey: Keys.screenshotConsumption)
        ipcMirror?.deleteSecret(account: Keys.screenshotConsumption)
    }

    // MARK: ReplayKit Live Screen Snapshot (Triple-Channel: Atomic File + App Group Defaults + Shared Keychain + Darwin Notify)

    public func saveLiveScreenSnapshot(_ snapshot: LiveScreenSnapshot, notify: Bool = true) {
        let backends = resolveBackends()
        var normalized = snapshot
        if !normalized.isBroadcasting && normalized.heartbeatAtEpochMs == 0 && normalized.updatedAtEpochMs == 0 {
            normalized.updatedAtEpochMs = Int64(Date().timeIntervalSince1970 * 1000)
        }
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(normalized, fileName: AtomicFiles.liveScreenSnapshot)
        }
        if let data = try? encoder.encode(normalized) {
            backends.defaults.set(data, forKey: Keys.liveScreenSnapshot)
            if let mirrorData = boundedMirrorData(for: normalized) {
                ipcMirror?.saveData(mirrorData, account: Keys.liveScreenSnapshot)
            }
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.liveSnapshotUpdated)
        }
    }

    public func loadLiveScreenSnapshot() -> LiveScreenSnapshot? {
        let backends = resolveBackends()
        var candidates: [LiveScreenSnapshot] = []
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(LiveScreenSnapshot.self, fileName: AtomicFiles.liveScreenSnapshot) {
            candidates.append(loaded)
        }
        if let data = backends.defaults.data(forKey: Keys.liveScreenSnapshot),
           let decoded = try? decoder.decode(LiveScreenSnapshot.self, from: data) {
            candidates.append(decoded)
        }
        if let mirroredData = ipcMirror?.readData(account: Keys.liveScreenSnapshot),
           let decoded = try? decoder.decode(LiveScreenSnapshot.self, from: mirroredData) {
            candidates.append(decoded)
        }
        return candidates.max(by: { lhs, rhs in
            let lhsTs = max(lhs.heartbeatAtEpochMs, lhs.updatedAtEpochMs)
            let rhsTs = max(rhs.heartbeatAtEpochMs, rhs.updatedAtEpochMs)
            if lhsTs != rhsTs {
                return lhsTs < rhsTs
            }
            // If timestamps tie and one explicitly stopped broadcasting, prefer the stopped state.
            if lhs.isBroadcasting != rhs.isBroadcasting {
                return lhs.isBroadcasting && !rhs.isBroadcasting
            }
            return lhs.formattedTranscript.count < rhs.formattedTranscript.count
        })
    }

    // MARK: Voice Relay Handoff (Atomic File + Darwin Notify)

    public func saveVoiceRelayPayload(_ payload: VoiceRelayPayload, notify: Bool = true) {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(payload, fileName: AtomicFiles.voiceRelayPayload)
        }
        if let data = try? encoder.encode(payload) {
            writeData(data, forKey: Keys.voiceRelayPayload)
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.voiceStateChanged)
        }
    }

    public func loadVoiceRelayPayload() -> VoiceRelayPayload? {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(VoiceRelayPayload.self, fileName: AtomicFiles.voiceRelayPayload) {
            return loaded
        }
        guard let data = readData(forKey: Keys.voiceRelayPayload) else { return nil }
        return try? decoder.decode(VoiceRelayPayload.self, from: data)
    }

    public func markVoiceRelayConsumed(id: String) {
        guard var payload = loadVoiceRelayPayload(), payload.id == id else { return }
        payload.consumed = true
        saveVoiceRelayPayload(payload, notify: false)
    }

    // MARK: No-Jump Background Voice IPC (Atomic Files + Darwin Notify)

    public func saveVoiceCommand(_ command: BackgroundVoiceCommand) {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(command, fileName: AtomicFiles.voiceCommand)
        } else if let data = try? encoder.encode(command) {
            writeData(data, forKey: Keys.voiceCommand)
        }
    }

    public func loadVoiceCommand() -> BackgroundVoiceCommand? {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(BackgroundVoiceCommand.self, fileName: AtomicFiles.voiceCommand) {
            return loaded
        }
        guard let data = readData(forKey: Keys.voiceCommand) else { return nil }
        return try? decoder.decode(BackgroundVoiceCommand.self, from: data)
    }

    public func saveBackgroundVoiceState(_ state: BackgroundVoiceState, notify: Bool = true) {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(state, fileName: AtomicFiles.backgroundVoiceState)
        } else if let data = try? encoder.encode(state) {
            writeData(data, forKey: Keys.backgroundVoiceState)
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.voiceStateChanged)
        }
    }

    public func loadBackgroundVoiceState() -> BackgroundVoiceState? {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(BackgroundVoiceState.self, fileName: AtomicFiles.backgroundVoiceState) {
            return loaded
        }
        guard let data = readData(forKey: Keys.backgroundVoiceState) else { return nil }
        return try? decoder.decode(BackgroundVoiceState.self, from: data)
    }

    public func markBackgroundVoiceStateConsumed(sessionId: String) {
        guard var state = loadBackgroundVoiceState(), state.sessionId == sessionId else { return }
        state.consumed = true
        saveBackgroundVoiceState(state, notify: false)
    }

    public func saveBackgroundVoiceHeartbeat(_ heartbeat: BackgroundVoiceHeartbeat) {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(heartbeat, fileName: AtomicFiles.backgroundVoiceHeartbeat)
        } else if let data = try? encoder.encode(heartbeat) {
            writeData(data, forKey: Keys.backgroundVoiceHeartbeat)
        }
    }

    public func loadBackgroundVoiceHeartbeat() -> BackgroundVoiceHeartbeat? {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore,
           let loaded = atomicStore.read(BackgroundVoiceHeartbeat.self, fileName: AtomicFiles.backgroundVoiceHeartbeat) {
            return loaded
        }
        guard let data = readData(forKey: Keys.backgroundVoiceHeartbeat) else { return nil }
        return try? decoder.decode(BackgroundVoiceHeartbeat.self, from: data)
    }

    public func saveKeyboardHiddenAtEpochMs(_ epochMs: Int64?) {
        let backends = resolveBackends()
        if let epochMs {
            if let atomicStore = backends.atomicStore {
                _ = atomicStore.write(epochMs, fileName: AtomicFiles.keyboardHiddenAt)
            } else {
                writeString(String(epochMs), forKey: Keys.keyboardHiddenAtEpochMs)
            }
        } else {
            backends.atomicStore?.remove(fileName: AtomicFiles.keyboardHiddenAt)
            removeValue(forKey: Keys.keyboardHiddenAtEpochMs)
        }
    }

    public func loadKeyboardHiddenAtEpochMs() -> Int64? {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            return atomicStore.read(Int64.self, fileName: AtomicFiles.keyboardHiddenAt)
        }
        guard let str = readString(forKey: Keys.keyboardHiddenAtEpochMs) else { return nil }
        return Int64(str)
    }

    // MARK: Cross-Process Diagnostics (Producer-Isolated Atomic Files + Mirror Reconciliation)

    public func loadIpcDiagnostics() -> CueKeyIpcDiagnostics {
        let backends = resolveBackends()
        var base = CueKeyIpcDiagnostics()

        func merge(_ incoming: CueKeyIpcDiagnostics) {
            if incoming.lastShortcutRunEpochMs >= base.lastShortcutRunEpochMs && incoming.lastShortcutRunEpochMs > 0 {
                base.lastShortcutRunEpochMs = incoming.lastShortcutRunEpochMs
                base.lastShortcutStatus = incoming.lastShortcutStatus
            }
            if incoming.lastLiveOcrEpochMs >= base.lastLiveOcrEpochMs && incoming.lastLiveOcrEpochMs > 0 {
                base.lastLiveOcrEpochMs = incoming.lastLiveOcrEpochMs
                base.lastLiveOcrLineCount = incoming.lastLiveOcrLineCount
                base.lastLiveGatePassed = incoming.lastLiveGatePassed
                base.lastLiveStatus = incoming.lastLiveStatus
            }
            if let err = incoming.lastVoiceError, !err.isEmpty {
                base.lastVoiceError = err
            }
        }

        if let data = backends.defaults.data(forKey: Keys.ipcDiagnostics),
           let decoded = try? decoder.decode(CueKeyIpcDiagnostics.self, from: data) {
            merge(decoded)
        }
        if let mirrored = ipcMirror?.readData(account: Keys.ipcDiagnostics),
           let decoded = try? decoder.decode(CueKeyIpcDiagnostics.self, from: mirrored) {
            merge(decoded)
        }
        if let atomicStore = backends.atomicStore {
            if let loaded = atomicStore.read(CueKeyIpcDiagnostics.self, fileName: AtomicFiles.ipcDiagnostics) {
                merge(loaded)
            }
            if let sc = atomicStore.read(ShortcutDiagPayload.self, fileName: AtomicFiles.diagShortcut),
               sc.lastShortcutRunEpochMs >= base.lastShortcutRunEpochMs {
                base.lastShortcutRunEpochMs = sc.lastShortcutRunEpochMs
                base.lastShortcutStatus = sc.lastShortcutStatus
            }
            if let lv = atomicStore.read(LiveDiagPayload.self, fileName: AtomicFiles.diagLive),
               lv.lastLiveOcrEpochMs >= base.lastLiveOcrEpochMs {
                base.lastLiveOcrEpochMs = lv.lastLiveOcrEpochMs
                base.lastLiveOcrLineCount = lv.lastLiveOcrLineCount
                base.lastLiveGatePassed = lv.lastLiveGatePassed
                base.lastLiveStatus = lv.lastLiveStatus
            }
            if let vc = atomicStore.read(VoiceDiagPayload.self, fileName: AtomicFiles.diagVoice) {
                base.lastVoiceError = vc.lastVoiceError
            }
        }
        return base
    }

    /// Direct zero-read producer-isolated live diagnostic write (avoids reading 4 files every 2s during ReplayKit).
    public func saveLiveDiagnostics(epochMs: Int64, lineCount: Int, gatePassed: Bool, status: String) {
        let backends = resolveBackends()
        if let atomicStore = backends.atomicStore {
            _ = atomicStore.write(
                LiveDiagPayload(
                    lastLiveOcrEpochMs: epochMs,
                    lastLiveOcrLineCount: lineCount,
                    lastLiveGatePassed: gatePassed,
                    lastLiveStatus: status
                ),
                fileName: AtomicFiles.diagLive
            )
        } else {
            updateIpcDiagnostics { diag in
                diag.lastLiveOcrEpochMs = epochMs
                diag.lastLiveOcrLineCount = lineCount
                diag.lastLiveGatePassed = gatePassed
                diag.lastLiveStatus = status
            }
        }
    }

    public func updateIpcDiagnostics(_ mutate: (inout CueKeyIpcDiagnostics) -> Void) {
        let backends = resolveBackends()
        let before = loadIpcDiagnostics()
        var diag = before
        mutate(&diag)
        if let atomicStore = backends.atomicStore {
            if diag.lastShortcutRunEpochMs != before.lastShortcutRunEpochMs || diag.lastShortcutStatus != before.lastShortcutStatus {
                _ = atomicStore.write(
                    ShortcutDiagPayload(lastShortcutRunEpochMs: diag.lastShortcutRunEpochMs, lastShortcutStatus: diag.lastShortcutStatus),
                    fileName: AtomicFiles.diagShortcut
                )
            }
            if diag.lastLiveOcrEpochMs != before.lastLiveOcrEpochMs ||
                diag.lastLiveOcrLineCount != before.lastLiveOcrLineCount ||
                diag.lastLiveGatePassed != before.lastLiveGatePassed ||
                diag.lastLiveStatus != before.lastLiveStatus {
                _ = atomicStore.write(
                    LiveDiagPayload(
                        lastLiveOcrEpochMs: diag.lastLiveOcrEpochMs,
                        lastLiveOcrLineCount: diag.lastLiveOcrLineCount,
                        lastLiveGatePassed: diag.lastLiveGatePassed,
                        lastLiveStatus: diag.lastLiveStatus
                    ),
                    fileName: AtomicFiles.diagLive
                )
            }
            if diag.lastVoiceError != before.lastVoiceError {
                _ = atomicStore.write(VoiceDiagPayload(lastVoiceError: diag.lastVoiceError), fileName: AtomicFiles.diagVoice)
            }
        }
        if let data = try? encoder.encode(diag) {
            backends.defaults.set(data, forKey: Keys.ipcDiagnostics)
            ipcMirror?.saveData(data, account: Keys.ipcDiagnostics)
        }
    }

    // MARK: Keyboard Status Diagnostics

    public func recordKeyboardStatus(hasFullAccess: Bool) {
        writeString(hasFullAccess ? "1" : "0", forKey: Keys.keyboardHasFullAccess)
        writeString(String(Int64(Date().timeIntervalSince1970 * 1000)), forKey: Keys.keyboardLastSeenEpochMs)
    }

    public func lastRecordedKeyboardFullAccess() -> Bool {
        if let str = readString(forKey: Keys.keyboardHasFullAccess) {
            return str == "1"
        }
        return resolveBackends().defaults.bool(forKey: Keys.keyboardHasFullAccess)
    }

    public func lastRecordedKeyboardSeenEpochMs() -> Int64 {
        if let str = readString(forKey: Keys.keyboardLastSeenEpochMs), let val = Int64(str) {
            return val
        }
        return Int64(resolveBackends().defaults.double(forKey: Keys.keyboardLastSeenEpochMs))
    }
}
