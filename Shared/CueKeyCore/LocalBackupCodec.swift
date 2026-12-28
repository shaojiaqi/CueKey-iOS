import Foundation

/// Portable full local user data backup bundle, 100% JSON-compatible with Android `cuekey-backup.json`.
/// Security: Strictly excludes all API keys (SiliconFlow/OpenAI & Jev Track B).
public struct AppBackupBundle: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var exportedAtEpochMs: Int64
    public var apiKeysExcluded: Bool
    public var config: AiConfig
    public var selfProfile: SelfProfile
    public var personas: [PersonaProfile]
    public var activePersonaId: String
    public var scenarioPacks: [ScenarioPack]
    public var activeScenarioPackId: String
    public var appPackageBindings: [String: String]

    public init(
        schemaVersion: Int = AppBackupBundle.currentSchemaVersion,
        exportedAtEpochMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        apiKeysExcluded: Bool = true,
        config: AiConfig,
        selfProfile: SelfProfile,
        personas: [PersonaProfile],
        activePersonaId: String,
        scenarioPacks: [ScenarioPack],
        activeScenarioPackId: String,
        appPackageBindings: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAtEpochMs = exportedAtEpochMs
        self.apiKeysExcluded = apiKeysExcluded
        self.config = config
        self.selfProfile = selfProfile
        self.personas = personas
        self.activePersonaId = activePersonaId
        self.scenarioPacks = scenarioPacks
        self.activeScenarioPackId = activeScenarioPackId
        self.appPackageBindings = appPackageBindings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.exportedAtEpochMs = try c.decodeIfPresent(Int64.self, forKey: .exportedAtEpochMs) ?? Int64(Date().timeIntervalSince1970 * 1000)
        self.apiKeysExcluded = try c.decodeIfPresent(Bool.self, forKey: .apiKeysExcluded) ?? true
        self.config = try c.decode(AiConfig.self, forKey: .config)
        self.selfProfile = try c.decodeIfPresent(SelfProfile.self, forKey: .selfProfile) ?? SelfProfile()
        self.personas = try c.decode([PersonaProfile].self, forKey: .personas)
        self.activePersonaId = try c.decodeIfPresent(String.self, forKey: .activePersonaId) ?? PersonaProfile.genericId
        self.scenarioPacks = try c.decode([ScenarioPack].self, forKey: .scenarioPacks)
        self.activeScenarioPackId = try c.decodeIfPresent(String.self, forKey: .activeScenarioPackId) ?? BuiltInScenarioPacks.idFriends
        self.appPackageBindings = try c.decodeIfPresent([String: String].self, forKey: .appPackageBindings) ?? [:]
    }
}

public enum LocalBackupCodec {
    public enum BackupError: LocalizedError {
        case emptyInput
        case missingPersonas
        case missingScenarioPacks
        case invalidJson(String)

        public var errorDescription: String? {
            switch self {
            case .emptyInput:
                return "备份内容为空"
            case .missingPersonas:
                return "备份文件缺少有效的对象档案列表"
            case .missingScenarioPacks:
                return "备份文件缺少有效的场景能力包"
            case .invalidJson(let detail):
                return "备份 JSON 解析失败，请确认文件格式正确（\(detail)）"
            }
        }
    }

    public static func exportToJson(_ bundle: AppBackupBundle) -> String {
        var sanitized = bundle
        sanitized.apiKeysExcluded = true
        sanitized.config = bundle.config.withNormalizedKeyboardHeight()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(sanitized),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    public static func parseFromJson(_ rawJson: String) -> Result<AppBackupBundle, Error> {
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return .failure(BackupError.emptyInput)
        }
        do {
            var bundle = try JSONDecoder().decode(AppBackupBundle.self, from: data)
            if bundle.personas.isEmpty {
                return .failure(BackupError.missingPersonas)
            }
            if bundle.scenarioPacks.isEmpty {
                return .failure(BackupError.missingScenarioPacks)
            }
            bundle.apiKeysExcluded = true
            bundle.config = bundle.config.withNormalizedKeyboardHeight()
            return .success(bundle)
        } catch {
            return .failure(BackupError.invalidJson(error.localizedDescription))
        }
    }
}
