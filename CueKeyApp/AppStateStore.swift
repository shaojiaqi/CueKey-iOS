import Foundation
import SwiftUI
import UIKit
import CueKeyCore

/// UIKit fallback helper to guarantee system keyboard dismissal from any SwiftUI Form, Alert, or Sheet.
@MainActor
public enum CueKeyKeyboardDismisser {
    public static func dismiss() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.endEditing(true)
            }
        }
    }
}

@MainActor
public final class AppStateStore: ObservableObject {
    public let sharedStore: CueKeySharedStore
    public let secretStore: KeychainSecretStore
    public let apiClient: AiApiClient
    public let pipeline: JudgeDraftPipeline
    public let backgroundVoiceBridge: BackgroundVoiceBridge

    @Published public var config: AiConfig
    @Published public var selfProfile: SelfProfile
    @Published public var personas: [PersonaProfile]
    @Published public var activePersonaId: String
    @Published public var scenarioPacks: [ScenarioPack]
    @Published public var activeScenarioPackId: String

    @Published public var primaryApiKey: String
    @Published public var jevApiKey: String

    @Published public var selectedTab: Int = 0
    @Published public var activeVoiceRelayMode: VoiceRelayMode?
    @Published public var isKeyboardEnabled: Bool = false
    @Published public var keyboardHasFullAccess: Bool = false
    @Published public var latestScreenshotCache: SharedScreenshotCache?
    @Published public var liveScreenSnapshot: LiveScreenSnapshot?

    public init(
        sharedStore: CueKeySharedStore = CueKeySharedStore(),
        secretStore: KeychainSecretStore = KeychainSecretStore()
    ) {
        self.sharedStore = sharedStore
        self.secretStore = secretStore
        self.apiClient = AiApiClient()
        self.pipeline = JudgeDraftPipeline(gateway: self.apiClient)
        self.backgroundVoiceBridge = BackgroundVoiceBridge(sharedStore: sharedStore)

        self.config = sharedStore.loadConfig()
        self.selfProfile = sharedStore.loadSelfProfile()
        self.personas = sharedStore.loadPersonas()
        self.activePersonaId = sharedStore.loadActivePersonaId()
        self.scenarioPacks = sharedStore.loadScenarioPacks()
        self.activeScenarioPackId = sharedStore.loadActiveScenarioPackId()

        self.primaryApiKey = secretStore.readPrimaryApiKey()
        self.jevApiKey = secretStore.readJevApiKey()

        self.backgroundVoiceBridge.attach(appState: self)
        #if DEBUG
        applyDebugLaunchArgumentsIfPresent()
        #endif
        refreshDiagnostics()
    }

    #if DEBUG
    private func applyDebugLaunchArgumentsIfPresent() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-cuekey-qa-reset") {
            let clean = AiConfig()
            self.config = clean
            self.sharedStore.saveConfig(clean)
            self.activePersonaId = PersonaProfile.genericId
            self.activeScenarioPackId = BuiltInScenarioPacks.idFriends
            self.sharedStore.saveActivePersonaId(PersonaProfile.genericId)
            self.sharedStore.saveActiveScenarioPackId(BuiltInScenarioPacks.idFriends)
        }
        if let idx = args.firstIndex(of: "-cuekey-qa-tab"), idx + 1 < args.count,
           let tab = Int(args[idx + 1]), (0...3).contains(tab) {
            self.selectedTab = tab
        }
        if let idx = args.firstIndex(of: "-cuekey-qa-lang"), idx + 1 < args.count {
            switch args[idx + 1] {
            case "zhCN": self.config.appLanguage = .zhCN
            case "zhHK": self.config.appLanguage = .zhHK
            case "en": self.config.appLanguage = .en
            default: break
            }
            self.sharedStore.saveConfig(self.config)
        }
        if let idx = args.firstIndex(of: "-cuekey-qa-theme"), idx + 1 < args.count {
            switch args[idx + 1] {
            case "light": self.config.themeMode = .light
            case "dark": self.config.themeMode = .dark
            case "system": self.config.themeMode = .system
            default: break
            }
            self.sharedStore.saveConfig(self.config)
        }
    }
    #endif

    public var strings: CueKeyStrings.Pack {
        CueKeyStrings.forLanguage(config.appLanguage)
    }

    public var preferredColorScheme: ColorScheme? {
        switch config.themeMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var activePersona: PersonaProfile {
        if activePersonaId == PersonaProfile.genericId { return .generic }
        return personas.first(where: { $0.id == activePersonaId }) ?? .generic
    }

    public var activeScenarioPack: ScenarioPack {
        scenarioPacks.first(where: { $0.id == activeScenarioPackId }) ?? BuiltInScenarioPacks.friends
    }

    public func refreshDiagnostics() {
        let modes = UserDefaults.standard.object(forKey: "AppleKeyboards") as? [String] ?? []
        let bundleIdPrefix = Bundle.main.bundleIdentifier ?? CueKeyConstants.defaultBundlePrefix
        isKeyboardEnabled = modes.contains { $0.contains(bundleIdPrefix) || $0.localizedCaseInsensitiveContains("cuekey") }
        // Real-time containing-app Full Access probe via Apple's official UIInputViewController().hasFullAccess
        // so HomeTabView NEVER displays a stale green checkmark when Full Access is disabled!
        keyboardHasFullAccess = isKeyboardEnabled && UIInputViewController().hasFullAccess
        latestScreenshotCache = sharedStore.loadScreenshotCache()
        liveScreenSnapshot = sharedStore.loadLiveScreenSnapshot()
    }

    public func saveConfig() {
        config = config.withNormalizedKeyboardHeight()
        sharedStore.saveConfig(config)
    }

    public func saveSelfProfile() {
        sharedStore.saveSelfProfile(selfProfile)
    }

    public func savePersonas() {
        sharedStore.savePersonas(personas)
        sharedStore.saveActivePersonaId(activePersonaId)
    }

    public func saveScenarioPacks() {
        sharedStore.saveScenarioPacks(scenarioPacks)
        sharedStore.saveActiveScenarioPackId(activeScenarioPackId)
    }

    public func saveSecrets() {
        secretStore.savePrimaryApiKey(primaryApiKey)
        secretStore.saveJevApiKey(jevApiKey)
    }

    public func applySiliconFlowPreset() {
        config.baseUrl = AiConfig.defaultSiliconFlowBaseUrl
        config.textModel = AiConfig.defaultTextModel
        config.fallbackTextModel = AiConfig.defaultFallbackTextModel
        config.visionModel = AiConfig.defaultVisionModel
        config.asrModel = AiConfig.defaultAsrModel
        config.disableThinking = true
        saveConfig()
    }

    public func exportBackupJson() -> String {
        saveConfig()
        saveSelfProfile()
        savePersonas()
        saveScenarioPacks()
        return LocalBackupCodec.exportToJson(sharedStore.exportBackupBundle())
    }

    public func importBackupJson(_ rawJson: String) -> Result<String, Error> {
        switch LocalBackupCodec.parseFromJson(rawJson) {
        case .success(let bundle):
            sharedStore.applyBackupBundle(bundle)
            self.config = sharedStore.loadConfig()
            self.selfProfile = sharedStore.loadSelfProfile()
            self.personas = sharedStore.loadPersonas()
            self.activePersonaId = sharedStore.loadActivePersonaId()
            self.scenarioPacks = sharedStore.loadScenarioPacks()
            self.activeScenarioPackId = sharedStore.loadActiveScenarioPackId()
            return .success("已成功导入 \(bundle.personas.count) 个对象档案与 \(bundle.scenarioPacks.count) 套场景能力包（API Key 未被覆盖）。")
        case .failure(let err):
            return .failure(err)
        }
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == CueKeyConstants.urlScheme else { return }
        let host = url.host?.lowercased() ?? ""
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let modeStr = comps?.queryItems?.first(where: { $0.name == "mode" })?.value?.lowercased()
        let mode: VoiceRelayMode = (modeStr == "direct") ? .direct : .polish

        if host == "voice-activate" {
            let latestConfig = sharedStore.loadConfig()
            self.config = latestConfig
            if latestConfig.enableBackgroundVoiceKeepAlive {
                selectedTab = 0
                activeVoiceRelayMode = nil
                backgroundVoiceBridge.activateChannel(preferredMode: mode)
            } else {
                // Default zero-keep-alive mode: single-shot recording that immediately releases mic on stop
                backgroundVoiceBridge.deactivateChannel(reason: "已切回单次录音模式，用完即刻释放麦克风")
                activeVoiceRelayMode = mode
            }
        } else if host == "voice" || host == "voice-relay" {
            activeVoiceRelayMode = mode
        } else if host == "profiles" {
            selectedTab = 1
        } else if host == "settings" {
            selectedTab = 2
        }
    }
}
