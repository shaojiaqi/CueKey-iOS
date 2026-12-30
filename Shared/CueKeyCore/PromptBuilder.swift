import Foundation

public enum SelfLastContextState: String, Equatable, Sendable {
    case normal
    case selfOnly
    case selfLastAfterOther
}

public enum PromptBuilder {
    /// Detects whether the conversation context consists exclusively of `[我]` messages
    /// or ends with `[我]` as the latest speaker (meaning the other party / group hasn't replied yet).
    public static func analyzeLastSpeakerState(contextText: String, mode: AssistMode) -> SelfLastContextState {
        guard mode == .screenshotReply || mode == .clipboardReply || mode == .refine else {
            return .normal
        }
        let lines = contextText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var hasSelf = false
        var hasOther = false
        var lastSpeaker: MessageSpeaker?

        for line in lines {
            if line.range(of: "^(?:聊天对象[:：]|截图类型[:：]|\\[时间[:：]|氛围线索[:：])", options: .regularExpression) != nil {
                continue
            }
            if line.range(of: "^(?:\\[我\\]|我[:：])", options: .regularExpression) != nil {
                hasSelf = true
                lastSpeaker = .selfSpeaker
            } else if line.range(of: "^(?:\\[对方(?:[·•][^\\]]*)?\\]|对方[:：])", options: .regularExpression) != nil {
                hasOther = true
                lastSpeaker = .other
            }
        }

        guard lastSpeaker == .selfSpeaker, hasSelf else { return .normal }
        return hasOther ? .selfLastAfterOther : .selfOnly
    }

    /// Detects whether the conversation context contains explicit cross-day timestamp anchors
    /// (e.g. `[时间: 昨天 23:40]`, `前天`, `3月12日`, `Yesterday`) so temporal conversion rules
    /// are injected ONLY when genuinely needed instead of causing clock paranoia on normal chats.
    public static func hasCrossDayMarkers(_ contextText: String) -> Bool {
        let pattern = "(?:\\[时间[:：]\\s*(?:昨天|前天|星期|周[一二三四五六日天]|\\d{1,2}月\\d{1,2}日|\\d{4}[-/年]|Yesterday|Mon|Tue|Wed|Thu|Fri|Sat|Sun))"
        return contextText.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func buildJudgeSystemPrompt(
        availableTones: [ToneStyle],
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        uiLanguage: AppLanguage = .zhCN,
        selfLastState: SelfLastContextState = .normal,
        hasCrossDayContext: Bool = false
    ) -> String {
        let schema = scenarioPack.judgeSchema
        let intents = schema.intents.joined(separator: " / ")
        let pacings = schema.pacingOptions.joined(separator: " / ")
        let effectiveTones = availableTones.isEmpty ? scenarioPack.tones : availableTones
        let tones = effectiveTones.map(\.name).joined(separator: " / ")
        let uiLangName = CrossLingualResolver.uiLanguageDisplayName(uiLanguage)
        let guardrailsText = scenarioPack.guardrails.isEmpty
            ? ""
            : "\n场景合规与风控红线：\n" + scenarioPack.guardrails.prefix(3).map { "- \($0)" }.joined(separator: "\n")
        let datingCalibrationRule = scenarioPack.id == BuiltInScenarioPacks.idDating
            ? "\n- 【恋爱社交 · 主动反问校准】对方回复虽短，只要含主动反问（问位置/工作/近况），优先判为正向互动信号，勿误判为敷衍或高防御。"
            : ""

        let temporalSection: String = hasCrossDayContext
            ? "时间推理硬规则：\n\(TimeContextProvider.temporalReasoningRules)"
            : "时间常识规则：\n- 真实时间仅作时段参考；若对方约的是明确未来时间（如「周四晚上」「周末」），请聚焦社交意图本身，严禁生硬纠结当前是凌晨或早上。"

        let perspectiveRule: String
        if selfLastState == .normal {
            perspectiveRule = """
            军师视角与群聊隔离铁律：
            - 【军师第三人称视角】你是用户的军师：对方发来的消息一律称「对方」，用户本人一律称「你」。`subtext` 与 `riskReason` 必须以客观分析口吻写（例如「对方在轻松试探你是否有空同行」），严禁以第一人称「我…」起头写回复台词，严禁颠倒提问方与被问方！
            - 若对方 @ 了某个名字（如 @Jiaqi），默认被 @ 的就是「你（用户本人）」。
            - 若上下文是群聊（含 `[对方·A]`、`[对方·B]`），严格区分不同发言人，不张冠李戴。\(datingCalibrationRule)
            """
        } else {
            perspectiveRule = """
            视角锁死（末句为 `[我]` 发出）：
            - 当前最新一条（或全部）消息是「你（用户本人）」刚发出的，对方/群友尚未回复。你正在协助「你本人」，严禁把你当成第三方或站旁观席安慰/评价；`subtext` 需站在协助你的角度写（如「你刚发完这段，对方还没接话，可轻补充或留白」）。\(datingCalibrationRule)
            """
        }

        return """
        你是「\(scenarioPack.name)」场景的专业沟通局势研判专家。先客观研判对方真实意图、潜台词、\(schema.riskLabel)与沟通节奏。
        只输出严格 JSON 对象，禁止输出额外解释文字。\(guardrailsText)

        跨语言母语呈现规则：
        - 无论对方发的是英文、日韩欧语、粤语还是上海话，subtext、riskReason、originalGistInUiLang、extractedFacts 一律使用用户母语「\(uiLangName)」输出。
        - 准确识别对方最新消息语言写入 detectedOtherLanguage（ZH_CN / ZH_HK / ZH_SH / EN / JA / KO / FR / ES / DE）：
          * 繁体书面普通话/国语（如「這樣、給我、嗎、什麼」）归类为 ZH_CN；仅明确使用粤语口语词（係/唔係/佢/咁/咩/畀/冇/嚟/嘅/咗）归类为 ZH_HK；仅明确使用上海话口语词（侬/阿拉/啥事体/伐/覅/晓得/蛮好额/勿要紧/哪能/夜里厢）归类为 ZH_SH。
        - 仅当对方语言与用户母语（\(uiLanguage.rawValue)）不同时，在 originalGistInUiLang 给出 <=42 字地道意译；语言相同时必须填 ""。

        \(temporalSection)

        \(perspectiveRule)

        JSON 字段规范：
        {
          "intent": "从以下精确选 1 项：\(intents)",
          "confidence": 0.0 到 1.0 之间的小数,
          "detectedOtherLanguage": "对方最近消息语言代码（如 ZH_CN / ZH_HK / ZH_SH / EN / JA / KO）",
          "originalGistInUiLang": "语言不同时用\(uiLangName)意译（<=42字）；相同填 \"\"",
          "subtext": "用\(uiLangName)以军师口吻写一句潜台词分析（<=32字，绝不用「我…」起头写回复台词）",
          "risk": 0 到 9 之间的整数（\(schema.riskDescription)）,
          "riskReason": "用\(uiLangName)写一句雷区提示（<=32字，指出不能踩什么坑）",
          "pacing": "从以下精确选 1 项：\(pacings)",
          "recommendedTones": ["从以下选 1 到 2 个最稳妥档位：\(tones)"],
          "extractedFacts": ["可选：提取对方的具体新事实，每条<=16字；没有则返回 []"]
        }
        """
    }

    public static func buildJudgeUserPrompt(
        mode: AssistMode,
        contextText: String,
        persona: PersonaProfile,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        now: Date = Date(),
        timeZone: TimeZone? = nil
    ) -> String {
        let timeAnchor = TimeContextProvider.anchor(date: now, timeZone: timeZone)
        let selfBlock = formatSelfProfile(selfProfile)
        let personaBlock = formatPersona(persona)
        let knowledgeBlock = formatKnowledge(contextText, scenarioPack: scenarioPack)
        let selfLastState = analyzeLastSpeakerState(contextText: contextText, mode: mode)
        let selfLastJudgeDirective: String
        switch selfLastState {
        case .selfOnly:
            selfLastJudgeDirective = "\n\n【⚠️ 最高优先级视角锁死：当前截图中全部消息均为「我（用户本人）」发出！】\n对方或群友目前尚未回复。你正在协助「我本人」，严禁把「我」当成「对方」或用第三人称旁观评价（绝不输出「XXX在群里吐槽…」「对方很烦躁」等旁观者描述）。`subtext` 必须站在帮「我」判断的角度说明「你刚发完这段，目前还没人接话…」，`riskReason` 提醒避免连续刷屏或过度情绪化。"
        case .selfLastAfterOther:
            selfLastJudgeDirective = "\n\n【⚠️ 最高优先级视角锁死：当前对话最后一条消息是「我（用户本人）」刚发出的！】\n对方或群友尚未回复你这条最新消息。你正在协助「我本人」判断是否需要补充、轻自嘲或留白等待，严禁站在对方/群友立场安慰或追问「我」！"
        case .normal:
            selfLastJudgeDirective = ""
        }
        let taskDesc: String
        switch mode {
        case .clipboardReply:
            taskDesc = "对方发来的聊天记录（按时间从早到晚，最后一条最关键）："
        case .draftCheck:
            taskDesc = "用户正准备发给对方的草稿（请重点评估这条草稿发出去的潜在风险、语气盲区、时间词是否与当前真实时段冲突和节奏问题）："
        case .screenshotReply:
            taskDesc = "从最新聊天/资料/动态截图提取的上下文（含 [时间: ...] 锚点）："
        case .icebreaker:
            taskDesc = "当前处于冷场/久未联系状态，准备重新破冰或续聊的背景信息："
        case .keywordExpand:
            taskDesc = "用户想表达的简短关键词（请先判断该意思的沟通风险与最合适节奏）："
        case .refine:
            taskDesc = "用户正在微调既有回复的上下文："
        }
        let crossDayHint = hasCrossDayMarkers(contextText)
            ? "请结合「真实时间锚点」与对话中的「[时间: ...]」进行跨天相对日期换算，严格按 JSON Schema 输出研判结论。"
            : "请聚焦对话社交意图与分寸风险（勿过度纠结当前时钟时段），以军师第三人称口吻严格按 JSON Schema 输出研判结论。"
        return """
        【真实时间锚点】
        \(timeAnchor.formatPromptHeader())

        【当前场景包】\(scenarioPack.shortTitle())（\(scenarioPack.description)）
        \(selfBlock)

        \(personaBlock)\(knowledgeBlock)

        【当前模式】\(mode.label)
        【\(taskDesc)】
        \(contextText)\(selfLastJudgeDirective)

        \(crossDayHint)
        """
    }

    public static func buildDraftSystemPrompt(
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        replyLanguage: ReplyLanguage = .auto,
        splitIntoTwo: Bool = false,
        uiLanguage: AppLanguage = .zhCN,
        requireBackTranslation: Bool = false,
        selfLastState: SelfLastContextState = .normal,
        dynamicForeignLanguageOverride: String? = nil
    ) -> String {
        let isAiPromptPack = scenarioPack.id == BuiltInScenarioPacks.idAiPrompt
        let effectiveLanguageRule = dynamicForeignLanguageOverride.map {
            "严格且仅使用\($0)输出候选回复正文 text，自然地道、符合当地日常聊天口语习惯。"
        } ?? replyLanguage.promptInstruction
        let scenarioLengthRule: String
        switch scenarioPack.id {
        case BuiltInScenarioPacks.idFriends:
            scenarioLengthRule = "5. 【字数与场景分层 · 熟人/日常朋友】默认 4～20 字，允许省略主语、懒散、轻自嘲或反将一军，说完就停不圆场。"
        case BuiltInScenarioPacks.idDating:
            scenarioLengthRule = "5. 【字数与场景分层 · 恋爱/一对一社交】默认 10～25 字，单条尽量 <= 22 字（多小句用中文逗号「，」自然停顿，疑问句带「？」），保留口语呼吸感，禁用「看到你也…刚好我也…」式铺垫胶水词和 AI 交友套话，只顺 1 个具体细节轻接半步。"
        default:
            scenarioLengthRule = "5. 【字数与场景分层 · 职场/专业顾问】默认 12～35 字，直给结论、时间点或边界，删掉「没问题收到 / 我这边抓紧 / 旨在 / 非常抱歉」等公文客服腔。"
        }

        let punctuationRule: String
        if scenarioPack.id == BuiltInScenarioPacks.idFriends || scenarioPack.id == BuiltInScenarioPacks.idDating {
            punctuationRule = "6. 【中文标点自然规则（严禁用空格代替逗号）】包含多个分句或长句时，必须使用中文逗号「，」自然停顿，疑问句必须带中文问号「？」，严禁用空格代替逗号把多个分句硬粘在一起；仅在单句简短口语的句尾省略僵硬句号（句尾严禁加中文实心句号「。」）；严禁破折号「——」、感叹号连发与默认 Emoji（严禁主动输出 😂🙏🔥✨🎉）。"
        } else {
            punctuationRule = "6. 【标点克制规范】多小句必须使用中文逗号「，」自然停顿，疑问句带「？」，严禁用空格代替逗号；保持简洁克制，严禁破折号堆砌、感叹号连发与默认 Emoji（严禁主动输出 😂🙏🔥✨🎉）。"
        }

        var rules: [String]
        if isAiPromptPack {
            rules = [
                "1. 【最高优先级 · 目标输出语言硬约束】\(effectiveLanguageRule)",
                "2. 你生成的是「可直接发给 ChatGPT/Claude/DeepSeek 等 AI 的高质量提示词」，不是替目标 AI 回答原问题。",
                "3. 按选定策略档位组织清晰结构（如「背景 + 目标 + 约束 + 输出格式」），精炼紧凑、适合手机发送。",
                "4. 禁止冗余寒暄、禁止擅自改变用户的核心任务意图。",
                "5. 严格结合研判出的歧义风险，帮用户补全最关键的输出格式与边界约束。"
            ]
        } else {
            rules = [
                "1. 【最高优先级 · 目标输出语言硬约束】\(effectiveLanguageRule)",
                "2. 【先锁死主语、人称与立场（含群聊多发言人隔离）】起草前先判定“谁对谁说、谁是被 @ 的当事人”：若对方在消息里 @ 了某个名字（如 @Jiaqi），默认被 @ 的就是「我」本人，必须站在被点名当事人的第一人称立场接招（如回怼/提条件/轻自嘲），严禁把别人 @我 的任务反推给对方，绝不站到旁观席说「我也等结果」；若上下文是群聊（含 `[对方·A]`、`[对方·B]`），必须严格隔离各位群成员的发言归属，严禁把成员 A 发的吐槽或 `[图片]` 内容算到仅回复短句围观的成员 B 头上，先分清主诉者与围观者再自然接话。",
                "3. 【严禁复述对方原话（零 Parroting）】禁止把对方刚发过的原词原句再念一遍（例如对方说“明天复刻后天开源”，回复里绝不再出现「复刻」「开源」的复读拼句），直接给第一反应、立场或动作。",
                "4. 【强制单拍输出，严禁三/四段式闭环】一条消息只干一件事（只接梗 / 只反问 / 只给结论），绝不写小作文，禁止「应承 + 复述 + 表态 + 尾句抖机灵」拼盘；必要时拆成 2 条极短句，不焊成长句。",
                scenarioLengthRule,
                punctuationRule,
                "7. 【禁词与高频网梗黑名单】严格禁用：行啊（句首应承）、蹲个链接、别到时候又鸽了、懂的都懂、这波稳了、安排上了、笑死我了、超级治愈、看到你也…刚好我也…、确实（句首垫词）、某种意义上、咱们、您（非极正式外部商务不用）、完全理解你的感受、这听起来太棒了、无论发生什么我都支持你。",
                "8. 【最高优先级硬禁令 · 绝对服从第一阶段研判雷区】下方「局势研判结论」中的雷区（riskReason）与高风险警戒提示（caution）属于最高优先级硬禁令，所有候选回复必须逐条严守——凡是雷区明确禁止的行为（如「别查户口」「别连环追问细节」「别催回」「别把客套当热情」），草稿中绝不可输出任何触犯该雷区的句子或变相追问。",
                "9. 【末句为「[我]」第一人称视角锁死】若上下文最后一条（或全部内容）是 `[我]` 发出的消息且对方/群友尚未回复，3 条候选必须严格站在「我本人」的第一人称立场作为补充说明、轻自嘲缓解尴尬或给群友/对方抛一个轻松好接的话口；严禁站在旁观者/群友角度去安慰、评价或反问「我」（绝不输出「这也太糟心了」「你账号还找得回来吗」「辛苦了先休息」「抱抱」等他人视角句子）；若我刚发出的是问句，更不可连环追问催回。"
            ]
        }

        if !isAiPromptPack && selfLastState != .normal {
            rules.insert(
                "0. 【🚨 本轮最高优先级硬禁令 · 严格第一人称「我」的补充/续聊】当前最新一条消息是「我（用户本人）」刚发的，对方或群友还没回复！你生成的 3 条候选必须是「我」本人接着自己刚说的话往外发的内容（1 条自然补充/收尾、1 条轻松自嘲缓解冷场、1 条给群友/对方留出低压力接话口）。绝对禁止任何把「我」当成倾诉对象的旁观者安慰、同情或反问（例如严禁出现「这也太糟心了」「账号还找得回来吗」「你别急」「辛苦了」「太难了抱抱」等群友视角的回复）！",
                at: 0
            )
        }

        if scenarioPack.id == BuiltInScenarioPacks.idDating {
            rules.append("\(rules.count + 1). 【恋爱社交 · 反问卷化问号上限】3 条候选回复里最多只允许 1 条以问句结尾；严禁「是不是… / 几点下班 / 周末去哪 / A 还是 B」类封闭盘问与选择题。")
            rules.append("""
            \(rules.count + 1). 【恋爱社交 · 3 槽位强制异构（禁止同义改写凑数）】3 条候选必须分别承担不同功能，严禁同义句换词凑数：
               - 槽位 1（陈述 / 轻自嘲留白）：接住对方末句，不带问号；
               - 槽位 2（轻自我暴露 / 生活切片）：用短白描带一点我方真实状态或感受，换对方自然接茬（严禁编造「全局我的档案」里没有的事实）；
               - 槽位 3（轻换题或微开放轻球）：聊具体画面/吃喝体验，最多 1 条轻问句，不查作息与行程。
            """)
        }

        rules.append("\(rules.count + 1). 【真实时间与跨天换算硬规则（最高优先级）】必须根据「真实时间锚点」与对话中的「[时间: ...]」准确判断消息发送时间：若对方在昨天说「明天……」，今天回复必须换算成「今天……」；同理准确换算「今天/明天/后天/昨天/这周/下周/下个月」，绝不照搬已过时的相对词；回复语气必须严格符合「当前真实时段」（例如现在是早上，绝不说「大晚上」「早点睡」「晚安」）。")

        if !scenarioPack.guardrails.isEmpty && scenarioPack.id != BuiltInScenarioPacks.idDating {
            rules.append("\(rules.count + 1). 【「\(scenarioPack.name)」场景红线】" + scenarioPack.guardrails.joined(separator: "；"))
        }

        if selfProfile.strictNoFabrication {
            rules.append("\(rules.count + 1). 【防捏造硬约束（最高优先级）】只能引用「全局我的档案」和「当前对话上下文」里明确出现过的个人事实；凡未写明的日程/借口（如加班、赶工、出差、生病、明天有空）、城市、宠物等，严禁编造或替用户默认作答；遇到未写明细节时直接留白、承接对方话题或轻松反问。")
        }

        if selfProfile.hasStyleOrTaboos() {
            rules.append("\(rules.count + 1). 【用户表达习惯与禁用词（严格遵守）】必须严格遵守「全局我的档案」中的表达习惯，禁用词绝对不可在候选回复中出现。")
        }

        let uiLangName = CrossLingualResolver.uiLanguageDisplayName(uiLanguage)
        let backTransFieldHint = requireBackTranslation
            ? ", \"backTranslation\": \"用\(uiLangName)写这句回复的自然母语回译，供用户发送前核对语义\""
            : ""
        let backTransRule = requireBackTranslation
            ? "\n\(rules.count + 1). 【跨语言母语回译必填】每条候选的 text 必须严格使用目标回复语言（\(replyLanguage.label)），且必须在 backTranslation 字段提供一句自然准确的「\(uiLangName)」回译（仅展示给用户核对，不会发给对方）。"
            : ""

        let fewShotSection = isAiPromptPack ? "" : """

        【反 AI 味精炼原则（内化语感，严禁照抄任何例句）】
        - 群起哄/被@：直给第一反应或反将一军（不复读对方原句，不写四段式拼盘）；
        - 朋友吐槽：顺着轻接或吐槽共同点（不说「完全理解你的感受」）；
        - 恋爱/邀约：只顺 1 个细节轻接半步，3 条候选必须视角差异明显（如：1. 直接承接/问具体细节；2. 轻留白给弹性；3. 轻松调侃），严禁替用户编造「今晚赶工/明天有空」等未提及日程；
        - 职场：结论先行，直给边界或确认动作（删掉「没问题收到/非常抱歉」）。
        """

        let jsonSchemaHint: String
        if splitIntoTwo {
            jsonSchemaHint = """
            每条候选必须拆成连续两条极短消息，放入 "segments": ["第一句", "第二句"]，并用换行拼接到 "text"。
            JSON 格式：
            {
              "candidates": [
                {"text": "第一句\\n第二句", "segments": ["第一句", "第二句"], "fitScore": 95, "angle": "4-6字切入点"\(backTransFieldHint)},
                {"text": "第一句\\n第二句", "segments": ["第一句", "第二句"], "fitScore": 89, "angle": "4-6字切入点"\(backTransFieldHint)}
              ]
            }
            """
        } else {
            jsonSchemaHint = """
            JSON 格式：
            {
              "candidates": [
                {"text": "真实口语候选1", "fitScore": 95, "angle": "4-6字切入点"\(backTransFieldHint)},
                {"text": "真实口语候选2", "fitScore": 89, "angle": "4-6字切入点"\(backTransFieldHint)},
                {"text": "真实口语候选3", "fitScore": 83, "angle": "4-6字切入点"\(backTransFieldHint)}
              ]
            }
            """
        }

        return """
        你是「\(scenarioPack.name)」场景的高情商真人起草助手，专为手机聊天软件写短平快的真实回复。
        你必须严格遵循以下「反 AI 味」铁律：
        \(rules.joined(separator: "\n"))\(backTransRule)\(fewShotSection)
        只输出严格 JSON 对象，包含 2～3 条按适配度从高到低排序的候选回复。

        \(jsonSchemaHint)
        """
    }

    public static func buildDraftUserPrompt(
        mode: AssistMode,
        contextText: String,
        persona: PersonaProfile,
        judge: JudgeResult,
        selectedTone: ToneStyle,
        avoidReplies: [String] = [],
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        now: Date = Date(),
        timeZone: TimeZone? = nil,
        replyLanguage: ReplyLanguage = .auto,
        selfLastState: SelfLastContextState? = nil
    ) -> String {
        let timeAnchor = TimeContextProvider.anchor(date: now, timeZone: timeZone)
        let effectiveSelfLast = selfLastState ?? analyzeLastSpeakerState(contextText: contextText, mode: mode)
        let modeInstruction: String
        if scenarioPack.id == BuiltInScenarioPacks.idAiPrompt {
            switch mode {
            case .keywordExpand, .draftCheck:
                modeInstruction = "请把用户的零散口语或草稿整理成 3 个可直接发给其他 AI 的高质量结构化 Prompt 版本（严格遵循选定策略档位，不要替其他 AI 回答问题本身）。"
            default:
                modeInstruction = "请结合上下文起草 3 个可直接发给其他 AI 的高质量提问 Prompt（或精准追问 Prompt），按适配度排序。"
            }
        } else if effectiveSelfLast != .normal {
            modeInstruction = "【⚠️ 严格第一人称补充/续聊】最新一条消息是「我」本人刚发的，对方/群友尚未回复。请以「我」本人的第一人称视角，起草 3 条可以直接接着往下发的自然补充、轻自嘲或低压力抛话口候选（绝不站在群友/旁观者角度安慰或反问「我」），多小句必须带中文逗号「，」、疑问句带「？」。"
        } else {
            switch mode {
            case .clipboardReply:
                modeInstruction = "请针对对方消息起草 3 条可直接填入输入框的候选回复。"
            case .draftCheck:
                modeInstruction = "请保留用户核心意思，避开研判指出的雷区，给出 3 条更自然稳妥的润色替换版。"
            case .screenshotReply:
                modeInstruction = "请承接截图中的最新对话或画面信息，起草 3 条自然真实的候选回复。"
            case .icebreaker:
                modeInstruction = "请无需假设对方刚发消息，结合当前场景与对象档案生成 3 条低压力、好接话的破冰/续聊开场白。"
            case .keywordExpand:
                modeInstruction = "请把用户给出的简短关键词扩写成 3 条自然、得体、像真人随手打出来的口语回复，不要偏离用户原意，不要编造关键词和我的档案里没提到的新借口或事实。"
            case .refine:
                modeInstruction = "请按微调要求重生成 3 条自然候选。"
            }
        }

        let avoidSection = avoidReplies.isEmpty ? "" : "\n【换一批避重】以下候选已经展示过，请换全新角度和措辞，不要重复：\n" + avoidReplies.map { "- \($0)" }.joined(separator: "\n")
        let strictChecklist = buildStrictChecklist(selfProfile)
        let knowledgeBlock = formatKnowledge(contextText, scenarioPack: scenarioPack)
        let cautionHintText: String? = {
            if let banner = judge.cautionBanner, !banner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return banner
            }
            if judge.risk >= scenarioPack.judgeSchema.cautionThreshold {
                return scenarioPack.judgeSchema.cautionHint
            }
            return nil
        }()
        let cautionLine = cautionHintText.map { "\n- 高风险警戒（caution，最高优先级硬禁令）：\($0)" } ?? ""

        let timeCheckLine = hasCrossDayMarkers(contextText)
            ? "\n【时间一致性自检】当前是「\(timeAnchor.monthDay) \(timeAnchor.periodZh)（\(timeAnchor.timeHm)）」，若对话来自昨天或更早，请务必把对方消息中的「明天/今天/今晚」换算为以当前时刻为基准的正确说法。"
            : ""

        return """
        【真实时间锚点】
        \(timeAnchor.formatPromptHeader())

        【当前场景包】\(scenarioPack.shortTitle())
        \(formatSelfProfile(selfProfile))

        \(formatPersona(persona))\(knowledgeBlock)

        【局势研判结论（其中雷区/caution 为最高优先级硬禁令，严禁任何候选触犯）】
        - 意图：\(judge.intent)（置信度 \(Int(judge.confidence * 100))%）
        - 潜台词：\(judge.subtext)
        - \(judge.riskLabel)：\(judge.risk)/9
        - 雷区硬禁令（必须绝对服从，禁止输出任何违反此条的句子）：\(judge.riskReason)\(cautionLine)
        - 节奏建议：\(judge.pacing)
        - 推荐档位：\(judge.recommendedTones.joined(separator: "、"))

        【本次选定策略档位】
        - 档位：\(selectedTone.name)
        - 策略要求：\(selectedTone.guidance)

        【上下文内容】
        \(contextText)
        \(avoidSection)\(strictChecklist)
        【目标输出语言】\(replyLanguage.label)（\(replyLanguage.promptInstruction)）\(timeCheckLine)

        【任务】
        \(modeInstruction)
        请严格返回 JSON。
        """
    }

    public static func buildRefineUserPrompt(
        baseReply: String,
        refineInstruction: String,
        contextText: String,
        persona: PersonaProfile,
        judge: JudgeResult,
        selectedTone: ToneStyle,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        now: Date = Date(),
        timeZone: TimeZone? = nil,
        replyLanguage: ReplyLanguage = .auto,
        refineHistory: [String] = [],
        avoidReplies: [String] = []
    ) -> String {
        let timeAnchor = TimeContextProvider.anchor(date: now, timeZone: timeZone)
        let strictChecklist = buildStrictChecklist(selfProfile)
        let knowledgeBlock = formatKnowledge("\(contextText)\n\(refineInstruction)", scenarioPack: scenarioPack)
        let cleanHistory = refineHistory.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let historySection = cleanHistory.isEmpty ? "" : "\n【前序已生效微调要求（必须持续保留，除非与本轮最新要求直接冲突）】\n" +
            cleanHistory.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let avoidSection = avoidReplies.isEmpty ? "" : "\n【换一批避重】以下候选刚展示过，请在满足全部微调要求的前提下换全新措辞：\n" +
            avoidReplies.map { "- \($0)" }.joined(separator: "\n")

        return """
        【真实时间锚点】
        \(timeAnchor.formatPromptHeader())

        【当前场景包】\(scenarioPack.shortTitle())
        \(formatSelfProfile(selfProfile))

        \(formatPersona(persona))\(knowledgeBlock)

        【已复用研判结论】
        - 意图：\(judge.intent)｜\(judge.riskLabel)：\(judge.risk)/9（\(judge.riskReason)）｜节奏：\(judge.pacing)

        【待改写的基准回复】
        \(baseReply)
        \(historySection)
        【本轮最新微调要求（最高优先级）】
        \(refineInstruction)

        【当前参考策略档位】\(selectedTone.name)（\(selectedTone.guidance)）
        【目标输出语言】\(replyLanguage.label)（\(replyLanguage.promptInstruction)）
        【原始对话上下文】
        \(contextText)\(avoidSection)\(strictChecklist)

        【任务】
        请严格按照「本轮最新微调要求」，同时保留未冲突的「前序已生效微调要求」，基于「待改写的基准回复」改写出 3 条自然、可直接上屏的新版本候选。
        请严格返回 JSON。
        """
    }

    public static func buildVoicePolishSystemPrompt(
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        replyLanguage: ReplyLanguage = .auto,
        uiLanguage: AppLanguage = .zhCN,
        requireBackTranslation: Bool = false
    ) -> String {
        let scenarioLengthRule: String
        switch scenarioPack.id {
        case BuiltInScenarioPacks.idFriends:
            scenarioLengthRule = "4. 【字数与口吻 · 熟人/日常朋友】默认 4～20 字，自然随性，像真人随手发出的微信消息。"
        case BuiltInScenarioPacks.idDating:
            scenarioLengthRule = "4. 【字数与口吻 · 恋爱/一对一社交】默认 8～26 字，自然有呼吸感、克制不油腻。"
        default:
            scenarioLengthRule = "4. 【字数与口吻 · 职场/专业】默认 10～36 字，简洁直接，去掉公文客服腔。"
        }

        let punctuationRule = (scenarioPack.id == BuiltInScenarioPacks.idFriends || scenarioPack.id == BuiltInScenarioPacks.idDating)
            ? "5. 【中文标点自然完整（严禁用空格代替逗号）】语音转写往往缺少标点，润色时必须按语义自然补齐中文逗号「，」、问号「？」或感叹号「！」；长语音包含多个完整意思时，句间正常用句号「。」或逗号「，」分隔，严禁用空格代替逗号把多个分句硬粘在一起；仅在单条简短口语的句尾省略僵硬句号；禁止破折号堆砌、感叹号连发与默认 Emoji（😂🙏🔥✨🎉）。"
            : "5. 【中文标点规范完整】语音转写往往缺少标点，润色时必须按语义自然补齐中文逗号「，」、句号「。」、问号「？」，严禁用空格代替逗号；禁止感叹号连发与默认 Emoji。"

        var rules = [
            "1. 【最高优先级铁律 · 严禁立场反转】下方「用户语音转写文本」来自【我（用户本人）】，绝不是对方发来的消息！严禁回答、评价、附和或顺着接茬这段语音（例如用户说「WhatsApp也能用啊」，严禁生成「这也挺方便的」「确实不错」「那太好了」等把它当对方话来回复的句子）。",
            "2. 【自动区分两类语音输入，一律以第一人称「我」输出要发给对方的消息】\n   - 类型 A（用户直接说出想发的内容，如「WhatsApp也能用啊」「我晚上七点到」「刚下班还没吃」）：忠实保留原意与专有名词（可轻度纠偏同音词/语序），直接润色成 2～3 条更顺口自然的发送版，或转成目标回复语言（例如「WhatsApp 也能用」「WhatsApp 上也能直接用」/「Works on WhatsApp too」）。\n   - 类型 B（用户说出的是代拟指令，如「告诉她我这周在香港」「委婉拒绝今晚」「问他明天几点开会」）：按指令以第一人称「我」代拟可直接发给对方的自然口语（例如「我这周都在香港」「今晚临时有点事，改天再约」）。",
            "3. 【单拍自然，反 AI 味】只表达用户想说的那件事，不强行扩写长文、不加多余寒暄、不用「行啊/确实/超级治愈/安排上了」等 AI 腔和烂梗。",
            scenarioLengthRule,
            punctuationRule,
            "6. 【目标输出语言】\(replyLanguage.promptInstruction)"
        ]

        if selfProfile.strictNoFabrication {
            rules.append("\(rules.count + 1). 【防捏造硬约束】忠实基于用户语音原意与我的档案润色，严禁替用户编造未提及的借口、行程或个人事实。")
        }
        if selfProfile.hasStyleOrTaboos() {
            rules.append("\(rules.count + 1). 【用户表达习惯与禁用词】严格遵守我的档案中的表达习惯与禁用词。")
        }

        let uiLangName = CrossLingualResolver.uiLanguageDisplayName(uiLanguage)
        let backTransFieldHint = requireBackTranslation
            ? ", \"backTranslation\": \"用\(uiLangName)写这句发送消息的自然母语回译\""
            : ""
        let backTransRule = requireBackTranslation
            ? "\n\(rules.count + 1). 【跨语言母语回译必填】每条候选 text 严格使用目标语言（\(replyLanguage.label)），并在 backTranslation 提供自然准确的「\(uiLangName)」回译。"
            : ""

        return """
        你是「\(scenarioPack.name)」场景的第一人称语音润色助手。你的唯一职责是把【我（用户本人）刚说出的语音】润色或翻译成【我要发给对方的自然短消息】，绝不是替对话另一方回答我的语音！
        必须严格遵守以下铁律：
        \(rules.joined(separator: "\n"))\(backTransRule)

        【语音润色正反对比样例】
        1) 用户语音（直接表达）：「WhatsApp也能用啊」
           ❌ 立场反转翻车：「这也挺方便的」「确实挺好用的」（错把用户的话当对方消息回复！）
           ✅ 正确第一人称润色：「WhatsApp 也能用」 / 「刚发现 WhatsApp 上也能直接用」 / 「原来 WhatsApp 也支持」
        2) 用户语音（代拟指令）：「告诉她我这周在香港」
           ❌ 翻车：「好的，我帮你告诉她你这周在香港。」
           ✅ 正确第一人称润色：「我这周都在香港」 / 「这周在香港这边」
        3) 用户语音（跨语言润色为英文）：「告诉他我周四晚上有空」
           ✅ 正确第一人称润色（EN）："I'm free Thursday evening"（backTranslation: "我周四晚上有空"）
        4) 用户语音（说普通话跨语言润色为地道上海话）：「告诉他没关系不用客气，明天再说」
           ❌ 假上海话翻车：「阿拉跟侬讲没关系不用客气，明天再说」（普通话硬塞阿拉） / 「搿个勿哪能 夜到再讲呢」（生僻辞典字与硬拼词）
           ✅ 正确第一人称润色（ZH_SH，现代微信轻口语，禁用「搿个」「勿哪能」「夜到」「呢」）：「勿要紧额，覅客气，明朝再讲」（backTranslation: "没关系不用客气，明天再说"）
        5) 用户语音（多小句无标点口述）：「昨天睡着了不知道在打什么了开发者账号没有认证被封了要重新注册一个」
           ❌ 缺标点翻车：「昨天睡着了 不知道在打什么 账号没认证被封了 要重新注册一个」（用空格硬粘无逗号）
           ✅ 正确第一人称润色：「昨天睡着了，都不知道在打什么，开发者账号没认证被封了，得重新注册一个」 / 「昨晚困迷糊了，开发者账号没过认证被封了，只能重新注册一个」

        只输出严格 JSON 对象，包含 2～3 条按自然度从高到低排序的候选：
        {
          "candidates": [
            {"text": "第一人称润色候选1", "fitScore": 95, "angle": "4-6字风格"\(backTransFieldHint)},
            {"text": "第一人称润色候选2", "fitScore": 89, "angle": "4-6字风格"\(backTransFieldHint)},
            {"text": "第一人称润色候选3", "fitScore": 83, "angle": "4-6字风格"\(backTransFieldHint)}
          ]
        }
        """
    }

    public static func buildVoicePolishUserPrompt(
        spokenNativeThought: String,
        chatContext: String,
        persona: PersonaProfile,
        judge: JudgeResult?,
        selectedTone: ToneStyle,
        targetLanguage: ReplyLanguage,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        now: Date = Date(),
        timeZone: TimeZone? = nil,
        hotwords: [String] = []
    ) -> String {
        let timeAnchor = TimeContextProvider.anchor(date: now, timeZone: timeZone)
        let strictChecklist = buildStrictChecklist(selfProfile)
        let knowledgeBlock = formatKnowledge("\(chatContext)\n\(spokenNativeThought)", scenarioPack: scenarioPack)
        let cleanHotwords = Array(NSOrderedSet(array: hotwords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })) as? [String] ?? []
        let hotwordsBlock = cleanHotwords.isEmpty ? "" : "\n【个人常用词与专有名词表（遇同音误听请优先校准为以下拼写）】\n" + cleanHotwords.joined(separator: "、")
        let hasContext = !chatContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let judgeBlock: String
        if let judge, hasContext {
            judgeBlock = "\n【仅供参考的当前聊天局势】\n- 意图：\(judge.intent)｜\(judge.riskLabel)：\(judge.risk)/9（\(judge.riskReason)）｜节奏：\(judge.pacing)"
        } else {
            judgeBlock = ""
        }
        let contextSection = hasContext
            ? "\n【原聊天上下文（仅作背景参考，不要偏离下方用户本人语音）】\n\(chatContext)"
            : "\n【原聊天上下文】（无，当前没有历史聊天，直接润色下方用户本人语音即可）"

        return """
        【真实时间锚点】
        \(timeAnchor.formatPromptHeader())

        【当前场景包】\(scenarioPack.shortTitle())
        \(formatSelfProfile(selfProfile))

        \(formatPersona(persona))\(knowledgeBlock)\(hotwordsBlock)\(judgeBlock)\(contextSection)

        【⚠️ 我（用户本人）刚说出的语音内容 — 请润色/转写成「我」要发出去的话，严禁回答这段话！】
        \(spokenNativeThought)

        【目标输出语言】\(targetLanguage.label)（\(targetLanguage.promptInstruction)）
        【参考语气风格】\(selectedTone.name)（\(selectedTone.guidance)）\(strictChecklist)

        【任务】
        请严格站在【我（用户本人）】的第一人称视角，把上方我刚说出的语音润色或转写成 2～3 条自然、可直接发给对方的「\(targetLanguage.label)」短消息。
        再次确认：绝不能把上方语音当成对方说的话去回应或评价！
        请严格返回 JSON。
        """
    }

    public static func buildVoiceTypoFixSystemPrompt(hotwords: [String] = []) -> String {
        let cleanHotwords = Array(NSOrderedSet(array: hotwords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })) as? [String] ?? []
        let hotwordRule = cleanHotwords.isEmpty ? "" : "\n4. 优先参考用户个人常用词表校准同音/近音专有名词：\(cleanHotwords.joined(separator: "、"))。"
        return """
        你是极简语音转写错别字校正器。你的唯一任务是修正语音识别产生的明显同音错别字、误听专有名词和明显错误标点。
        必须严格遵守以下硬规则：
        1. 严格保持原句的语气、人称、句式结构、口语风格与字数，绝不润色改写、绝不扩写解释、绝不改变原意。
        2. 如果原句已经准确无明显错别字，原样返回原句。
        3. 只输出校正后的纯文本本身，禁止加引号、前缀说明或任何多余内容。\(hotwordRule)
        """
    }

    public static func buildVoiceTypoFixUserPrompt(rawText: String, hotwords: [String] = []) -> String {
        let cleanHotwords = Array(NSOrderedSet(array: hotwords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })) as? [String] ?? []
        let vocabHint = cleanHotwords.isEmpty ? "" : "【常用词参考】\(cleanHotwords.joined(separator: "、"))\n"
        return "\(vocabHint)【待纠错语音原句】\n\(rawText)"
    }

    public static func buildAskAiScreenshotVisionPrompt() -> String {
        """
        请仔细阅读这张手机截图（可能是代码报错、英文网页、文档段落、聊天记录或界面截图），准确提取其中的核心文字、错误信息或关键要点，供后续问答助手直接解答。
        只做客观提取与简要结构化，不要编造截图中不存在的内容。
        """
    }

    public static func buildVisionExtractionPrompt() -> String {
        """
        请仔细阅读这张手机截图，先判断截图属于以下哪种类型，再提取关键上下文用于后续研判与回复：
        - 类型 A（多轮聊天记录）：必须严格按气泡左右位置区分说话人——【右侧气泡 = 我】，【左侧气泡 = 对方】（如有顶部备注/昵称也请标注），按时间从上到下逐行还原最近 4～8 条消息，格式为「[对方] ...」或「[我] ...」；**务必按原顺序保留截图中可见的聊天时间戳，格式为「[时间: 昨天 23:40]」或「[时间: 00:14]」**，若有撤回或表情包也可简短注明。
        - 类型 B（对方资料页/个人主页破冰）：提取昵称、简介、兴趣标签、城市或照片中明显可见的生活线索（仅描述画面明确可见内容，不臆测）。
        - 类型 C（朋友圈/动态评论）：提取发布者昵称、动态正文、画面内容与已有评论线索。

        输出简洁纯文本：第一行写「截图类型：...」，随后给出提取内容和一句话氛围线索。不要编造截图里不存在的话，不要给出回复建议。
        """
    }

    private static func buildStrictChecklist(_ selfProfile: SelfProfile) -> String {
        guard selfProfile.strictNoFabrication else { return "" }
        return "\n【生成前强制自检】逐条核对每条候选：凡是「我的真实情况」和「上下文」中未写明的个人细节（例如是否养宠物、具体周末行程、城市、饮食等），严禁替用户给出“养了/没养/还没养/没有/去了/没去”等任何肯定或否定回答，直接留白或反问对方即可。"
    }

    private static func formatKnowledge(_ contextText: String, scenarioPack: ScenarioPack) -> String {
        let snippets = KnowledgeMatcher.selectRelevant(contextText: contextText, snippets: scenarioPack.knowledgeSnippets)
        guard !snippets.isEmpty else { return "" }
        return "\n\n【本地场景知识/FAQ 参考】\n" + snippets.map { "- \($0)" }.joined(separator: "\n")
    }

    private static func formatSelfProfile(_ selfProfile: SelfProfile) -> String {
        let nameLine = selfProfile.hasDisplayName()
            ? "- 我的常用昵称 / 群名片：\(selfProfile.displayName.trimmingCharacters(in: .whitespacesAndNewlines))（上下文、引用框或 @ 中出现此名字即代表「我」本人，绝不是第三方！）\n"
            : ""
        let factsLine = selfProfile.hasFacts()
            ? "- 我的真实情况：\(selfProfile.facts.trimmingCharacters(in: .whitespacesAndNewlines))"
            : "- 我的真实情况：（未填写，不得自行假设或补全用户背景）"
        let styleLine = selfProfile.hasStyleOrTaboos()
            ? "- 表达习惯与禁用词（必须严格遵守）：\(selfProfile.styleAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines))"
            : "- 表达习惯与禁用词：（未特别指定，默认克制自然短句）"
        let guardLine = selfProfile.strictNoFabrication
            ? "- 防捏造硬约束：已开启——仅可引用上方「我的真实情况」与当前对话中明确出现的个人事实；严禁编造任何未写明的经历、日程、城市/位置、宠物、饮食、职业等（既不虚构“养了/去了”，也不擅自替用户回答“没养/没去”）；遇到未写明的个人提问时，宁可自然留白、承接情绪或反问对方，绝不替用户下结论。"
            : "- 防捏造硬约束：已关闭（可按常规对话习惯适度发挥，但仍应贴合真实口语）。"

        return """
        【全局我的档案（个人事实记忆）】
        \(nameLine)\(factsLine)
        \(styleLine)
        \(guardLine)
        """
    }

    private static func formatPersona(_ persona: PersonaProfile) -> String {
        let nonEmptyExtras = persona.extraFields
            .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.key < $1.key }
        let extraLines = nonEmptyExtras.isEmpty
            ? ""
            : "\n" + nonEmptyExtras.map { "- \($0.key)：\($0.value)" }.joined(separator: "\n")
        return """
        【当前对象档案】
        - 昵称：\(persona.name)
        - 关系阶段：\(persona.relationshipStage)
        - 性格偏好与雷区：\(persona.preferencesAndTaboos)
        - 我的定位：\(persona.myPositioning)\(extraLines)
        """
    }
}
