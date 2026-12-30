import Foundation

public final class JudgeDraftPipeline: @unchecked Sendable {
    private let gateway: LlmGateway
    private let judgeCache: JudgeCache
    private let nowProvider: () -> Date
    private let timeZone: TimeZone?

    public init(
        gateway: LlmGateway = AiApiClient(),
        judgeCache: JudgeCache = JudgeCache(),
        nowProvider: @escaping () -> Date = { Date() },
        timeZone: TimeZone? = nil
    ) {
        self.gateway = gateway
        self.judgeCache = judgeCache
        self.nowProvider = nowProvider
        self.timeZone = timeZone
    }

    public func execute(
        mode: AssistMode,
        contextText: String,
        persona: PersonaProfile,
        tones: [ToneStyle],
        config: AiConfig,
        apiKey: String,
        jevApiKey: String = "",
        preferredToneName: String? = nil,
        avoidReplies: [String] = [],
        forceRefreshJudge: Bool = false,
        visionTranscript: String? = nil,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        onJudgeReady: ((JudgeResult) async -> Void)? = nil
    ) async throws -> PipelineResponse {
        let safeTones = tones.isEmpty ? (scenarioPack.tones.isEmpty ? ToneStyle.defaults() : scenarioPack.tones) : tones
        let toneNames = safeTones.map(\.name)
        let trimmedContext = contextText.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveContext: String
        if trimmedContext.isEmpty {
            if mode == .icebreaker {
                effectiveContext = "目前有一段时间没有聊天，想自然开启一个轻松、低压力的新话题。"
            } else {
                throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "输入上下文为空，请先复制对方消息、读取截图或输入关键词。")
            }
        } else {
            effectiveContext = trimmedContext
        }

        let now = nowProvider()
        let timeBucket = TimeContextProvider.anchor(date: now, timeZone: timeZone).cacheBucketKey()
        let uiLanguage = config.appLanguage
        let configuredLanguage = resolveLanguage(config: config, scenarioPack: scenarioPack)
        let useTrackB = isTrackBReady(config: config, jevApiKey: jevApiKey)
        let trackKey = useTrackB
            ? "trackB:\(config.jevBaseUrl):\(config.jevModel)"
            : "trackA:\(config.textModel)"
        let cacheKey = judgeCache.buildKey(
            mode: mode,
            contextText: effectiveContext,
            personaFingerprint: "\(scenarioPack.fingerprint())||\(persona.fingerprint())||\(selfProfile.fingerprint())||\(uiLanguage.rawValue)||\(timeBucket)",
            trackKey: trackKey
        )

        let rawJudge: JudgeResult
        if !forceRefreshJudge, let cached = judgeCache.get(cacheKey) {
            rawJudge = cached
        } else {
            let fresh = try await runJudge(
                mode: mode,
                contextText: effectiveContext,
                persona: persona,
                selfProfile: selfProfile,
                scenarioPack: scenarioPack,
                tones: safeTones,
                toneNames: toneNames,
                config: config,
                apiKey: apiKey,
                jevApiKey: jevApiKey,
                useTrackB: useTrackB,
                now: now
            )
            judgeCache.put(cacheKey, result: fresh)
            rawJudge = fresh
        }

        let selfLastState = PromptBuilder.analyzeLastSpeakerState(contextText: effectiveContext, mode: mode)
        var judgeResult = NoReplyAdvisor.enrich(judge: rawJudge, contextText: effectiveContext, mode: mode)
        judgeResult.isLastMessageFromSelf = (selfLastState != .normal)
        if let onJudgeReady {
            await onJudgeReady(judgeResult)
        }

        let effectiveTargetLanguage = CrossLingualResolver.resolveTargetReplyLanguage(
            configured: configuredLanguage,
            detectedOtherLanguage: judgeResult.detectedOtherLanguage,
            uiLanguage: uiLanguage
        )
        let requireBackTranslation = CrossLingualResolver.needsBackTranslation(
            targetReplyLanguage: effectiveTargetLanguage,
            uiLanguage: uiLanguage,
            detectedOtherLanguage: judgeResult.detectedOtherLanguage,
            configuredReplyLanguage: configuredLanguage
        )
        let dynamicForeignLang = (configuredLanguage == .auto)
            ? CrossLingualResolver.dynamicForeignLanguageName(for: judgeResult.detectedOtherLanguage)
            : nil
        let selectedTone = resolveSelectedTone(
            preferredToneName: preferredToneName,
            recommendedTones: judgeResult.recommendedTones,
            allTones: safeTones
        )

        let draftSystem = PromptBuilder.buildDraftSystemPrompt(
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            replyLanguage: effectiveTargetLanguage,
            splitIntoTwo: false,
            uiLanguage: uiLanguage,
            requireBackTranslation: requireBackTranslation,
            selfLastState: selfLastState,
            dynamicForeignLanguageOverride: dynamicForeignLang
        )
        let draftUser = PromptBuilder.buildDraftUserPrompt(
            mode: mode,
            contextText: effectiveContext,
            persona: persona,
            judge: judgeResult,
            selectedTone: selectedTone,
            avoidReplies: avoidReplies,
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            now: now,
            timeZone: timeZone,
            replyLanguage: effectiveTargetLanguage,
            selfLastState: selfLastState
        )

        let rawDraft = try await gateway.chatCompletion(
            config: config,
            apiKey: apiKey,
            systemPrompt: draftSystem,
            userPrompt: draftUser,
            temperature: avoidReplies.isEmpty ? 0.65 : 0.85,
            maxTokens: 460,
            jsonMode: true
        )

        let rawCandidates = CandidateSanitizer.parseAndClean(
            rawContent: rawDraft,
            maxCount: 4,
            scenarioPackId: scenarioPack.id
        )
        let candidates = Array(CandidateSanitizer.applyGuardrails(
            rawCandidates,
            contextText: effectiveContext,
            selfProfile: selfProfile,
            scenarioPackId: scenarioPack.id
        ).prefix(3))
        guard !candidates.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "未生成有效候选回复，请点击「换一批」重试。")
        }

        return PipelineResponse(
            mode: mode,
            contextSummary: buildContextSummary(mode: mode, context: effectiveContext),
            judge: judgeResult,
            activeTone: selectedTone.name,
            candidates: candidates,
            visionTranscript: visionTranscript,
            scenarioPackId: scenarioPack.id,
            fallbackUsedNotice: gateway.consumeLastFailoverNotice()
        )
    }

    public func executeRefine(
        baseReply: String,
        refineInstruction: String,
        contextText: String,
        existingJudge: JudgeResult,
        persona: PersonaProfile,
        tones: [ToneStyle],
        activeToneName: String?,
        config: AiConfig,
        apiKey: String,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        splitIntoTwo: Bool = false,
        refineHistory: [String] = [],
        avoidReplies: [String] = []
    ) async throws -> PipelineResponse {
        let safeTones = tones.isEmpty ? (scenarioPack.tones.isEmpty ? ToneStyle.defaults() : scenarioPack.tones) : tones
        let selectedTone = resolveSelectedTone(
            preferredToneName: activeToneName,
            recommendedTones: existingJudge.recommendedTones,
            allTones: safeTones
        )
        let uiLanguage = config.appLanguage
        let effectiveLanguage = CrossLingualResolver.resolveTargetReplyLanguage(
            configured: resolveLanguage(config: config, scenarioPack: scenarioPack),
            detectedOtherLanguage: existingJudge.detectedOtherLanguage,
            uiLanguage: uiLanguage
        )
        let requireBackTranslation = CrossLingualResolver.needsBackTranslation(
            targetReplyLanguage: effectiveLanguage,
            uiLanguage: uiLanguage
        )
        var cachedJudge = existingJudge
        cachedJudge.fromCache = true
        let refineContext = contextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? baseReply : contextText
        let refineSelfLastState: SelfLastContextState = {
            let analyzed = PromptBuilder.analyzeLastSpeakerState(contextText: refineContext, mode: .refine)
            if analyzed != .normal { return analyzed }
            return existingJudge.isLastMessageFromSelf ? .selfLastAfterOther : .normal
        }()

        let draftSystem = PromptBuilder.buildDraftSystemPrompt(
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            replyLanguage: effectiveLanguage,
            splitIntoTwo: splitIntoTwo,
            uiLanguage: uiLanguage,
            requireBackTranslation: requireBackTranslation,
            selfLastState: refineSelfLastState
        )
        let draftUser = PromptBuilder.buildRefineUserPrompt(
            baseReply: baseReply,
            refineInstruction: refineInstruction,
            contextText: refineContext,
            persona: persona,
            judge: cachedJudge,
            selectedTone: selectedTone,
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            now: nowProvider(),
            timeZone: timeZone,
            replyLanguage: effectiveLanguage,
            refineHistory: refineHistory,
            avoidReplies: avoidReplies
        )

        let rawDraft = try await gateway.chatCompletion(
            config: config,
            apiKey: apiKey,
            systemPrompt: draftSystem,
            userPrompt: draftUser,
            temperature: avoidReplies.isEmpty ? 0.72 : 0.86,
            maxTokens: 480,
            jsonMode: true
        )

        let rawCandidates = CandidateSanitizer.parseAndClean(
            rawContent: rawDraft,
            maxCount: 4,
            expectSplitTwo: splitIntoTwo,
            scenarioPackId: scenarioPack.id
        )
        let candidates = Array(CandidateSanitizer.applyGuardrails(
            rawCandidates,
            contextText: refineContext,
            selfProfile: selfProfile,
            scenarioPackId: scenarioPack.id
        ).prefix(3))
        guard !candidates.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "微调未生成有效候选，请重试。")
        }

        return PipelineResponse(
            mode: .refine,
            contextSummary: "微调：\(String(refineInstruction.prefix(22)))",
            judge: cachedJudge,
            activeTone: selectedTone.name,
            candidates: candidates,
            scenarioPackId: scenarioPack.id,
            fallbackUsedNotice: gateway.consumeLastFailoverNotice()
        )
    }

    public func executeVoicePolish(
        spokenNativeThought: String,
        chatContext: String,
        existingJudge: JudgeResult?,
        persona: PersonaProfile,
        tones: [ToneStyle],
        activeToneName: String?,
        config: AiConfig,
        apiKey: String,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating
    ) async throws -> PipelineResponse {
        let safeTones = tones.isEmpty ? (scenarioPack.tones.isEmpty ? ToneStyle.defaults() : scenarioPack.tones) : tones
        let uiLanguage = config.appLanguage
        let targetLanguage = CrossLingualResolver.resolveTargetReplyLanguage(
            configured: resolveLanguage(config: config, scenarioPack: scenarioPack),
            detectedOtherLanguage: existingJudge?.detectedOtherLanguage,
            uiLanguage: uiLanguage
        )
        let requireBackTranslation = CrossLingualResolver.needsBackTranslation(
            targetReplyLanguage: targetLanguage,
            uiLanguage: uiLanguage
        )
        let selectedTone = resolveSelectedTone(
            preferredToneName: activeToneName,
            recommendedTones: existingJudge?.recommendedTones ?? [],
            allTones: safeTones
        )

        let effectiveJudge: JudgeResult
        if var existing = existingJudge {
            existing.fromCache = true
            effectiveJudge = existing
        } else {
            let detected: String
            switch targetLanguage {
            case .en: detected = "EN"
            case .zhHK: detected = "ZH_HK"
            case .zhSH: detected = "ZH_SH"
            default: detected = "ZH_CN"
            }
            effectiveJudge = JudgeResult(
                intent: scenarioPack.judgeSchema.intents.first ?? "自然沟通",
                confidence: 0.85,
                subtext: "将母语语音想法润色为地道「\(targetLanguage.label)」",
                risk: 1,
                riskReason: "忠实保留原意，不编造未提及事实",
                pacing: scenarioPack.judgeSchema.pacingOptions.first ?? "平缓接话",
                recommendedTones: [selectedTone.name],
                fromCache: true,
                riskLabel: scenarioPack.judgeSchema.riskLabel,
                detectedOtherLanguage: detected
            )
        }

        let parsedHotwords = VoiceHotwordReplacer.parse(config.voiceHotwordsAndReplacements)
        let preFixedThought = VoiceHotwordReplacer.applyLocalReplacements(spokenNativeThought, parsed: parsedHotwords)

        let sysPrompt = PromptBuilder.buildVoicePolishSystemPrompt(
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            replyLanguage: targetLanguage,
            uiLanguage: uiLanguage,
            requireBackTranslation: requireBackTranslation
        )
        let userPrompt = PromptBuilder.buildVoicePolishUserPrompt(
            spokenNativeThought: preFixedThought,
            chatContext: chatContext,
            persona: persona,
            judge: effectiveJudge,
            selectedTone: selectedTone,
            targetLanguage: targetLanguage,
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            now: nowProvider(),
            timeZone: timeZone,
            hotwords: parsedHotwords.allPromptVocabulary()
        )

        let rawDraft = try await gateway.chatCompletion(
            config: config,
            apiKey: apiKey,
            systemPrompt: sysPrompt,
            userPrompt: userPrompt,
            temperature: 0.6,
            maxTokens: 560,
            jsonMode: true
        )

        let rawCandidates = CandidateSanitizer.parseAndClean(
            rawContent: rawDraft,
            maxCount: 4,
            scenarioPackId: scenarioPack.id
        )
        let candidates = Array(CandidateSanitizer.applyGuardrails(
            rawCandidates,
            contextText: "\(chatContext)\n\(preFixedThought)",
            selfProfile: selfProfile,
            scenarioPackId: scenarioPack.id
        ).prefix(3))
        guard !candidates.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "语音润色未生成有效候选，请重试。")
        }

        return PipelineResponse(
            mode: .keywordExpand,
            contextSummary: "语音润色：\(String(spokenNativeThought.prefix(22)))",
            judge: effectiveJudge,
            activeTone: selectedTone.name,
            candidates: candidates,
            scenarioPackId: scenarioPack.id,
            fallbackUsedNotice: gateway.consumeLastFailoverNotice()
        )
    }

    public func executeFromScreenshot(
        base64Jpeg: String,
        persona: PersonaProfile,
        tones: [ToneStyle],
        config: AiConfig,
        apiKey: String,
        jevApiKey: String = "",
        preferredToneName: String? = nil,
        selfProfile: SelfProfile = SelfProfile(),
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating,
        forceRefreshJudge: Bool = false,
        onJudgeReady: ((JudgeResult) async -> Void)? = nil
    ) async throws -> PipelineResponse {
        let visionPrompt = PromptBuilder.buildVisionExtractionPrompt()
        let transcript = try await gateway.visionCompletion(
            config: config,
            apiKey: apiKey,
            prompt: visionPrompt,
            base64Jpeg: base64Jpeg,
            maxTokens: 680
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        guard !transcript.isEmpty else {
            throw ApiCallError(httpCode: nil, isRetryable: false, friendlyMessage: "未能从最新截图中识别出聊天内容。")
        }

        return try await execute(
            mode: .screenshotReply,
            contextText: transcript,
            persona: persona,
            tones: tones,
            config: config,
            apiKey: apiKey,
            jevApiKey: jevApiKey,
            preferredToneName: preferredToneName,
            forceRefreshJudge: forceRefreshJudge,
            visionTranscript: transcript,
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            onJudgeReady: onJudgeReady
        )
    }

    public func clearCache() {
        judgeCache.clear()
    }

    private func runJudge(
        mode: AssistMode,
        contextText: String,
        persona: PersonaProfile,
        selfProfile: SelfProfile,
        scenarioPack: ScenarioPack,
        tones: [ToneStyle],
        toneNames: [String],
        config: AiConfig,
        apiKey: String,
        jevApiKey: String,
        useTrackB: Bool,
        now: Date
    ) async throws -> JudgeResult {
        if useTrackB {
            if let rawJev = try? await gateway.jevSystemOneJudge(
                config: config,
                jevApiKey: jevApiKey,
                mode: mode,
                contextText: contextText,
                persona: persona
            ),
               let parsed = JudgeParser.parseTrackBJev(
                rawContent: rawJev,
                availableToneNames: toneNames,
                scenarioPack: scenarioPack
               ) {
                return parsed
            }
        }

        let selfLastState = PromptBuilder.analyzeLastSpeakerState(contextText: contextText, mode: mode)
        let hasCrossDay = PromptBuilder.hasCrossDayMarkers(contextText)
        let systemPrompt = PromptBuilder.buildJudgeSystemPrompt(
            availableTones: tones,
            scenarioPack: scenarioPack,
            uiLanguage: config.appLanguage,
            selfLastState: selfLastState,
            hasCrossDayContext: hasCrossDay
        )
        let userPrompt = PromptBuilder.buildJudgeUserPrompt(
            mode: mode,
            contextText: contextText,
            persona: persona,
            selfProfile: selfProfile,
            scenarioPack: scenarioPack,
            now: now,
            timeZone: timeZone
        )
        let rawJudge = try await gateway.chatCompletion(
            config: config,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            temperature: 0.2,
            maxTokens: 420,
            jsonMode: true
        )
        return JudgeParser.parseTrackA(
            rawContent: rawJudge,
            availableToneNames: toneNames,
            scenarioPack: scenarioPack
        )
    }

    private func resolveLanguage(config: AiConfig, scenarioPack: ScenarioPack) -> ReplyLanguage {
        config.replyLanguage != .auto ? config.replyLanguage : scenarioPack.defaultLanguage
    }

    private func resolveSelectedTone(
        preferredToneName: String?,
        recommendedTones: [String],
        allTones: [ToneStyle]
    ) -> ToneStyle {
        if let pref = preferredToneName, !pref.isEmpty,
           let matched = allTones.first(where: { $0.name == pref }) {
            return matched
        }
        for rec in recommendedTones {
            if let matched = allTones.first(where: { $0.name == rec }) {
                return matched
            }
        }
        return allTones.first ?? ToneStyle.defaults()[0]
    }

    private func isTrackBReady(config: AiConfig, jevApiKey: String) -> Bool {
        config.enableJevTrackB &&
            !config.jevBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !config.jevModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !jevApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func buildContextSummary(mode: AssistMode, context: String) -> String {
        let singleLine = context.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = singleLine.count > 42 ? String(singleLine.prefix(42)) + "…" : singleLine
        return "\(mode.label)：\(preview)"
    }
}
