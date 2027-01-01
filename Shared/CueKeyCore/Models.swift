import Foundation

// MARK: - Canonical Intent & Pacing

public enum IntentCategory: String, CaseIterable, Codable, Sendable {
    case seriousSharing = "认真分享"
    case casualPoliteness = "随口客套"
    case seekingComfort = "求情绪安抚"
    case subtleProbing = "隐性试探或不满"
    case coldPerfunctory = "冷淡敷衍"
    case clearRejection = "明确拒意"

    public var label: String { rawValue }

    public static func fromLabel(_ raw: String?) -> IntentCategory {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .casualPoliteness
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = Self.allCases.first(where: { $0.label == trimmed }) {
            return exact
        }
        if trimmed.contains("认真") || trimmed.contains("分享") { return .seriousSharing }
        if trimmed.contains("安抚") || trimmed.contains("情绪") || trimmed.contains("倾诉") { return .seekingComfort }
        if trimmed.contains("试探") || trimmed.contains("不满") || trimmed.contains("抱怨") || trimmed.contains("阴阳") { return .subtleProbing }
        if trimmed.contains("冷淡") || trimmed.contains("敷衍") || trimmed.contains("冷") { return .coldPerfunctory }
        if trimmed.contains("拒") || trimmed.contains("拒绝") || trimmed.contains("结束") { return .clearRejection }
        return .casualPoliteness
    }
}

public enum PacingAdvice: String, CaseIterable, Codable, Sendable {
    case warmUp = "顺势升温"
    case steady = "平缓接话"
    case coolDown = "适度留白降温"

    public var label: String { rawValue }

    public static func fromLabel(_ raw: String?) -> PacingAdvice {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .steady
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = Self.allCases.first(where: { $0.label == trimmed }) {
            return exact
        }
        if trimmed.contains("升温") || trimmed.contains("推进") { return .warmUp }
        if trimmed.contains("降温") || trimmed.contains("留白") || trimmed.contains("克制") || trimmed.contains("后退") { return .coolDown }
        return .steady
    }
}

// MARK: - Android-Compatible Serializable Enums

public enum ReplyLanguage: String, CaseIterable, Codable, Sendable {
    case auto = "AUTO"
    case zh = "ZH"
    case zhHK = "ZH_HK"
    case zhSH = "ZH_SH"
    case en = "EN"

    public var label: String {
        switch self {
        case .auto: return "自动跟随"
        case .zh: return "简体中文"
        case .zhHK: return "港式粤语"
        case .zhSH: return "上海话"
        case .en: return "English"
        }
    }

    public var shortBadge: String {
        shortBadge(for: .zhCN)
    }

    public func shortBadge(for language: AppLanguage) -> String {
        switch language {
        case .zhCN:
            switch self {
            case .auto: return "自动"
            case .zh: return "中"
            case .zhHK: return "粤"
            case .zhSH: return "沪"
            case .en: return "EN"
            }
        case .zhHK:
            switch self {
            case .auto: return "自動"
            case .zh: return "中"
            case .zhHK: return "粵"
            case .zhSH: return "滬"
            case .en: return "EN"
            }
        case .en:
            switch self {
            case .auto: return "Auto"
            case .zh: return "ZH"
            case .zhHK: return "HK"
            case .zhSH: return "SH"
            case .en: return "EN"
            }
        }
    }

    public var promptInstruction: String {
        switch self {
        case .auto:
            return "跟随对方最新消息所使用的语言回复（对方用普通话或繁体书面普通话就回简体中文，对方明确用粤语口语就回地道港式粤语，对方明确用上海话/吴语口语就回地道日常上海话，对方用英文就回自然英文）。"
        case .zh:
            return "严格且仅使用自然口语化的简体中文普通话输出（包括候选正文 text 与 angle 标签）：严禁混入任何粤语口语词（如 係/佢/咩/咁/邊個/嚟/啲/冇/唔/嘅/咗/啦喎 等）、上海话/吴语口语词（如 侬/阿拉/啥事体/覅/哪能 等）及繁体字；即使聊天上下文出现繁体字、香港粤语、上海话或正在讨论方言，也绝不可被带偏，必须 100% 输出简体普通话。"
        case .zhHK:
            return "統一使用自然地道嘅香港廣東話口語回覆（用『係/唔係/冇/嘅/咗/啲/啦/喎』等自然港式口語，絕對唔好用書面語硬譯）。"
        case .zhSH:
            return "统一使用现代上海人微信里真会打出来的自然轻口语上海话回复（自然运用『侬、阿拉、伊、啥、啥事体、伐、覅、晓得了、蛮好额、勿要紧、哪能、勿大灵光、勿来三、一般般、夜里厢、迭个、明朝』，句尾语气词优先用『伐 / 啦 / 呀 / 嘛』）。" +
                "严禁写成『普通话硬塞两个阿拉』的假上海话，严禁使用生僻方言辞典字与字面硬拼词（禁用「搿个」「勿哪能」「夜到」「呢」）。" +
                "高频现代微信表达映射：不怎么样→「勿大灵光 / 勿来三 / 一般般」；今晚吃什么→「今朝夜里吃啥好呀 / 夜里厢吃点啥」；这个→「迭个 / 这个或省略」；好的/知道了→「晓得了 / 蛮好额 / 勿要紧」。" +
                "6 组地道微信正反例：" +
                "1) 问吃过没：❌「阿拉问侬吃了没呢」→ ✅「侬吃过饭伐」；" +
                "2) 没关系别客气：❌「阿拉觉得没关系的」→ ✅「勿要紧额 覅客气」；" +
                "3) 问什么事/怎么了：❌「阿拉看侬有啥事呢」→ ✅「啥事体呀 哪能啦」；" +
                "4) 评价不怎么样：❌「搿个东西勿哪能呢」→ ✅「迭个勿大灵光 一般般啦」；" +
                "5) 约今晚吃什么：❌「夜到吃啥呢」→ ✅「今朝夜里吃啥好呀 / 夜里厢吃点啥」；" +
                "6) 知道了/挺好的：❌「阿拉知道了搿个蛮不错」→ ✅「晓得了 蛮好额 勿要紧」。"
        case .en:
            return "Respond in concise, natural, idiomatic everyday English without stiff textbook phrasing."
        }
    }

    public func next() -> ReplyLanguage {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .auto }
        return all[(idx + 1) % all.count]
    }
}

public enum ThemeMode: String, CaseIterable, Codable, Sendable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"
}

public enum ColorPalette: String, CaseIterable, Codable, Sendable {
    case dynamic = "DYNAMIC"
    case slateBlue = "SLATE_BLUE"
    case warmPaper = "WARM_PAPER"
}

public enum AppLanguage: String, CaseIterable, Codable, Sendable {
    case zhCN = "ZH_CN"
    case zhHK = "ZH_HK"
    case en = "EN"

    public var languageTag: String {
        switch self {
        case .zhCN: return "zh-CN"
        case .zhHK: return "zh-HK"
        case .en: return "en"
        }
    }

    public var nativeDisplayName: String {
        switch self {
        case .zhCN: return "简体中文"
        case .zhHK: return "香港繁體（粵語）"
        case .en: return "English"
        }
    }
}

public enum ScreenshotEngineMode: String, CaseIterable, Codable, Sendable {
    case offlineOcrFirst = "OFFLINE_OCR_FIRST"
    case alwaysCloudVL = "ALWAYS_CLOUD_VL"

    public var label: String {
        switch self {
        case .offlineOcrFirst: return "离线 OCR 优先（快且免费）"
        case .alwaysCloudVL: return "始终使用云端 VL"
        }
    }
}

public enum OneTapCapturePreference: String, CaseIterable, Codable, Sendable {
    case followSystem = "FOLLOW_SYSTEM"
    case disabledByUser = "DISABLED_BY_USER"
}

public enum VoiceEngineType: String, CaseIterable, Codable, Sendable {
    case cloudASR = "CLOUD_ASR"
    case systemOnDevice = "SYSTEM_ON_DEVICE"
    case localSherpaSenseVoice = "LOCAL_SHERPA_SENSEVOICE"
}

public enum LocalAsrModelType: String, CaseIterable, Codable, Sendable {
    case senseVoiceMulti = "SENSEVOICE_MULTI"
    case wenetSpeechWu = "WENETSPEECH_WU"
}

public enum JudgeTrack: String, Sendable {
    case trackALLM = "Track A · LLM"
    case trackBJev = "Track B · Jev"

    public var label: String { rawValue }
}

public enum AssistMode: String, CaseIterable, Codable, Sendable {
    case clipboardReply = "CLIPBOARD_REPLY"
    case draftCheck = "DRAFT_CHECK"
    case screenshotReply = "SCREENSHOT_REPLY"
    case icebreaker = "ICEBREAKER"
    case keywordExpand = "KEYWORD_EXPAND"
    case refine = "REFINE"

    public var label: String {
        switch self {
        case .clipboardReply: return "剪贴板回复"
        case .draftCheck: return "草稿体检"
        case .screenshotReply: return "截图研判"
        case .icebreaker: return "破冰续聊"
        case .keywordExpand: return "关键词扩写"
        case .refine: return "微调改写"
        }
    }
}

// MARK: - Scenario Pack Schema Models

public struct JudgeSchema: Codable, Equatable, Sendable {
    public static let defaultPacingOptions = ["顺势推进", "平缓接话", "适度留白"]

    public var intents: [String]
    public var riskLabel: String
    public var riskDescription: String
    public var pacingOptions: [String]
    public var cautionThreshold: Int
    public var cautionHint: String

    public init(
        intents: [String] = [],
        riskLabel: String = "分寸风险",
        riskDescription: String = "0 极稳妥，9 极高风险",
        pacingOptions: [String] = JudgeSchema.defaultPacingOptions,
        cautionThreshold: Int = 7,
        cautionHint: String = "高风险或低投入信号，建议暂缓回复或礼貌结束"
    ) {
        self.intents = intents
        self.riskLabel = riskLabel
        self.riskDescription = riskDescription
        self.pacingOptions = pacingOptions
        self.cautionThreshold = cautionThreshold
        self.cautionHint = cautionHint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.intents = try c.decodeIfPresent([String].self, forKey: .intents) ?? []
        self.riskLabel = try c.decodeIfPresent(String.self, forKey: .riskLabel) ?? "分寸风险"
        self.riskDescription = try c.decodeIfPresent(String.self, forKey: .riskDescription) ?? "0 极稳妥，9 极高风险"
        self.pacingOptions = try c.decodeIfPresent([String].self, forKey: .pacingOptions) ?? Self.defaultPacingOptions
        self.cautionThreshold = try c.decodeIfPresent(Int.self, forKey: .cautionThreshold) ?? 7
        self.cautionHint = try c.decodeIfPresent(String.self, forKey: .cautionHint) ?? "高风险或低投入信号，建议暂缓回复或礼貌结束"
    }
}

public struct QuickRefineAction: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var instruction: String
    public var splitIntoTwo: Bool

    public init(
        id: String = "",
        label: String = "",
        instruction: String = "",
        splitIntoTwo: Bool = false
    ) {
        self.id = id
        self.label = label
        self.instruction = instruction
        self.splitIntoTwo = splitIntoTwo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.instruction = try c.decodeIfPresent(String.self, forKey: .instruction) ?? ""
        self.splitIntoTwo = try c.decodeIfPresent(Bool.self, forKey: .splitIntoTwo) ?? false
    }
}

public struct EntityFieldDef: Codable, Equatable, Sendable {
    public var key: String
    public var label: String
    public var hint: String

    public init(key: String = "", label: String = "", hint: String = "") {
        self.key = key
        self.label = label
        self.hint = hint
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.hint = try c.decodeIfPresent(String.self, forKey: .hint) ?? ""
    }
}

public struct ToneStyle: Codable, Equatable, Identifiable, Sendable {
    public static let defaultNames = [
        "自然接话",
        "轻松幽默",
        "情绪承接",
        "温和推进",
        "留白拉扯",
        "礼貌收尾"
    ]

    public var id: String
    public var name: String
    public var guidance: String

    public init(id: String = "", name: String = "", guidance: String = "") {
        self.id = id
        self.name = name
        self.guidance = guidance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.guidance = try c.decodeIfPresent(String.self, forKey: .guidance) ?? ""
    }

    public static func defaults() -> [ToneStyle] {
        [
            ToneStyle(
                id: "natural",
                name: "自然接话",
                guidance: "像熟人日常聊天，顺着对方话头自然回应，不端着、不刻意讨好，留一点可继续聊的话口。"
            ),
            ToneStyle(
                id: "humorous",
                name: "轻松幽默",
                guidance: "轻度调侃或自嘲化解压力，点到为止，绝对不油腻、不讲冷笑话、不开冒犯玩笑。"
            ),
            ToneStyle(
                id: "empathy",
                name: "情绪承接",
                guidance: "先接住对方的委屈、疲惫或开心，给具体共鸣而不是空泛鸡汤，不急着说教或给解决方案。"
            ),
            ToneStyle(
                id: "gentle_advance",
                name: "温和推进",
                guidance: "在氛围融洽时轻推一步（如顺手约饭、延续共同话题或表达恰当好感），低压力、给对方留台阶。"
            ),
            ToneStyle(
                id: "space_pull",
                name: "留白拉扯",
                guidance: "收住热情、短句克制，给对方空间和一点好奇心，不追问、不解释、不显得迫切。"
            ),
            ToneStyle(
                id: "polite_close",
                name: "礼貌收尾",
                guidance: "得体收束当前话题或温柔退场，不冷暴力也不纠缠，体面保留后续联系的余地。"
            )
        ]
    }
}

public struct ScenarioPack: Codable, Equatable, Identifiable, Sendable {
    public static let currentSchemaVersion = 1
    public static let defaultIcon = "💬"

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var icon: String
    public var description: String
    public var defaultLanguage: ReplyLanguage
    public var boundPackages: [String]
    public var judgeSchema: JudgeSchema
    public var tones: [ToneStyle]
    public var quickRefines: [QuickRefineAction]
    public var guardrails: [String]
    public var entityFields: [EntityFieldDef]
    public var knowledgeSnippets: [String]
    public var quickFollowUps: [String]
    public var builtIn: Bool

    public init(
        schemaVersion: Int = ScenarioPack.currentSchemaVersion,
        id: String = "",
        name: String = "",
        icon: String = ScenarioPack.defaultIcon,
        description: String = "",
        defaultLanguage: ReplyLanguage = .auto,
        boundPackages: [String] = [],
        judgeSchema: JudgeSchema = JudgeSchema(),
        tones: [ToneStyle] = [],
        quickRefines: [QuickRefineAction] = [],
        guardrails: [String] = [],
        entityFields: [EntityFieldDef] = [],
        knowledgeSnippets: [String] = [],
        quickFollowUps: [String] = [],
        builtIn: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.icon = icon
        self.description = description
        self.defaultLanguage = defaultLanguage
        self.boundPackages = boundPackages
        self.judgeSchema = judgeSchema
        self.tones = tones
        self.quickRefines = quickRefines
        self.guardrails = guardrails
        self.entityFields = entityFields
        self.knowledgeSnippets = knowledgeSnippets
        self.quickFollowUps = quickFollowUps
        self.builtIn = builtIn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? Self.defaultIcon
        self.description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.defaultLanguage = try c.decodeIfPresent(ReplyLanguage.self, forKey: .defaultLanguage) ?? .auto
        self.boundPackages = try c.decodeIfPresent([String].self, forKey: .boundPackages) ?? []
        self.judgeSchema = try c.decodeIfPresent(JudgeSchema.self, forKey: .judgeSchema) ?? JudgeSchema()
        self.tones = try c.decodeIfPresent([ToneStyle].self, forKey: .tones) ?? []
        self.quickRefines = try c.decodeIfPresent([QuickRefineAction].self, forKey: .quickRefines) ?? []
        self.guardrails = try c.decodeIfPresent([String].self, forKey: .guardrails) ?? []
        self.entityFields = try c.decodeIfPresent([EntityFieldDef].self, forKey: .entityFields) ?? []
        self.knowledgeSnippets = try c.decodeIfPresent([String].self, forKey: .knowledgeSnippets) ?? []
        self.quickFollowUps = try c.decodeIfPresent([String].self, forKey: .quickFollowUps) ?? []
        self.builtIn = try c.decodeIfPresent(Bool.self, forKey: .builtIn) ?? true
    }

    public func fingerprint() -> String {
        "\(id)|\(name)|\(defaultLanguage.rawValue)|\(judgeSchema.intents.joined(separator: ","))|\(guardrails.joined(separator: ","))|\(knowledgeSnippets.count)"
    }

    public func shortTitle() -> String {
        "\(icon) \(name)"
    }
}

// MARK: - Pipeline Result Models

public struct JudgeResult: Codable, Equatable, Sendable {
    public var intent: String
    public var confidence: Float
    public var subtext: String
    public var risk: Int
    public var riskReason: String
    public var pacing: String
    public var recommendedTones: [String]
    public var track: String
    public var fromCache: Bool
    public var riskLabel: String
    public var cautionBanner: String?
    public var optionalNoReplyHint: String?
    public var extractedFacts: [String]
    public var detectedOtherLanguage: String
    public var originalGistInUiLang: String
    public var isLastMessageFromSelf: Bool

    public init(
        intent: String,
        confidence: Float,
        subtext: String,
        risk: Int,
        riskReason: String,
        pacing: String,
        recommendedTones: [String],
        track: String = JudgeTrack.trackALLM.label,
        fromCache: Bool = false,
        riskLabel: String = "翻车风险",
        cautionBanner: String? = nil,
        optionalNoReplyHint: String? = nil,
        extractedFacts: [String] = [],
        detectedOtherLanguage: String = "",
        originalGistInUiLang: String = "",
        isLastMessageFromSelf: Bool = false
    ) {
        self.intent = intent
        self.confidence = confidence
        self.subtext = subtext
        self.risk = risk
        self.riskReason = riskReason
        self.pacing = pacing
        self.recommendedTones = recommendedTones
        self.track = track
        self.fromCache = fromCache
        self.riskLabel = riskLabel
        self.cautionBanner = cautionBanner
        self.optionalNoReplyHint = optionalNoReplyHint
        self.extractedFacts = extractedFacts
        self.detectedOtherLanguage = detectedOtherLanguage
        self.originalGistInUiLang = originalGistInUiLang
        self.isLastMessageFromSelf = isLastMessageFromSelf
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.intent = try c.decodeIfPresent(String.self, forKey: .intent) ?? "自然沟通"
        self.confidence = try c.decodeIfPresent(Float.self, forKey: .confidence) ?? 0.7
        self.subtext = try c.decodeIfPresent(String.self, forKey: .subtext) ?? ""
        self.risk = try c.decodeIfPresent(Int.self, forKey: .risk) ?? 2
        self.riskReason = try c.decodeIfPresent(String.self, forKey: .riskReason) ?? ""
        self.pacing = try c.decodeIfPresent(String.self, forKey: .pacing) ?? "平缓接话"
        self.recommendedTones = try c.decodeIfPresent([String].self, forKey: .recommendedTones) ?? []
        self.track = try c.decodeIfPresent(String.self, forKey: .track) ?? JudgeTrack.trackALLM.label
        self.fromCache = try c.decodeIfPresent(Bool.self, forKey: .fromCache) ?? false
        self.riskLabel = try c.decodeIfPresent(String.self, forKey: .riskLabel) ?? "翻车风险"
        self.cautionBanner = try c.decodeIfPresent(String.self, forKey: .cautionBanner)
        self.optionalNoReplyHint = try c.decodeIfPresent(String.self, forKey: .optionalNoReplyHint)
        self.extractedFacts = try c.decodeIfPresent([String].self, forKey: .extractedFacts) ?? []
        self.detectedOtherLanguage = try c.decodeIfPresent(String.self, forKey: .detectedOtherLanguage) ?? ""
        self.originalGistInUiLang = try c.decodeIfPresent(String.self, forKey: .originalGistInUiLang) ?? ""
        self.isLastMessageFromSelf = try c.decodeIfPresent(Bool.self, forKey: .isLastMessageFromSelf) ?? false
    }

    public var intentCategory: IntentCategory {
        IntentCategory.fromLabel(intent)
    }

    public var pacingAdvice: PacingAdvice {
        PacingAdvice.fromLabel(pacing)
    }

    public var riskLevelLabel: String {
        if risk >= 7 { return "高风险" }
        if risk >= 4 { return "需留意" }
        return "较稳妥"
    }
}

public struct ReplyCandidate: Codable, Equatable, Sendable {
    public var text: String
    public var fitScore: Int
    public var angle: String
    public var segments: [String]
    public var backTranslation: String

    public init(
        text: String,
        fitScore: Int = 85,
        angle: String = "",
        segments: [String] = [],
        backTranslation: String = ""
    ) {
        self.text = text
        self.fitScore = fitScore
        self.angle = angle
        self.segments = segments
        self.backTranslation = backTranslation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.fitScore = try c.decodeIfPresent(Int.self, forKey: .fitScore) ?? 85
        self.angle = try c.decodeIfPresent(String.self, forKey: .angle) ?? ""
        self.segments = try c.decodeIfPresent([String].self, forKey: .segments) ?? []
        self.backTranslation = try c.decodeIfPresent(String.self, forKey: .backTranslation) ?? ""
    }
}

public struct PipelineResponse: Equatable, Sendable {
    public var mode: AssistMode
    public var contextSummary: String
    public var judge: JudgeResult
    public var activeTone: String
    public var candidates: [ReplyCandidate]
    public var visionTranscript: String?
    public var scenarioPackId: String
    public var fallbackUsedNotice: String?

    public init(
        mode: AssistMode,
        contextSummary: String,
        judge: JudgeResult,
        activeTone: String,
        candidates: [ReplyCandidate],
        visionTranscript: String? = nil,
        scenarioPackId: String = "friends",
        fallbackUsedNotice: String? = nil
    ) {
        self.mode = mode
        self.contextSummary = contextSummary
        self.judge = judge
        self.activeTone = activeTone
        self.candidates = candidates
        self.visionTranscript = visionTranscript
        self.scenarioPackId = scenarioPackId
        self.fallbackUsedNotice = fallbackUsedNotice
    }
}

// MARK: - Profile & Config Models

public struct SelfProfile: Codable, Equatable, Sendable {
    public var displayName: String
    public var facts: String
    public var styleAndTaboos: String
    public var strictNoFabrication: Bool

    public init(
        facts: String = "",
        styleAndTaboos: String = "",
        strictNoFabrication: Bool = true,
        displayName: String = ""
    ) {
        self.displayName = displayName
        self.facts = facts
        self.styleAndTaboos = styleAndTaboos
        self.strictNoFabrication = strictNoFabrication
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        self.facts = try c.decodeIfPresent(String.self, forKey: .facts) ?? ""
        self.styleAndTaboos = try c.decodeIfPresent(String.self, forKey: .styleAndTaboos) ?? ""
        self.strictNoFabrication = try c.decodeIfPresent(Bool.self, forKey: .strictNoFabrication) ?? true
    }

    public func fingerprint() -> String {
        "\(displayName.trimmingCharacters(in: .whitespacesAndNewlines))|\(facts.trimmingCharacters(in: .whitespacesAndNewlines))|\(styleAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines))|\(strictNoFabrication)"
    }

    public func hasDisplayName() -> Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func hasFacts() -> Bool {
        !facts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func hasStyleOrTaboos() -> Bool {
        !styleAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct PersonaProfile: Codable, Equatable, Identifiable, Sendable {
    public static let genericId = "__generic__"

    public static let generic = PersonaProfile(
        id: genericId,
        name: "通用（不绑对象）",
        relationshipStage: "通用/未指定具体对象",
        preferencesAndTaboos: "保持基本礼貌与分寸，避免过度假设双方熟稔度",
        myPositioning: "真诚自然、克制得体",
        scenarioId: ""
    )

    public var id: String
    public var name: String
    public var relationshipStage: String
    public var preferencesAndTaboos: String
    public var myPositioning: String
    public var scenarioId: String
    public var extraFields: [String: String]

    public init(
        id: String,
        name: String,
        relationshipStage: String,
        preferencesAndTaboos: String,
        myPositioning: String,
        scenarioId: String = "friends",
        extraFields: [String: String] = [:]
    ) {
        self.id = id
        self.name = name
        self.relationshipStage = relationshipStage
        self.preferencesAndTaboos = preferencesAndTaboos
        self.myPositioning = myPositioning
        self.scenarioId = scenarioId
        self.extraFields = extraFields
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.relationshipStage = try c.decodeIfPresent(String.self, forKey: .relationshipStage) ?? ""
        self.preferencesAndTaboos = try c.decodeIfPresent(String.self, forKey: .preferencesAndTaboos) ?? ""
        self.myPositioning = try c.decodeIfPresent(String.self, forKey: .myPositioning) ?? ""
        self.scenarioId = try c.decodeIfPresent(String.self, forKey: .scenarioId) ?? "friends"
        self.extraFields = try c.decodeIfPresent([String: String].self, forKey: .extraFields) ?? [:]
    }

    public var isGeneric: Bool {
        id == Self.genericId
    }

    public func fingerprint() -> String {
        let extras = extraFields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
        return "\(id)|\(name)|\(relationshipStage)|\(preferencesAndTaboos)|\(myPositioning)|\(scenarioId)|\(extras)"
    }

    public static func defaults() -> [PersonaProfile] {
        [
            PersonaProfile(
                id: "default_friend",
                name: "默认朋友",
                relationshipStage: "熟人/日常朋友",
                preferencesAndTaboos: "喜欢轻松直接的交流，反感客套官话和过度说教",
                myPositioning: "真诚松弛、有分寸感的朋友",
                scenarioId: "friends"
            ),
            PersonaProfile(
                id: "crush_linwan",
                name: "林晚（好感期）",
                relationshipStage: "刚熟悉、有轻度好感，还在彼此观察",
                preferencesAndTaboos: "看重细节与情绪共鸣；雷区是查户口式追问、油腻土味情话和催回消息",
                myPositioning: "克制有趣、有自己生活节奏、不卑不亢",
                scenarioId: "dating"
            ),
            PersonaProfile(
                id: "work_partner",
                name: "重要同事/客户",
                relationshipStage: "职场协作伙伴",
                preferencesAndTaboos: "注重清晰靠谱、尊重边界；雷区是推卸责任和情绪化表达",
                myPositioning: "专业干练、沟通简洁有弹性",
                scenarioId: "workplace"
            )
        ]
    }
}

public struct AiConfig: Codable, Equatable, Sendable {
    public static let defaultSiliconFlowBaseUrl = "https://api.siliconflow.cn/v1"
    public static let defaultTextModel = "deepseek-ai/DeepSeek-V4.1-Flash"
    public static let defaultFallbackTextModel = "Qwen/Qwen3-30B-A3B-Instruct-2507"
    public static let defaultVisionModel = "Qwen/Qwen3-VL-30B-A3B-Instruct"
    public static let defaultAsrModel = "FunAudioLLM/SenseVoiceSmall"
    public static let altAsrModelQwen3 = "Qwen/Qwen3-ASR-1.7B"

    public static let minKeyboardHeightPercent = 32
    public static let defaultKeyboardHeightPercent = 46
    public static let maxKeyboardHeightPercent = 62
    public static let compactKeyboardHeightPercent = 38
    public static let spaciousKeyboardHeightPercent = 56
    public static let defaultVoiceIdleTimeoutSeconds = 60
    public static let supportedVoiceIdleTimeouts = [30, 60, 180]

    public var baseUrl: String
    public var textModel: String
    public var fallbackTextModel: String
    public var visionModel: String
    public var asrModel: String
    public var voiceEngineType: VoiceEngineType
    public var localAsrModelType: LocalAsrModelType
    public var voiceAutoCleanFillers: Bool
    public var voiceHotwordsAndReplacements: String
    public var enableBackgroundVoiceKeepAlive: Bool
    public var voiceIdleTimeoutSeconds: Int
    public var disableThinking: Bool
    public var enableJevTrackB: Bool
    public var jevBaseUrl: String
    public var jevModel: String
    public var replyLanguage: ReplyLanguage
    public var screenshotEngineMode: ScreenshotEngineMode
    public var oneTapCapturePreference: OneTapCapturePreference
    public var keyboardHeightPercent: Int
    public var themeMode: ThemeMode
    public var colorPalette: ColorPalette
    public var appLanguage: AppLanguage
    public var updateMirrorPrefix: String

    public init(
        baseUrl: String = AiConfig.defaultSiliconFlowBaseUrl,
        textModel: String = AiConfig.defaultTextModel,
        fallbackTextModel: String = AiConfig.defaultFallbackTextModel,
        visionModel: String = AiConfig.defaultVisionModel,
        asrModel: String = AiConfig.defaultAsrModel,
        voiceEngineType: VoiceEngineType = .cloudASR,
        localAsrModelType: LocalAsrModelType = .senseVoiceMulti,
        voiceAutoCleanFillers: Bool = true,
        voiceHotwordsAndReplacements: String = "",
        enableBackgroundVoiceKeepAlive: Bool = true,
        voiceIdleTimeoutSeconds: Int = AiConfig.defaultVoiceIdleTimeoutSeconds,
        disableThinking: Bool = true,
        enableJevTrackB: Bool = false,
        jevBaseUrl: String = "",
        jevModel: String = "systemone",
        replyLanguage: ReplyLanguage = .auto,
        screenshotEngineMode: ScreenshotEngineMode = .offlineOcrFirst,
        oneTapCapturePreference: OneTapCapturePreference = .followSystem,
        keyboardHeightPercent: Int = AiConfig.defaultKeyboardHeightPercent,
        themeMode: ThemeMode = .system,
        colorPalette: ColorPalette = .dynamic,
        appLanguage: AppLanguage = .zhCN,
        updateMirrorPrefix: String = ""
    ) {
        self.baseUrl = baseUrl
        self.textModel = textModel
        self.fallbackTextModel = fallbackTextModel
        self.visionModel = visionModel
        self.asrModel = asrModel
        self.voiceEngineType = voiceEngineType
        self.localAsrModelType = localAsrModelType
        self.voiceAutoCleanFillers = voiceAutoCleanFillers
        self.voiceHotwordsAndReplacements = voiceHotwordsAndReplacements
        self.enableBackgroundVoiceKeepAlive = enableBackgroundVoiceKeepAlive
        self.voiceIdleTimeoutSeconds = voiceIdleTimeoutSeconds
        self.disableThinking = disableThinking
        self.enableJevTrackB = enableJevTrackB
        self.jevBaseUrl = jevBaseUrl
        self.jevModel = jevModel
        self.replyLanguage = replyLanguage
        self.screenshotEngineMode = screenshotEngineMode
        self.oneTapCapturePreference = oneTapCapturePreference
        self.keyboardHeightPercent = keyboardHeightPercent
        self.themeMode = themeMode
        self.colorPalette = colorPalette
        self.appLanguage = appLanguage
        self.updateMirrorPrefix = updateMirrorPrefix
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.baseUrl = try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? Self.defaultSiliconFlowBaseUrl
        self.textModel = try c.decodeIfPresent(String.self, forKey: .textModel) ?? Self.defaultTextModel
        self.fallbackTextModel = try c.decodeIfPresent(String.self, forKey: .fallbackTextModel) ?? ""
        self.visionModel = try c.decodeIfPresent(String.self, forKey: .visionModel) ?? Self.defaultVisionModel
        self.asrModel = try c.decodeIfPresent(String.self, forKey: .asrModel) ?? Self.defaultAsrModel
        self.voiceEngineType = try c.decodeIfPresent(VoiceEngineType.self, forKey: .voiceEngineType) ?? .cloudASR
        self.localAsrModelType = try c.decodeIfPresent(LocalAsrModelType.self, forKey: .localAsrModelType) ?? .senseVoiceMulti
        self.voiceAutoCleanFillers = try c.decodeIfPresent(Bool.self, forKey: .voiceAutoCleanFillers) ?? true
        self.voiceHotwordsAndReplacements = try c.decodeIfPresent(String.self, forKey: .voiceHotwordsAndReplacements) ?? ""
        self.enableBackgroundVoiceKeepAlive = try c.decodeIfPresent(Bool.self, forKey: .enableBackgroundVoiceKeepAlive) ?? true
        self.voiceIdleTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .voiceIdleTimeoutSeconds) ?? Self.defaultVoiceIdleTimeoutSeconds
        self.disableThinking = try c.decodeIfPresent(Bool.self, forKey: .disableThinking) ?? true
        self.enableJevTrackB = try c.decodeIfPresent(Bool.self, forKey: .enableJevTrackB) ?? false
        self.jevBaseUrl = try c.decodeIfPresent(String.self, forKey: .jevBaseUrl) ?? ""
        self.jevModel = try c.decodeIfPresent(String.self, forKey: .jevModel) ?? "systemone"
        self.replyLanguage = try c.decodeIfPresent(ReplyLanguage.self, forKey: .replyLanguage) ?? .auto
        self.screenshotEngineMode = try c.decodeIfPresent(ScreenshotEngineMode.self, forKey: .screenshotEngineMode) ?? .offlineOcrFirst
        self.oneTapCapturePreference = try c.decodeIfPresent(OneTapCapturePreference.self, forKey: .oneTapCapturePreference) ?? .followSystem
        self.keyboardHeightPercent = try c.decodeIfPresent(Int.self, forKey: .keyboardHeightPercent) ?? Self.defaultKeyboardHeightPercent
        self.themeMode = try c.decodeIfPresent(ThemeMode.self, forKey: .themeMode) ?? .system
        self.colorPalette = try c.decodeIfPresent(ColorPalette.self, forKey: .colorPalette) ?? .dynamic
        self.appLanguage = try c.decodeIfPresent(AppLanguage.self, forKey: .appLanguage) ?? .zhCN
        self.updateMirrorPrefix = try c.decodeIfPresent(String.self, forKey: .updateMirrorPrefix) ?? ""
    }

    public static func clampKeyboardHeightPercent(_ percent: Int) -> Int {
        min(max(percent, minKeyboardHeightPercent), maxKeyboardHeightPercent)
    }

    public func normalizedKeyboardHeightPercent() -> Int {
        Self.clampKeyboardHeightPercent(keyboardHeightPercent)
    }

    public func normalizedVoiceIdleTimeoutSeconds() -> Int {
        if Self.supportedVoiceIdleTimeouts.contains(voiceIdleTimeoutSeconds) {
            return voiceIdleTimeoutSeconds
        }
        return min(max(voiceIdleTimeoutSeconds, 30), 180)
    }

    public func withNormalizedKeyboardHeight() -> AiConfig {
        var copy = self
        copy.keyboardHeightPercent = normalizedKeyboardHeightPercent()
        return copy
    }
}
