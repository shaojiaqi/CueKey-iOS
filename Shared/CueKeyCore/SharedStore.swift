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

    public static func resolvedKeychainAccessGroup() -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "CueKeyKeychainAccessGroup") as? String else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("$(") {
            return nil
        }
        return trimmed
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

    private let defaults: UserDefaults
    private let hasAppGroupAccess: Bool
    private let keychainFallback: KeychainSecretStore?
    private let atomicStore: CueKeyAtomicFileStore?
    private var encoder: JSONEncoder { JSONEncoder() }
    private var decoder: JSONDecoder { JSONDecoder() }

    public init(suiteName: String = CueKeyConstants.appGroupId()) {
        let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName)
        let groupAvailable = containerURL != nil
        self.hasAppGroupAccess = groupAvailable
        if let containerURL, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
            self.keychainFallback = nil
            self.atomicStore = CueKeyAtomicFileStore(
                baseDirectory: containerURL.appendingPathComponent("CueKeyIPC", isDirectory: true)
            )
        } else {
            self.defaults = .standard
            self.keychainFallback = KeychainSecretStore(service: Self.sharedStateKeychainService)
            self.atomicStore = nil
        }
    }

    public init(
        userDefaults: UserDefaults,
        keychainFallback: KeychainSecretStore? = nil,
        ipcDirectory: URL? = nil
    ) {
        self.defaults = userDefaults
        self.hasAppGroupAccess = (keychainFallback == nil)
        self.keychainFallback = keychainFallback
        self.atomicStore = ipcDirectory.map { CueKeyAtomicFileStore(baseDirectory: $0) }
    }

    public var isUsingKeychainFallback: Bool {
        !hasAppGroupAccess && keychainFallback != nil
    }

    public var isAppGroupAvailable: Bool {
        hasAppGroupAccess && atomicStore != nil
    }

    public var ipcDirectoryPath: String? {
        atomicStore?.baseDirectory.path
    }

    private func writeData(_ data: Data, forKey key: String) {
        defaults.set(data, forKey: key)
        if let fallback = keychainFallback {
            fallback.saveData(data, account: key)
        }
    }

    private func readData(forKey key: String) -> Data? {
        if let fallback = keychainFallback, let kcData = fallback.readData(account: key) {
            return kcData
        }
        return defaults.data(forKey: key)
    }

    private func writeString(_ value: String, forKey key: String) {
        defaults.set(value, forKey: key)
        if let fallback = keychainFallback {
            fallback.saveSecret(value, account: key)
        }
    }

    private func readString(forKey key: String) -> String? {
        if let fallback = keychainFallback, let kcStr = fallback.readSecret(account: key) {
            return kcStr
        }
        return defaults.string(forKey: key)
    }

    private func removeValue(forKey key: String) {
        defaults.removeObject(forKey: key)
        keychainFallback?.deleteSecret(account: key)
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

    // MARK: Shortcuts Screenshot Cache (Atomic File + Darwin Notify)

    public func saveScreenshotCache(_ cache: SharedScreenshotCache, notify: Bool = true) {
        if let atomicStore {
            atomicStore.write(cache, fileName: AtomicFiles.screenshotCache)
        } else if let data = try? encoder.encode(cache) {
            writeData(data, forKey: Keys.screenshotCache)
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.screenshotUpdated)
        }
    }

    public func loadScreenshotCache() -> SharedScreenshotCache? {
        if let atomicStore, let loaded = atomicStore.read(SharedScreenshotCache.self, fileName: AtomicFiles.screenshotCache) {
            return loaded
        }
        guard let data = readData(forKey: Keys.screenshotCache) else { return nil }
        return try? decoder.decode(SharedScreenshotCache.self, from: data)
    }

    public func clearScreenshotCache() {
        atomicStore?.remove(fileName: AtomicFiles.screenshotCache)
        removeValue(forKey: Keys.screenshotCache)
    }

    public func saveScreenshotConsumption(_ record: ScreenshotConsumptionRecord) {
        if let atomicStore {
            atomicStore.write(record, fileName: AtomicFiles.screenshotConsumption)
        } else if let data = try? encoder.encode(record) {
            writeData(data, forKey: Keys.screenshotConsumption)
        }
    }

    public func loadScreenshotConsumption() -> ScreenshotConsumptionRecord? {
        if let atomicStore, let loaded = atomicStore.read(ScreenshotConsumptionRecord.self, fileName: AtomicFiles.screenshotConsumption) {
            return loaded
        }
        guard let data = readData(forKey: Keys.screenshotConsumption) else { return nil }
        return try? decoder.decode(ScreenshotConsumptionRecord.self, from: data)
    }

    public func clearScreenshotConsumption() {
        atomicStore?.remove(fileName: AtomicFiles.screenshotConsumption)
        removeValue(forKey: Keys.screenshotConsumption)
    }

    // MARK: ReplayKit Live Screen Snapshot (Atomic File + Darwin Notify)

    public func saveLiveScreenSnapshot(_ snapshot: LiveScreenSnapshot, notify: Bool = true) {
        if let atomicStore {
            atomicStore.write(snapshot, fileName: AtomicFiles.liveScreenSnapshot)
        } else if let data = try? encoder.encode(snapshot) {
            writeData(data, forKey: Keys.liveScreenSnapshot)
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.liveSnapshotUpdated)
        }
    }

    public func loadLiveScreenSnapshot() -> LiveScreenSnapshot? {
        if let atomicStore, let loaded = atomicStore.read(LiveScreenSnapshot.self, fileName: AtomicFiles.liveScreenSnapshot) {
            return loaded
        }
        guard let data = readData(forKey: Keys.liveScreenSnapshot) else { return nil }
        return try? decoder.decode(LiveScreenSnapshot.self, from: data)
    }

    // MARK: Voice Relay Handoff (Atomic File + Darwin Notify)

    public func saveVoiceRelayPayload(_ payload: VoiceRelayPayload, notify: Bool = true) {
        if let atomicStore {
            atomicStore.write(payload, fileName: AtomicFiles.voiceRelayPayload)
        } else if let data = try? encoder.encode(payload) {
            writeData(data, forKey: Keys.voiceRelayPayload)
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.voiceStateChanged)
        }
    }

    public func loadVoiceRelayPayload() -> VoiceRelayPayload? {
        if let atomicStore, let loaded = atomicStore.read(VoiceRelayPayload.self, fileName: AtomicFiles.voiceRelayPayload) {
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
        if let atomicStore {
            atomicStore.write(command, fileName: AtomicFiles.voiceCommand)
        } else if let data = try? encoder.encode(command) {
            writeData(data, forKey: Keys.voiceCommand)
        }
    }

    public func loadVoiceCommand() -> BackgroundVoiceCommand? {
        if let atomicStore, let loaded = atomicStore.read(BackgroundVoiceCommand.self, fileName: AtomicFiles.voiceCommand) {
            return loaded
        }
        guard let data = readData(forKey: Keys.voiceCommand) else { return nil }
        return try? decoder.decode(BackgroundVoiceCommand.self, from: data)
    }

    public func saveBackgroundVoiceState(_ state: BackgroundVoiceState, notify: Bool = true) {
        if let atomicStore {
            atomicStore.write(state, fileName: AtomicFiles.backgroundVoiceState)
        } else if let data = try? encoder.encode(state) {
            writeData(data, forKey: Keys.backgroundVoiceState)
        }
        if notify {
            CueKeyDarwinNotifier.shared.post(.voiceStateChanged)
        }
    }

    public func loadBackgroundVoiceState() -> BackgroundVoiceState? {
        if let atomicStore, let loaded = atomicStore.read(BackgroundVoiceState.self, fileName: AtomicFiles.backgroundVoiceState) {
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
        if let atomicStore {
            atomicStore.write(heartbeat, fileName: AtomicFiles.backgroundVoiceHeartbeat)
        } else if let data = try? encoder.encode(heartbeat) {
            writeData(data, forKey: Keys.backgroundVoiceHeartbeat)
        }
    }

    public func loadBackgroundVoiceHeartbeat() -> BackgroundVoiceHeartbeat? {
        if let atomicStore, let loaded = atomicStore.read(BackgroundVoiceHeartbeat.self, fileName: AtomicFiles.backgroundVoiceHeartbeat) {
            return loaded
        }
        guard let data = readData(forKey: Keys.backgroundVoiceHeartbeat) else { return nil }
        return try? decoder.decode(BackgroundVoiceHeartbeat.self, from: data)
    }

    public func saveKeyboardHiddenAtEpochMs(_ epochMs: Int64?) {
        if let epochMs {
            if let atomicStore {
                atomicStore.write(epochMs, fileName: AtomicFiles.keyboardHiddenAt)
            } else {
                writeString(String(epochMs), forKey: Keys.keyboardHiddenAtEpochMs)
            }
        } else {
            atomicStore?.remove(fileName: AtomicFiles.keyboardHiddenAt)
            removeValue(forKey: Keys.keyboardHiddenAtEpochMs)
        }
    }

    public func loadKeyboardHiddenAtEpochMs() -> Int64? {
        if let atomicStore {
            return atomicStore.read(Int64.self, fileName: AtomicFiles.keyboardHiddenAt)
        }
        guard let str = readString(forKey: Keys.keyboardHiddenAtEpochMs) else { return nil }
        return Int64(str)
    }

    // MARK: Cross-Process Diagnostics (Producer-Isolated Atomic Files — Zero Cross-Process RMW Races)

    public func loadIpcDiagnostics() -> CueKeyIpcDiagnostics {
        var base: CueKeyIpcDiagnostics
        if let atomicStore, let loaded = atomicStore.read(CueKeyIpcDiagnostics.self, fileName: AtomicFiles.ipcDiagnostics) {
            base = loaded
        } else if let data = readData(forKey: Keys.ipcDiagnostics),
                  let decoded = try? decoder.decode(CueKeyIpcDiagnostics.self, from: data) {
            base = decoded
        } else {
            base = CueKeyIpcDiagnostics()
        }

        if let atomicStore {
            if let sc = atomicStore.read(ShortcutDiagPayload.self, fileName: AtomicFiles.diagShortcut) {
                base.lastShortcutRunEpochMs = sc.lastShortcutRunEpochMs
                base.lastShortcutStatus = sc.lastShortcutStatus
            }
            if let lv = atomicStore.read(LiveDiagPayload.self, fileName: AtomicFiles.diagLive) {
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
        if let atomicStore {
            atomicStore.write(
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
        let before = loadIpcDiagnostics()
        var diag = before
        mutate(&diag)
        if let atomicStore {
            if diag.lastShortcutRunEpochMs != before.lastShortcutRunEpochMs || diag.lastShortcutStatus != before.lastShortcutStatus {
                atomicStore.write(
                    ShortcutDiagPayload(lastShortcutRunEpochMs: diag.lastShortcutRunEpochMs, lastShortcutStatus: diag.lastShortcutStatus),
                    fileName: AtomicFiles.diagShortcut
                )
            }
            if diag.lastLiveOcrEpochMs != before.lastLiveOcrEpochMs ||
                diag.lastLiveOcrLineCount != before.lastLiveOcrLineCount ||
                diag.lastLiveGatePassed != before.lastLiveGatePassed ||
                diag.lastLiveStatus != before.lastLiveStatus {
                atomicStore.write(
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
                atomicStore.write(VoiceDiagPayload(lastVoiceError: diag.lastVoiceError), fileName: AtomicFiles.diagVoice)
            }
        } else if let data = try? encoder.encode(diag) {
            writeData(data, forKey: Keys.ipcDiagnostics)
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
        return defaults.bool(forKey: Keys.keyboardHasFullAccess)
    }

    public func lastRecordedKeyboardSeenEpochMs() -> Int64 {
        if let str = readString(forKey: Keys.keyboardLastSeenEpochMs), let val = Int64(str) {
            return val
        }
        return Int64(defaults.double(forKey: Keys.keyboardLastSeenEpochMs))
    }
}
