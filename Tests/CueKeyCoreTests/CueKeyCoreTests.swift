import XCTest
@testable import CueKeyCore

final class CueKeyCoreTests: XCTestCase {

    // MARK: - 1. Android cuekey-backup.json 100% Interop

    func testLocalBackupCodecParsesAndroidGeneratedJson() throws {
        // Exact JSON payload structure produced by Android's LocalBackupCodec.kt
        let androidJson = """
        {
          "schemaVersion": 1,
          "exportedAtEpochMs": 1766700000000,
          "apiKeysExcluded": true,
          "config": {
            "baseUrl": "https://api.siliconflow.cn/v1",
            "textModel": "deepseek-ai/DeepSeek-V4.1-Flash",
            "fallbackTextModel": "Qwen/Qwen3-30B-A3B-Instruct-2507",
            "visionModel": "Qwen/Qwen3-VL-30B-A3B-Instruct",
            "asrModel": "FunAudioLLM/SenseVoiceSmall",
            "voiceEngineType": "CLOUD_ASR",
            "localAsrModelType": "SENSEVOICE_MULTI",
            "voiceAutoCleanFillers": true,
            "voiceHotwordsAndReplacements": "分词=分寸, CueKey",
            "disableThinking": true,
            "enableJevTrackB": false,
            "jevBaseUrl": "",
            "jevModel": "systemone",
            "replyLanguage": "AUTO",
            "screenshotEngineMode": "OFFLINE_OCR_FIRST",
            "oneTapCapturePreference": "FOLLOW_SYSTEM",
            "keyboardHeightPercent": 90,
            "themeMode": "DARK",
            "colorPalette": "SLATE_BLUE",
            "appLanguage": "ZH_HK",
            "updateMirrorPrefix": ""
          },
          "selfProfile": {
            "facts": "住在上海，喜欢手冲咖啡和骑行",
            "styleAndTaboos": "短句自然，禁用「安排上了」",
            "strictNoFabrication": true
          },
          "personas": [
            {
              "id": "crush_linwan",
              "name": "林晚（好感期）",
              "relationshipStage": "刚熟悉、有轻度好感",
              "preferencesAndTaboos": "讨厌查户口",
              "myPositioning": "克制有趣",
              "scenarioId": "dating",
              "extraFields": { "stage": "见过一次" }
            }
          ],
          "activePersonaId": "crush_linwan",
          "scenarioPacks": [
            {
              "schemaVersion": 1,
              "id": "dating",
              "name": "恋爱社交",
              "icon": "💘",
              "description": "暧昧互动",
              "defaultLanguage": "AUTO",
              "boundPackages": ["com.tinder"],
              "judgeSchema": {
                "intents": ["认真分享", "随口客套"],
                "riskLabel": "翻车风险",
                "riskDescription": "0-9",
                "pacingOptions": ["顺势升温", "平缓接话", "适度留白降温"],
                "cautionThreshold": 7,
                "cautionHint": "暂缓"
              },
              "tones": [
                { "id": "natural", "name": "自然接话", "guidance": "自然顺着聊" }
              ],
              "quickRefines": [
                { "id": "split_two", "label": "拆成两句", "instruction": "拆成两条", "splitIntoTwo": true }
              ],
              "guardrails": ["禁止油腻"],
              "entityFields": [],
              "knowledgeSnippets": [],
              "quickFollowUps": [],
              "builtIn": true
            }
          ],
          "activeScenarioPackId": "dating",
          "appPackageBindings": {
            "com.tencent.mm": "friends"
          }
        }
        """

        let bundle = try LocalBackupCodec.parseFromJson(androidJson).get()
        XCTAssertEqual(bundle.schemaVersion, 1)
        XCTAssertTrue(bundle.apiKeysExcluded)
        XCTAssertEqual(bundle.config.themeMode, .dark)
        XCTAssertEqual(bundle.config.appLanguage, .zhHK)
        XCTAssertEqual(bundle.config.enableBackgroundVoiceKeepAlive, true)
        XCTAssertEqual(bundle.config.voiceIdleTimeoutSeconds, 60)
        XCTAssertEqual(bundle.config.keyboardHeightPercent, AiConfig.maxKeyboardHeightPercent) // Clamped from 90 -> 62
        XCTAssertEqual(bundle.selfProfile.facts, "住在上海，喜欢手冲咖啡和骑行")
        XCTAssertEqual(bundle.personas.first?.extraFields["stage"], "见过一次")
        XCTAssertEqual(bundle.appPackageBindings["com.tencent.mm"], "friends")

        // Round-trip export must keep apiKeysExcluded = true and contain no secret fields
        let reExported = LocalBackupCodec.exportToJson(bundle)
        XCTAssertTrue(reExported.contains("\"apiKeysExcluded\" : true"))
        XCTAssertFalse(reExported.lowercased().contains("apikey\""))
        let reparsed = try LocalBackupCodec.parseFromJson(reExported).get()
        XCTAssertEqual(reparsed.personas.count, 1)
        XCTAssertEqual(reparsed.scenarioPacks.first?.id, "dating")
    }

    // MARK: - 2. Built-in 6 Scenario Packs & Knowledge Matcher

    func testBuiltInSixScenarioPacksAndCodec() throws {
        let all = BuiltInScenarioPacks.all()
        XCTAssertEqual(all.count, 6)
        let ids = Set(all.map(\.id))
        XCTAssertEqual(ids, ["dating", "workplace", "friends", "nutritionist", "lawyer", "ai_prompt"])

        let matched = KnowledgeMatcher.selectRelevant(
            contextText: "客户说自己海鲜过敏，减脂期蛋白质怎么吃",
            snippets: BuiltInScenarioPacks.nutritionist.knowledgeSnippets,
            maxResults: 1
        )
        XCTAssertEqual(matched.count, 1)
        XCTAssertTrue(matched[0].contains("海鲜"))

        let exported = try ScenarioPackCodec.exportToJson(BuiltInScenarioPacks.lawyer)
        let imported = try ScenarioPackCodec.parseFromJson(exported).get()
        XCTAssertEqual(imported.id, "lawyer")
        XCTAssertFalse(imported.builtIn)
    }

    // MARK: - 3. De-AI 7 Rules, Voice Polish Prompt & CandidateSanitizer

    func testDeAiPromptRulesAndCandidateSanitizer() {
        let draftSys = PromptBuilder.buildDraftSystemPrompt(
            selfProfile: SelfProfile(facts: "程序员", styleAndTaboos: "禁用安排上了", strictNoFabrication: true),
            scenarioPack: BuiltInScenarioPacks.friends,
            replyLanguage: .zh
        )
        XCTAssertTrue(draftSys.contains("零 Parroting"))
        XCTAssertTrue(draftSys.contains("强制单拍输出"))
        XCTAssertTrue(draftSys.contains("句尾严禁加中文实心句号"))
        XCTAssertTrue(draftSys.contains("防捏造硬约束"))
        XCTAssertTrue(draftSys.contains("蹲个链接"))

        let voiceSys = PromptBuilder.buildVoicePolishSystemPrompt(
            scenarioPack: BuiltInScenarioPacks.friends,
            replyLanguage: .en,
            uiLanguage: .zhCN,
            requireBackTranslation: true
        )
        XCTAssertTrue(voiceSys.contains("严禁立场反转"))
        XCTAssertTrue(voiceSys.contains("backTranslation"))

        // Informal scenarios strip trailing Chinese full stop '。', formal scenarios keep it
        XCTAssertEqual(
            CandidateSanitizer.cleanReplyText("「你出算力我就写。」", scenarioPackId: BuiltInScenarioPacks.idFriends),
            "你出算力我就写"
        )
        XCTAssertEqual(
            CandidateSanitizer.cleanReplyText("周中晚上人少点。", scenarioPackId: BuiltInScenarioPacks.idDating),
            "周中晚上人少点"
        )
        XCTAssertEqual(
            CandidateSanitizer.cleanReplyText("明天 11 点前给到联调地址。", scenarioPackId: BuiltInScenarioPacks.idWorkplace),
            "明天 11 点前给到联调地址。"
        )
        // Question mark preserved in informal scenarios
        XCTAssertEqual(
            CandidateSanitizer.cleanReplyText("你想看哪个展？", scenarioPackId: BuiltInScenarioPacks.idDating),
            "你想看哪个展？"
        )

        // Split-into-two segments parsing
        let rawJson = """
        ```json
        {
          "candidates": [
            {"text": "刚忙完。\\n晚上一起吃个饭？", "segments": ["刚忙完。", "晚上一起吃个饭？"], "fitScore": 94, "angle": "自然邀约", "backTranslation": "Just finished work. Dinner tonight?"}
          ]
        }
        ```
        """
        let cleaned = CandidateSanitizer.parseAndClean(
            rawContent: rawJson,
            expectSplitTwo: true,
            scenarioPackId: BuiltInScenarioPacks.idDating
        )
        XCTAssertEqual(cleaned.count, 1)
        XCTAssertEqual(cleaned[0].segments, ["刚忙完", "晚上一起吃个饭？"])
        XCTAssertEqual(cleaned[0].backTranslation, "Just finished work. Dinner tonight?")
    }

    // MARK: - 4. Cross-Day Real-Time Anchor & Relative Date Resolution

    func testTimeContextProviderCrossDayAnchor() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 28
        comps.hour = 9
        comps.minute = 15
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let date = cal.date(from: comps)!

        let anchor = TimeContextProvider.anchor(date: date, calendar: cal, timeZone: tz)
        XCTAssertEqual(anchor.dateIso, "2026-12-28")
        XCTAssertEqual(anchor.monthDay, "12月28日")
        XCTAssertEqual(anchor.yesterdayMonthDay, "12月27日")
        XCTAssertEqual(anchor.tomorrowMonthDay, "12月29日")
        XCTAssertEqual(anchor.periodZh, "上午")
        XCTAssertEqual(anchor.cacheBucketKey(), "2026-12-28|上午")

        XCTAssertEqual(TimeContextProvider.resolvePeriodZh(hour: 3, minute: 0), "凌晨")
        XCTAssertEqual(TimeContextProvider.resolvePeriodZh(hour: 7, minute: 30), "早上")
        XCTAssertEqual(TimeContextProvider.resolvePeriodZh(hour: 12, minute: 10), "中午")
        XCTAssertEqual(TimeContextProvider.resolvePeriodZh(hour: 23, minute: 10), "深夜")
    }

    // MARK: - 5. Cross-Lingual Resolver & Commit Payload Invariant

    func testCrossLingualResolverAndCommitPayloadSafety() {
        XCTAssertEqual(
            CrossLingualResolver.resolveTargetReplyLanguage(configured: .auto, detectedOtherLanguage: "EN", uiLanguage: .zhCN),
            .en
        )
        XCTAssertEqual(
            CrossLingualResolver.resolveTargetReplyLanguage(configured: .auto, detectedOtherLanguage: "ZH_HK", uiLanguage: .zhCN),
            .zhHK
        )
        XCTAssertTrue(CrossLingualResolver.needsBackTranslation(targetReplyLanguage: .en, uiLanguage: .zhCN))
        XCTAssertTrue(CrossLingualResolver.needsBackTranslation(targetReplyLanguage: .zhHK, uiLanguage: .zhCN))
        XCTAssertFalse(CrossLingualResolver.needsBackTranslation(targetReplyLanguage: .zh, uiLanguage: .zhCN))

        // Traditional Mandarin classified as ZH_CN under ZH_CN UI must NOT show redundant originalGist
        XCTAssertFalse(
            CrossLingualResolver.shouldDisplayOriginalGist(
                detectedOtherLanguage: "ZH_CN",
                originalGistInUiLang: "明天见",
                uiLanguage: .zhCN
            )
        )
        XCTAssertTrue(
            CrossLingualResolver.shouldDisplayOriginalGist(
                detectedOtherLanguage: "EN",
                originalGistInUiLang: "明晚见",
                uiLanguage: .zhCN
            )
        )

        let candidate = ReplyCandidate(
            text: "Sounds good, see you Thursday",
            fitScore: 95,
            angle: "Natural",
            backTranslation: "好呀，周四见"
        )
        XCTAssertEqual(CrossLingualResolver.commitPayloadFor(candidate), "Sounds good, see you Thursday")
        XCTAssertFalse(CrossLingualResolver.commitPayloadFor(candidate).contains("周四见"))
    }

    // MARK: - 6. ChatScreenshotLayoutParser (Unread Badge 268, Left/Right, Timestamps, Own Keyboard, Conversation Gate)

    func testChatScreenshotLayoutParserWeChatFullScenario() {
        let lines: [OcrTextLine] = [
            // Status bar
            OcrTextLine(text: "22:15", leftRatio: 0.05, topRatio: 0.01, rightRatio: 0.16, bottomRatio: 0.03),
            // WeChat top-left unread badge "268" + centered contact name "林晚"
            OcrTextLine(text: "268", leftRatio: 0.08, topRatio: 0.055, rightRatio: 0.17, bottomRatio: 0.082),
            OcrTextLine(text: "林晚", leftRatio: 0.44, topRatio: 0.055, rightRatio: 0.56, bottomRatio: 0.082),
            // Centered timestamp
            OcrTextLine(text: "昨天 23:40", leftRatio: 0.40, topRatio: 0.14, rightRatio: 0.60, bottomRatio: 0.165),
            // Left OTHER bubble
            OcrTextLine(text: "明天去不去新开的咖啡馆？", leftRatio: 0.16, topRatio: 0.19, rightRatio: 0.68, bottomRatio: 0.225, pixelToneHint: .otherTint),
            // Right SELF bubble
            OcrTextLine(text: "明天下午刚好有空", leftRatio: 0.42, topRatio: 0.26, rightRatio: 0.84, bottomRatio: 0.295, pixelToneHint: .selfTint),
            // Centered timestamp 2
            OcrTextLine(text: "09:10", leftRatio: 0.45, topRatio: 0.33, rightRatio: 0.55, bottomRatio: 0.352),
            // Left OTHER bubble 2
            OcrTextLine(text: "那我们两点半见呀", leftRatio: 0.16, topRatio: 0.38, rightRatio: 0.56, bottomRatio: 0.415, pixelToneHint: .otherTint),
            // Own CueKey keyboard accidentally captured at bottom
            OcrTextLine(text: "回消息", leftRatio: 0.04, topRatio: 0.56, rightRatio: 0.18, bottomRatio: 0.59),
            OcrTextLine(text: "读剪贴板", leftRatio: 0.06, topRatio: 0.64, rightRatio: 0.30, bottomRatio: 0.68),
            OcrTextLine(text: "换一批", leftRatio: 0.70, topRatio: 0.70, rightRatio: 0.90, bottomRatio: 0.74)
        ]

        let parsed = ChatScreenshotLayoutParser.parse(lines)
        XCTAssertEqual(parsed.detectedContactName, "林晚")
        XCTAssertNotEqual(parsed.detectedContactName, "268")
        XCTAssertEqual(parsed.timestamps, ["昨天 23:40", "09:10"])
        XCTAssertEqual(parsed.messages.count, 3)
        XCTAssertEqual(parsed.messages[0].speaker, .other)
        XCTAssertEqual(parsed.messages[1].speaker, .selfSpeaker)
        XCTAssertEqual(parsed.messages[2].speaker, .other)
        XCTAssertTrue(parsed.hasTwoSidedConversation)
        XCTAssertFalse(parsed.formattedTranscript.contains("读剪贴板"))
        XCTAssertFalse(parsed.formattedTranscript.contains("换一批"))
        XCTAssertTrue(parsed.formattedTranscript.contains("[时间: 昨天 23:40]"))
        XCTAssertTrue(parsed.formattedTranscript.contains("[对方] 那我们两点半见呀"))

        // Contact matcher binds to Lin Wan automatically
        let binding = ContactPersonaMatcher.resolveOcrContactBinding(
            detectedContactName: parsed.detectedContactName,
            currentPersona: .generic,
            personas: PersonaProfile.defaults()
        )
        XCTAssertEqual(binding.action, .switchToMatched)
        XCTAssertEqual(binding.targetPersona.id, "crush_linwan")
        XCTAssertTrue(binding.allowFactMemoryWrite)
    }

    func testReplayKitTwoSidedConversationGateAndRollingSixMessages() {
        // One-sided article/feed page (only left-aligned lines, no SELF bubbles) must NOT pass gate
        let articleLines = [
            OcrTextLine(text: "科技新闻头条", leftRatio: 0.12, topRatio: 0.18, rightRatio: 0.50, bottomRatio: 0.21),
            OcrTextLine(text: "苹果发布最新系统更新说明", leftRatio: 0.12, topRatio: 0.24, rightRatio: 0.65, bottomRatio: 0.27)
        ]
        let parsedArticle = ChatScreenshotLayoutParser.parse(articleLines)
        XCTAssertFalse(parsedArticle.hasTwoSidedConversation)

        // Rolling 6-message deduplication
        let merged = ChatScreenshotLayoutParser.mergeRecentOtherMessages(
            existing: ["m1", "m2", "m3", "m4", "m5"],
            incoming: ["m3", "m6", "m7"],
            limit: 6
        )
        XCTAssertEqual(merged, ["m2", "m4", "m5", "m3", "m6", "m7"])
    }

    // MARK: - 7. 20ms PCM Voice Activity Detector & WAV Encoder

    func testVoiceActivityDetectorSilenceAndSpeech() {
        // 0.5s all-zero silence @ 16kHz 16-bit mono
        let silentPcm = Data(count: 16_000)
        let silentEnergy = VoiceActivityDetector.analyzePcmSpeechEnergy(pcmBytes: silentPcm)
        XCTAssertFalse(silentEnergy.hasEffectiveSpeech)
        XCTAssertEqual(silentEnergy.peakAmplitude, 0)

        // 0.4s 440Hz sine wave with amplitude 2500 -> must detect effective speech
        let sampleCount = 6400
        var speechPcm = Data(capacity: sampleCount * 2)
        for i in 0..<sampleCount {
            let sample = Int16(2500.0 * sin(2.0 * .pi * 440.0 * Double(i) / 16_000.0))
            var le = sample.littleEndian
            Swift.withUnsafeBytes(of: &le) { speechPcm.append(contentsOf: $0) }
        }
        let speechEnergy = VoiceActivityDetector.analyzePcmSpeechEnergy(pcmBytes: speechPcm)
        XCTAssertTrue(speechEnergy.hasEffectiveSpeech)
        XCTAssertGreaterThanOrEqual(speechEnergy.voicedDurationMs, 300)

        // WAV header validation
        let wav = WavEncoder.encodePcm16MonoToWav(pcmBytes: speechPcm)
        XCTAssertEqual(wav.count, WavEncoder.headerSizeBytes + speechPcm.count)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")

        // Filler cleaner & hotword replacer
        XCTAssertEqual(VoiceFillerCleaner.clean("<|zh|><|NEUTRAL|>呃，那个，明天去喝咖啡"), "明天去喝咖啡")
        XCTAssertEqual(
            VoiceHotwordReplacer.applyLocalReplacements("我用分词键盘和cuekey", rawConfig: "分词=分寸, CueKey"),
            "我用分寸键盘和CueKey"
        )
    }

    // MARK: - 8. JudgeParser (Track A + Track B), NoReplyAdvisor, AskAiSession & Pipeline

    func testPipelineJudgeCacheNoReplyAndAskAiSession() async throws {
        // Track B Jev parsing
        let jevRaw = #"{"data":{"probabilities":{"认真分享":0.88,"随口客套":0.12},"risk":2,"subtext":"认真和你分享近况","riskReason":"别敷衍"}}"#
        let jevJudge = JudgeParser.parseTrackBJev(rawContent: jevRaw, scenarioPack: BuiltInScenarioPacks.dating)
        XCTAssertEqual(jevJudge?.intent, "认真分享")
        XCTAssertEqual(jevJudge?.track, JudgeTrack.trackBJev.label)

        // NoReplyAdvisor
        let casualJudge = JudgeResult(
            intent: "随口客套",
            confidence: 0.9,
            subtext: "收尾客套",
            risk: 1,
            riskReason: "无需追问",
            pacing: "适度留白降温",
            recommendedTones: ["礼貌收尾"]
        )
        let enriched = NoReplyAdvisor.enrich(judge: casualJudge, contextText: "[对方] 好的呀 晚安", mode: .screenshotReply)
        XCTAssertEqual(enriched.optionalNoReplyHint, NoReplyAdvisor.noReplyHintText)

        // AskAiSession sliding window
        let session = AskAiSession(maxHistoryMessages: 4)
        for i in 1...4 {
            session.addUserTurn("问题 \(i)")
            session.addAssistantTurn("回答 \(i)")
        }
        XCTAssertEqual(session.history().count, 4)
        XCTAssertEqual(session.history().first?.role, AskAiSession.roleUser)
        XCTAssertEqual(session.lastAssistantReply(), "回答 4")

        // Full staged pipeline with cache reuse on tone switch
        let mockGateway = MockLlmGateway()
        let pipeline = JudgeDraftPipeline(gateway: mockGateway)
        var judgeReadyCalled = false

        let resp1 = try await pipeline.execute(
            mode: .clipboardReply,
            contextText: "[对方] Wanna grab coffee tomorrow?",
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            config: AiConfig(appLanguage: .zhCN),
            apiKey: "test-key",
            scenarioPack: BuiltInScenarioPacks.friends,
            onJudgeReady: { _ in judgeReadyCalled = true }
        )
        XCTAssertTrue(judgeReadyCalled)
        XCTAssertFalse(resp1.judge.fromCache)
        XCTAssertEqual(resp1.judge.detectedOtherLanguage, "EN")
        XCTAssertEqual(resp1.candidates.first?.text, "Sure, afternoon works")
        XCTAssertEqual(resp1.candidates.first?.backTranslation, "好呀，下午有空")
        XCTAssertEqual(mockGateway.callCount, 2) // 1 Judge + 1 Draft

        // Re-running with different tone reuses cached Judge -> only 1 additional Draft call!
        let resp2 = try await pipeline.execute(
            mode: .clipboardReply,
            contextText: "[对方] Wanna grab coffee tomorrow?",
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            config: AiConfig(appLanguage: .zhCN),
            apiKey: "test-key",
            preferredToneName: "轻松调侃",
            scenarioPack: BuiltInScenarioPacks.friends
        )
        XCTAssertTrue(resp2.judge.fromCache)
        XCTAssertEqual(resp2.activeTone, "轻松调侃")
        XCTAssertEqual(mockGateway.callCount, 3)
    }

    // MARK: - 9. SharedStore Dual-Backend Persistence (App Groups + Personal Team Fallback)

    func testSharedStorePersistenceRoundTrip() {
        XCTAssertEqual(CueKeyConstants.defaultBundlePrefix, "chat.jiaqi.cuekey")
        XCTAssertEqual(CueKeyConstants.defaultAppGroupId, "group.chat.jiaqi.cuekey")
        XCTAssertEqual(CueKeyConstants.defaultBroadcastBundleId, "chat.jiaqi.cuekey.live")

        let suiteName = "chat.jiaqi.cuekey.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil)
        XCTAssertFalse(store.isUsingKeychainFallback)

        var cfg = AiConfig()
        cfg.appLanguage = .zhHK
        cfg.keyboardHeightPercent = 52
        store.saveConfig(cfg)
        XCTAssertEqual(store.loadConfig().appLanguage, .zhHK)
        XCTAssertEqual(store.loadConfig().keyboardHeightPercent, 52)

        let shot = SharedScreenshotCache(transcript: "[对方] 今晚吃什么", detectedContactName: "林晚", totalCharCount: 5)
        store.saveScreenshotCache(shot)
        XCTAssertEqual(store.loadScreenshotCache()?.detectedContactName, "林晚")

        let live = LiveScreenSnapshot(isBroadcasting: true, detectedContactName: "林晚", formattedTranscript: "[对方] 到哪了", recentOtherMessages: ["到哪了"])
        store.saveLiveScreenSnapshot(live)
        XCTAssertEqual(store.loadLiveScreenSnapshot()?.latestOtherMessage, "到哪了")

        let relay = VoiceRelayPayload(mode: .direct, rawTranscript: "马上就到")
        store.saveVoiceRelayPayload(relay)
        XCTAssertTrue(store.loadVoiceRelayPayload()?.isFresh() == true)
        store.markVoiceRelayConsumed(id: relay.id)
        XCTAssertEqual(store.loadVoiceRelayPayload()?.consumed, true)

        store.recordKeyboardStatus(hasFullAccess: true)
        XCTAssertTrue(store.lastRecordedKeyboardFullAccess())
    }

    // MARK: - 10. Darwin IPC & Atomic File Store Concurrency Tests

    func testDarwinIPCAtomicFileStoreAndConcurrency() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKeyIPCTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "chat.jiaqi.cuekey.ipc.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil, ipcDirectory: tempDir)

        // Atomic write & mapped read round-trip
        let shot = SharedScreenshotCache(transcript: "[对方] 今晚几点见", detectedContactName: "林晚", totalCharCount: 5)
        store.saveScreenshotCache(shot, notify: false)
        let loadedShot = store.loadScreenshotCache()
        XCTAssertEqual(loadedShot?.transcript, "[对方] 今晚几点见")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("screenshot_cache.json").path))

        // Concurrent atomic writes and reads must never corrupt JSON or crash
        let atomicStore = CueKeyAtomicFileStore(baseDirectory: tempDir)
        let group = DispatchGroup()
        let q = DispatchQueue.global(qos: .userInitiated)
        for i in 0..<40 {
            group.enter()
            q.async {
                let state = BackgroundVoiceState(
                    sessionId: "sess-\(i)",
                    status: i % 2 == 0 ? .recording : .completed,
                    mode: .polish,
                    level01: Float(i) / 40.0,
                    rawTranscript: "并发测试 \(i)"
                )
                XCTAssertTrue(atomicStore.write(state, fileName: "race_voice_state.json"))
                if let readBack = atomicStore.read(BackgroundVoiceState.self, fileName: "race_voice_state.json") {
                    XCTAssertTrue(readBack.sessionId.hasPrefix("sess-"))
                }
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 5.0), .success)
        XCTAssertNotNil(atomicStore.read(BackgroundVoiceState.self, fileName: "race_voice_state.json"))

        // Darwin notification local delivery check
        let exp = expectation(description: "Darwin voiceStateChanged delivered")
        let token = CueKeyDarwinNotifier.shared.observe(.voiceStateChanged) {
            exp.fulfill()
        }
        defer { token.invalidate() }
        CueKeyDarwinNotifier.shared.post(.voiceStateChanged)
        wait(for: [exp], timeout: 2.0)
    }

    // MARK: - 11. Background Voice Heartbeat Timeout & State Freshness

    func testBackgroundVoiceHeartbeatAndStateFreshness() {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)

        let freshHb = BackgroundVoiceHeartbeat(isActive: true, heartbeatAtEpochMs: nowMs - 3_000, idleTimeoutSeconds: 600)
        XCTAssertTrue(freshHb.isAlive(maxAgeSeconds: 12, now: now))

        let expiredHb = BackgroundVoiceHeartbeat(isActive: true, heartbeatAtEpochMs: nowMs - 15_000, idleTimeoutSeconds: 600)
        XCTAssertFalse(expiredHb.isAlive(maxAgeSeconds: 12, now: now))

        let inactiveHb = BackgroundVoiceHeartbeat(isActive: false, heartbeatAtEpochMs: nowMs, idleTimeoutSeconds: 600)
        XCTAssertFalse(inactiveHb.isAlive(maxAgeSeconds: 12, now: now))

        let state = BackgroundVoiceState(
            sessionId: "s1",
            status: .completed,
            mode: .direct,
            rawTranscript: "晚上七点见",
            updatedAtEpochMs: nowMs - 60_000
        )
        XCTAssertTrue(state.isFresh(maxAgeSeconds: 300, now: now))
        XCTAssertFalse(state.isFresh(maxAgeSeconds: 30, now: now))
    }

    // MARK: - 12. Guideline 4.4.1 Security Guard (Secure Text Entry & Globe Key)

    func testKeyboardSecurityGuardPasswordAndSwitchKey() {
        XCTAssertTrue(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: true, textContentTypeRawValue: nil))
        XCTAssertTrue(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: false, textContentTypeRawValue: "password"))
        XCTAssertTrue(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: false, textContentTypeRawValue: "new-password"))
        XCTAssertTrue(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: false, textContentTypeRawValue: "one-time-code"))
        XCTAssertTrue(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: false, textContentTypeRawValue: "credit-card-number"))
        XCTAssertFalse(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: false, textContentTypeRawValue: nil))
        XCTAssertFalse(KeyboardSecurityGuard.shouldBlockAiAndClipboard(isSecureTextEntry: false, textContentTypeRawValue: "nickname"))

        XCTAssertTrue(KeyboardSecurityGuard.shouldShowInKeyboardSwitchKey(needsInputModeSwitchKey: true))
        XCTAssertFalse(KeyboardSecurityGuard.shouldShowInKeyboardSwitchKey(needsInputModeSwitchKey: false))
    }

    // MARK: - 13. Single-Side Chat OCR (Image on Right + Text on Left), Unified Atomic IPC, Pill Title Deduplication

    func testReplayKitSingleSideTextWithImageNotDropped() {
        // Exact real-device scenario: right side is SELF image (no text), left side has OTHER text bubbles
        let lines: [OcrTextLine] = [
            OcrTextLine(text: "16:08", leftRatio: 0.05, topRatio: 0.01, rightRatio: 0.16, bottomRatio: 0.03),
            OcrTextLine(text: "林晚", leftRatio: 0.42, topRatio: 0.055, rightRatio: 0.58, bottomRatio: 0.082),
            OcrTextLine(text: "哇哦，输入法么", leftRatio: 0.16, topRatio: 0.46, rightRatio: 0.56, bottomRatio: 0.495, pixelToneHint: .otherTint),
            OcrTextLine(text: "还有合规性页面审核", leftRatio: 0.16, topRatio: 0.54, rightRatio: 0.64, bottomRatio: 0.575, pixelToneHint: .otherTint),
            OcrTextLine(text: "按住 说话", leftRatio: 0.35, topRatio: 0.91, rightRatio: 0.65, bottomRatio: 0.945)
        ]

        let parsed = ChatScreenshotLayoutParser.parse(lines)
        XCTAssertEqual(parsed.detectedContactName, "林晚")
        XCTAssertFalse(parsed.hasTwoSidedConversation) // Strict two-sided is false because right side is image
        XCTAssertTrue(parsed.hasLiveChatContent)       // Relaxed live gate MUST pass!
        XCTAssertEqual(parsed.latestOtherMessages, ["哇哦，输入法么", "还有合规性页面审核"])

        // Settings page must still be rejected by live gate
        let settingsLines: [OcrTextLine] = [
            OcrTextLine(text: "设置", leftRatio: 0.44, topRatio: 0.055, rightRatio: 0.56, bottomRatio: 0.082),
            OcrTextLine(text: "飞行模式", leftRatio: 0.16, topRatio: 0.18, rightRatio: 0.45, bottomRatio: 0.21),
            OcrTextLine(text: "无线局域网", leftRatio: 0.16, topRatio: 0.24, rightRatio: 0.48, bottomRatio: 0.27),
            OcrTextLine(text: "蓝牙", leftRatio: 0.16, topRatio: 0.30, rightRatio: 0.35, bottomRatio: 0.33)
        ]
        XCTAssertFalse(ChatScreenshotLayoutParser.parse(settingsLines).hasLiveChatContent)
    }

    func testSharedStoreUnifiedAtomicPathAcrossAllThreeProcesses() {
        let sharedIpcDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKeyUnifiedIPC-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sharedIpcDir) }

        let suite = "chat.jiaqi.cuekey.unified.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let shortcutProcessStore = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil, ipcDirectory: sharedIpcDir)
        let broadcastProcessStore = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil, ipcDirectory: sharedIpcDir)
        let keyboardProcessStore = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil, ipcDirectory: sharedIpcDir)

        XCTAssertEqual(shortcutProcessStore.ipcDirectoryPath, keyboardProcessStore.ipcDirectoryPath)
        XCTAssertEqual(broadcastProcessStore.ipcDirectoryPath, keyboardProcessStore.ipcDirectoryPath)

        // Shortcuts writes screenshot cache -> Keyboard reads identical atomic file
        shortcutProcessStore.saveScreenshotCache(
            SharedScreenshotCache(transcript: "[对方] 哇哦，输入法么", detectedContactName: "好友", totalCharCount: 7),
            notify: false
        )
        XCTAssertEqual(keyboardProcessStore.loadScreenshotCache()?.transcript, "[对方] 哇哦，输入法么")

        // ReplayKit writes live snapshot + diagnostics -> Keyboard reads identical atomic files
        broadcastProcessStore.saveLiveScreenSnapshot(
            LiveScreenSnapshot(isBroadcasting: true, detectedContactName: "好友", formattedTranscript: "[对方] 还有合规性页面审核", recentOtherMessages: ["哇哦，输入法么", "还有合规性页面审核"]),
            notify: false
        )
        broadcastProcessStore.updateIpcDiagnostics { diag in
            diag.lastLiveStatus = "监听中(已捕获2条)"
            diag.lastLiveOcrLineCount = 5
            diag.lastLiveGatePassed = true
        }
        XCTAssertEqual(keyboardProcessStore.loadLiveScreenSnapshot()?.recentOtherMessages.count, 2)
        XCTAssertEqual(keyboardProcessStore.loadIpcDiagnostics().lastLiveStatus, "监听中(已捕获2条)")
    }

    func testContextPillTitleDeduplication() {
        XCTAssertEqual(
            CueKeyFormatter.formatContextPillTitle(packName: "日常朋友·通用", personaName: "通用（不绑定特定人）", isGenericPersona: true),
            "日常朋友 · 通用"
        )
        XCTAssertEqual(
            CueKeyFormatter.formatContextPillTitle(packName: "日常朋友·通用", personaName: "林晚（好感期）", isGenericPersona: false),
            "日常朋友 · 林晚（好感期"
        )
        XCTAssertEqual(
            CueKeyFormatter.formatContextPillTitle(packName: "恋爱社交", personaName: "通用", isGenericPersona: true),
            "恋爱社交 · 通用"
        )
    }

    // MARK: - 14. v1.1.2 Return/Send Key Mapping, 3-Min Idle Timeout & Silent WAV Keep-Alive

    func testReturnKeyTypeLocalizedTitles() {
        // zh-Hans
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 7, language: .zhCN), "发送")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 6, language: .zhCN), "搜索")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 1, language: .zhCN), "前往")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 9, language: .zhCN), "完成")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 4, language: .zhCN), "下一项")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 0, language: .zhCN), "换行")

        // zh-HK
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 7, language: .zhHK), "傳送")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 0, language: .zhHK), "換行")

        // en
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 7, language: .en), "Send")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 6, language: .en), "Search")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 1, language: .en), "Go")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 9, language: .en), "Done")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 4, language: .en), "Next")
        XCTAssertEqual(CueKeyFormatter.returnKeyTitle(forReturnKeyTypeRawValue: 0, language: .en), "Return")
    }

    func testBackgroundVoiceSixtySecondDefaultThresholdAndCancelShutdownEvents() {
        let defaultCfg = AiConfig()
        XCTAssertTrue(defaultCfg.enableBackgroundVoiceKeepAlive)
        XCTAssertEqual(defaultCfg.voiceIdleTimeoutSeconds, 60)
        XCTAssertEqual(defaultCfg.normalizedVoiceIdleTimeoutSeconds(), 60)
        XCTAssertEqual(BackgroundVoiceHeartbeat.defaultIdleTimeoutSeconds, 60)
        XCTAssertEqual(BackgroundVoiceHeartbeat.keyboardHideShutdownSeconds, 10)
        let hb = BackgroundVoiceHeartbeat(isActive: true)
        XCTAssertEqual(hb.idleTimeoutSeconds, 60)

        let shutdownExp = expectation(description: "Darwin voiceRequestShutdown delivered")
        let shutdownToken = CueKeyDarwinNotifier.shared.observe(.voiceRequestShutdown) {
            shutdownExp.fulfill()
        }
        defer { shutdownToken.invalidate() }
        CueKeyDarwinNotifier.shared.post(.voiceRequestShutdown)

        let cancelExp = expectation(description: "Darwin voiceRequestCancel delivered")
        let cancelToken = CueKeyDarwinNotifier.shared.observe(.voiceRequestCancel) {
            cancelExp.fulfill()
        }
        defer { cancelToken.invalidate() }
        CueKeyDarwinNotifier.shared.post(.voiceRequestCancel)

        wait(for: [shutdownExp, cancelExp], timeout: 2.0)
    }

    func testHoldToTalkGestureDecisionAllBranches() {
        // Dragging upward >= 60pt enters cancel zone; sliding back down exits cancel zone
        XCTAssertFalse(HoldToTalkGestureDecision.isInCancelZone(upwardDragPoints: 0))
        XCTAssertFalse(HoldToTalkGestureDecision.isInCancelZone(upwardDragPoints: 59.9))
        XCTAssertTrue(HoldToTalkGestureDecision.isInCancelZone(upwardDragPoints: 60.0))
        XCTAssertTrue(HoldToTalkGestureDecision.isInCancelZone(upwardDragPoints: 95.0))

        // Normal release >= 350ms outside cancel zone -> commitStop
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 0.35, isInCancelZone: false, wasSystemCancelled: false),
            .commitStop
        )
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 2.4, isInCancelZone: false, wasSystemCancelled: false),
            .commitStop
        )

        // Slide-up cancel -> slideUpCancel (even if held > 350ms)
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 1.5, isInCancelZone: true, wasSystemCancelled: false),
            .slideUpCancel
        )

        // Anti-accidental-tap < 350ms -> tooShortCancel
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 0.20, isInCancelZone: false, wasSystemCancelled: false),
            .tooShortCancel
        )

        // System .touchCancel fault tolerance: >= 500ms outside cancel zone commits; otherwise cancels cleanly
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 0.50, isInCancelZone: false, wasSystemCancelled: true),
            .commitStop
        )
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 0.45, isInCancelZone: false, wasSystemCancelled: true),
            .systemCancel
        )
        XCTAssertEqual(
            HoldToTalkGestureDecision.resolveRelease(elapsedSeconds: 1.2, isInCancelZone: true, wasSystemCancelled: true),
            .systemCancel
        )
    }

    func testBackgroundVoiceLifecycleDeadlineNeverExtendedByHeartbeatsAndImmediateRelease() {
        let t0 = Date(timeIntervalSince1970: 1_767_100_000)
        var machine = BackgroundVoiceLifecycleMachine()
        XCTAssertEqual(machine.evaluateTick(now: t0), .inactive)

        // 1. Activate default 60s keep-alive -> absolute deadline is t0 + 60s
        machine.activate(now: t0, keepAliveEnabled: true, idleTimeoutSeconds: 60)
        let originalDeadline = machine.idleDeadline
        XCTAssertEqual(originalDeadline, t0.addingTimeInterval(60))

        // Heartbeat ticks at +10s, +30s, +59s MUST NEVER extend or mutate idleDeadline
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(10)), .keepAlive(remainingSeconds: 50))
        XCTAssertEqual(machine.idleDeadline, originalDeadline)
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(30)), .keepAlive(remainingSeconds: 30))
        XCTAssertEqual(machine.idleDeadline, originalDeadline)
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(59)), .keepAlive(remainingSeconds: 1))
        XCTAssertEqual(machine.idleDeadline, originalDeadline)

        // At +60s absolute deadline -> unconditional shutdown!
        if case .shutdown = machine.evaluateTick(now: t0.addingTimeInterval(60)) {
            // Expected
        } else {
            XCTFail("Expected unconditional .shutdown when absolute 60s deadline expires")
        }

        // 2. Keyboard hidden for 10s -> unconditional shutdown even before 60s deadline
        machine.activate(now: t0, keepAliveEnabled: true, idleTimeoutSeconds: 60)
        machine.setKeyboardHiddenAt(t0.addingTimeInterval(4))
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(13)), .keepAlive(remainingSeconds: 47))
        if case .shutdown = machine.evaluateTick(now: t0.addingTimeInterval(14)) {
            // Expected: 10s after keyboard hid at t0+4
        } else {
            XCTFail("Expected .shutdown 10s after keyboard hidden")
        }
        // Re-opening keyboard clears hidden marker
        machine.setKeyboardHiddenAt(nil)
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(14)), .keepAlive(remainingSeconds: 46))

        // 3. Cancel recording cleanly resets deadline when keep-alive is ON, or releases immediately when OFF
        machine.beginRecording(now: t0.addingTimeInterval(15), maxRecordingSeconds: 60)
        let releasedOnCancelKeepAlive = machine.cancelRecording(now: t0.addingTimeInterval(17), keepAliveEnabled: true, idleTimeoutSeconds: 60)
        XCTAssertFalse(releasedOnCancelKeepAlive)
        XCTAssertEqual(machine.idleDeadline, t0.addingTimeInterval(77))

        machine.beginRecording(now: t0.addingTimeInterval(18), maxRecordingSeconds: 60)
        let shouldReleaseNow = machine.finishRecording(now: t0.addingTimeInterval(20), keepAliveEnabled: false)
        XCTAssertTrue(shouldReleaseNow)
        XCTAssertFalse(machine.isActive)
        XCTAssertNil(machine.idleDeadline)
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(21)), .inactive)

        // 4. Stuck recording past maxRecordingSeconds -> forces stopStuckRecording
        machine.activate(now: t0, keepAliveEnabled: true, idleTimeoutSeconds: 60)
        machine.beginRecording(now: t0.addingTimeInterval(2), maxRecordingSeconds: 60)
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(62)), .stopStuckRecording)
    }

    func testSharedStoreKeyboardHiddenMarkerRoundTrip() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKeyHideTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = "chat.jiaqi.cuekey.hide.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil, ipcDirectory: tempDir)
        XCTAssertNil(store.loadKeyboardHiddenAtEpochMs())
        store.saveKeyboardHiddenAtEpochMs(1_767_100_005_000)
        XCTAssertEqual(store.loadKeyboardHiddenAtEpochMs(), 1_767_100_005_000)
        store.saveKeyboardHiddenAtEpochMs(nil)
        XCTAssertNil(store.loadKeyboardHiddenAtEpochMs())
    }

    func testSilentWavGenerationAndDataChunkExtraction() {
        let silentWav = WavEncoder.generateSilentWav(durationSeconds: 0.1, sampleRate: 16_000)
        // 0.1s * 16000 samples * 2 bytes = 3200 PCM bytes + 44 header bytes = 3244 bytes
        XCTAssertEqual(silentWav.count, 3244)
        XCTAssertEqual(String(data: silentWav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: silentWav.subdata(in: 8..<12), encoding: .ascii), "WAVE")

        let extractedSilent = WavEncoder.extractPcm16FromWav(silentWav)
        XCTAssertEqual(extractedSilent.count, 3200)
        XCTAssertTrue(extractedSilent.allSatisfy { $0 == 0 })
        XCTAssertFalse(VoiceActivityDetector.analyzePcmSpeechEnergy(pcmBytes: extractedSilent).hasEffectiveSpeech)

        // Simulate AVAudioRecorder WAV with an extra FLLR chunk before "data"
        var customWav = Data()
        let payload = Data([0x10, 0x00, 0x20, 0x00, 0x30, 0x00, 0x40, 0x00])
        let filler = Data(repeating: 0xAA, count: 16)
        let totalSize = UInt32(4 + (8 + 16) + (8 + filler.count) + (8 + payload.count))
        customWav.append(contentsOf: "RIFF".utf8)
        var leTotal = totalSize.littleEndian
        Swift.withUnsafeBytes(of: &leTotal) { customWav.append(contentsOf: $0) }
        customWav.append(contentsOf: "WAVE".utf8)
        customWav.append(contentsOf: "fmt ".utf8)
        var fmtLen = UInt32(16).littleEndian
        Swift.withUnsafeBytes(of: &fmtLen) { customWav.append(contentsOf: $0) }
        customWav.append(Data(count: 16))
        customWav.append(contentsOf: "FLLR".utf8)
        var fllrLen = UInt32(filler.count).littleEndian
        Swift.withUnsafeBytes(of: &fllrLen) { customWav.append(contentsOf: $0) }
        customWav.append(filler)
        customWav.append(contentsOf: "data".utf8)
        var dataLen = UInt32(payload.count).littleEndian
        Swift.withUnsafeBytes(of: &dataLen) { customWav.append(contentsOf: $0) }
        customWav.append(payload)

        XCTAssertEqual(WavEncoder.extractPcm16FromWav(customWav), payload)
    }

    func testWideMultiLineSelfBubbleOn375ptScreenNeverInvertsSpeaker() {
        // Exact iPhone SE 3 (375x667) WeChat proportions where a wide SELF green bubble reaches
        // leftRatio ≈ 0.185, rightRatio ≈ 0.80, centerX ≈ 0.49, followed by a 2-char left-aligned tail.
        let tintedLines: [OcrTextLine] = [
            OcrTextLine(text: "19:20", leftRatio: 0.05, topRatio: 0.01, rightRatio: 0.16, bottomRatio: 0.03),
            OcrTextLine(text: "林溪", leftRatio: 0.44, topRatio: 0.055, rightRatio: 0.56, bottomRatio: 0.082),
            // Wide SELF green bubble #1 (2 lines, short tail at left=0.185, right=0.27)
            OcrTextLine(text: "今天还在港岛办公室赶项目 抽空", leftRatio: 0.185, topRatio: 0.22, rightRatio: 0.80, bottomRatio: 0.25, pixelToneHint: .selfTint),
            OcrTextLine(text: "看看", leftRatio: 0.185, topRatio: 0.258, rightRatio: 0.27, bottomRatio: 0.288, pixelToneHint: .selfTint),
            // Wide OTHER white bubble
            OcrTextLine(text: "太厉害啦，一个人当好几个人用", leftRatio: 0.17, topRatio: 0.34, rightRatio: 0.78, bottomRatio: 0.37, pixelToneHint: .otherTint),
            // Wide SELF green bubble #2 where line 1 has selfTint (e.g., avatar column) and line 2 is .unknown
            OcrTextLine(text: "哈哈 一个人当几个人用 累也是真", leftRatio: 0.185, topRatio: 0.43, rightRatio: 0.80, bottomRatio: 0.46, pixelToneHint: .selfTint),
            OcrTextLine(text: "的", leftRatio: 0.185, topRatio: 0.468, rightRatio: 0.23, bottomRatio: 0.498, pixelToneHint: .unknown)
        ]

        let parsed = ChatScreenshotLayoutParser.parse(tintedLines)
        XCTAssertEqual(parsed.messages.count, 3, "Expected 3 merged messages, got \(parsed.messages)")
        XCTAssertEqual(parsed.messages[0].speaker, .selfSpeaker)
        XCTAssertEqual(parsed.messages[0].text, "今天还在港岛办公室赶项目 抽空看看")
        XCTAssertEqual(parsed.messages[1].speaker, .other)
        XCTAssertEqual(parsed.messages[1].text, "太厉害啦，一个人当好几个人用")
        XCTAssertEqual(parsed.messages[2].speaker, .selfSpeaker)
        XCTAssertEqual(parsed.messages[2].text, "哈哈 一个人当几个人用 累也是真的")

        // Backward consistency: even if line 1 lost tint (.unknown) while line 2 has .selfTint
        let backwardLines: [OcrTextLine] = [
            OcrTextLine(text: "今天还在港岛办公室赶项目 抽空", leftRatio: 0.185, topRatio: 0.22, rightRatio: 0.80, bottomRatio: 0.25, pixelToneHint: .unknown),
            OcrTextLine(text: "看看", leftRatio: 0.185, topRatio: 0.258, rightRatio: 0.27, bottomRatio: 0.288, pixelToneHint: .selfTint)
        ]
        let backParsed = ChatScreenshotLayoutParser.parse(backwardLines)
        XCTAssertEqual(backParsed.messages.count, 1)
        XCTAssertEqual(backParsed.messages[0].speaker, .selfSpeaker)
        XCTAssertEqual(backParsed.messages[0].text, "今天还在港岛办公室赶项目 抽空看看")
    }

    func testScreenshotCacheGuardBlocksCrossConversationAndExpiredCaches() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_100)
        let freshEpochMs = Int64((now.timeIntervalSince1970 - 10) * 1000)
        let staleEpochMs = Int64((now.timeIntervalSince1970 - 75) * 1000)

        let chatACache = SharedScreenshotCache(
            transcript: "[对方] 昨晚加班辛苦啦",
            detectedContactName: "林溪",
            totalCharCount: 12,
            capturedAtEpochMs: freshEpochMs
        )

        // 1. Fresh unconsumed cache is valid
        XCTAssertEqual(
            ScreenshotCacheGuard.validate(cache: chatACache, currentDocumentId: "doc-A", lastConsumption: nil, now: now),
            .valid(chatACache)
        )

        // 2. Consumed in doc-A: still allowed to re-run inside doc-A, but strictly BLOCKED in doc-B!
        let consumedInA = ScreenshotConsumptionRecord(
            screenshotEpochMs: freshEpochMs,
            documentId: "doc-A",
            contactName: "林溪",
            consumedAtEpochMs: freshEpochMs + 1000
        )
        XCTAssertEqual(
            ScreenshotCacheGuard.validate(cache: chatACache, currentDocumentId: "doc-A", lastConsumption: consumedInA, now: now),
            .valid(chatACache)
        )
        XCTAssertEqual(
            ScreenshotCacheGuard.validate(cache: chatACache, currentDocumentId: "doc-B", lastConsumption: consumedInA, now: now),
            .alreadyConsumedInOtherConversation(previousContact: "林溪")
        )

        // 3. New screenshot taken in doc-B has newer epoch -> immediately valid in doc-B!
        let chatBCache = SharedScreenshotCache(
            transcript: "[对方] 方案看完了 说说想法",
            detectedContactName: "产品评审群 (4)",
            totalCharCount: 10,
            capturedAtEpochMs: freshEpochMs + 5000
        )
        XCTAssertEqual(
            ScreenshotCacheGuard.validate(cache: chatBCache, currentDocumentId: "doc-B", lastConsumption: consumedInA, now: now),
            .valid(chatBCache)
        )

        // 4. Cache older than 60s -> blocked as expired
        let expiredCache = SharedScreenshotCache(
            transcript: "[对方] 陈年旧消息",
            detectedContactName: "老友",
            totalCharCount: 8,
            capturedAtEpochMs: staleEpochMs
        )
        if case .expired(let age) = ScreenshotCacheGuard.validate(cache: expiredCache, currentDocumentId: "doc-B", lastConsumption: nil, now: now) {
            XCTAssertGreaterThan(age, 60)
        } else {
            XCTFail("Expected .expired for >60s screenshot cache")
        }

        // 5. Persistence round-trip via CueKeySharedStore atomic directory
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cuekey-consumption-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let suiteName = "cuekey.consumption.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suiteName)!
        defer { ud.removePersistentDomain(forName: suiteName) }
        let store = CueKeySharedStore(userDefaults: ud, keychainFallback: nil, ipcDirectory: tempDir)
        store.saveScreenshotConsumption(consumedInA)
        XCTAssertEqual(store.loadScreenshotConsumption(), consumedInA)
    }

    // MARK: - 14. v1.1.10 Group Pinned Announcement, Wide SELF Quote Box, Self-Last Perspective & Punctuation

    func testGroupPinnedAnnouncementAndWideSelfAttachedQuoteBox() {
        let lines: [OcrTextLine] = [
            // Status bar
            OcrTextLine(text: "09:41", leftRatio: 0.05, topRatio: 0.01, rightRatio: 0.16, bottomRatio: 0.03),
            // Group header
            OcrTextLine(text: "Slow Productivity Lab (19)", leftRatio: 0.18, topRatio: 0.055, rightRatio: 0.82, bottomRatio: 0.085),
            // WeChat pinned group announcement banner directly under nav bar (wide card ending in "...")
            OcrTextLine(
                text: "Alex: hello 各位小伙伴～！ 我想了想，还是需...",
                leftRatio: 0.07, topRatio: 0.118, rightRatio: 0.91, bottomRatio: 0.148,
                pixelToneHint: .otherTint
            ),
            // Wide right green SELF bubble on 375pt iPhone SE (leftRatio ≈ 0.18)
            OcrTextLine(
                text: "昨天睡着了，不知道在打什么了，开发者账号",
                leftRatio: 0.18, topRatio: 0.250, rightRatio: 0.81, bottomRatio: 0.278,
                pixelToneHint: .selfTint
            ),
            OcrTextLine(
                text: "没有认证被封了，要重新注册一个",
                leftRatio: 0.18, topRatio: 0.285, rightRatio: 0.72, bottomRatio: 0.312,
                pixelToneHint: .selfTint
            ),
            // Light-gray attached quote box directly below the wide SELF bubble (leftRatio ≈ 0.175, non-selfTint)
            OcrTextLine(
                text: "Alex：另外还有应用商店测试账号被限制的问题",
                leftRatio: 0.175, topRatio: 0.344, rightRatio: 0.81, bottomRatio: 0.368,
                pixelToneHint: .otherTint
            )
        ]

        let parsed = ChatScreenshotLayoutParser.parse(lines)
        XCTAssertTrue(parsed.isGroupChat)
        XCTAssertEqual(parsed.detectedContactName, "Slow Productivity Lab")
        XCTAssertFalse(parsed.formattedTranscript.contains("各位小伙伴"), "Pinned group announcement banner must be filtered out")
        XCTAssertEqual(parsed.messages.count, 1, "Attached gray quote box must merge into the parent [我] bubble; got \(parsed.formattedTranscript)")
        XCTAssertEqual(parsed.messages[0].speaker, .selfSpeaker)
        XCTAssertTrue(parsed.messages[0].text.contains("开发者账号"))
        XCTAssertTrue(parsed.messages[0].text.contains("（引用：Alex：另外还有应用商店测试账号被限制的问题）"))
        XCTAssertEqual(
            PromptBuilder.analyzeLastSpeakerState(contextText: parsed.formattedTranscript, mode: .screenshotReply),
            .selfOnly
        )
    }

    func testSelfLastPerspectiveDisplayNameAndPunctuationRules() async throws {
        // 1. analyzeLastSpeakerState covers selfOnly, selfLastAfterOther, and normal
        let selfOnlyCtx = "聊天对象：测试群\n[时间: 09:30]\n[我] 开发者账号被封了，要重新注册一个"
        XCTAssertEqual(PromptBuilder.analyzeLastSpeakerState(contextText: selfOnlyCtx, mode: .screenshotReply), .selfOnly)

        let selfLastCtx = "聊天对象：林溪\n[对方] 昨晚忙到几点？\n[我] 刚忙完准备睡了"
        XCTAssertEqual(PromptBuilder.analyzeLastSpeakerState(contextText: selfLastCtx, mode: .screenshotReply), .selfLastAfterOther)

        let normalCtx = "聊天对象：林溪\n[我] 昨晚忙到几点？\n[对方] 刚忙完"
        XCTAssertEqual(PromptBuilder.analyzeLastSpeakerState(contextText: normalCtx, mode: .screenshotReply), .normal)
        XCTAssertEqual(PromptBuilder.analyzeLastSpeakerState(contextText: selfOnlyCtx, mode: .draftCheck), .normal)

        // 2. Backward-compatible Codable decoding for SelfProfile (without displayName) and JudgeResult (without isLastMessageFromSelf)
        let oldSelfJson = Data("{\"facts\":\"程序员\",\"styleAndTaboos\":\"自然\",\"strictNoFabrication\":true}".utf8)
        let decodedSelf = try JSONDecoder().decode(SelfProfile.self, from: oldSelfJson)
        XCTAssertEqual(decodedSelf.displayName, "")
        XCTAssertEqual(decodedSelf.facts, "程序员")

        let oldJudgeJson = Data("{\"intent\":\"自然沟通\",\"confidence\":0.8,\"subtext\":\"轻松\",\"risk\":1,\"riskReason\":\"无\",\"pacing\":\"平缓接话\",\"recommendedTones\":[\"自然接话\"],\"track\":\"Track A · LLM\",\"fromCache\":false,\"riskLabel\":\"翻车风险\",\"extractedFacts\":[],\"detectedOtherLanguage\":\"ZH_CN\",\"originalGistInUiLang\":\"\"}".utf8)
        let decodedJudge = try JSONDecoder().decode(JudgeResult.self, from: oldJudgeJson)
        XCTAssertFalse(decodedJudge.isLastMessageFromSelf)

        // 3. SelfProfile.displayName injected into prompts & self-last perspective lock present
        let profile = SelfProfile(facts: "独立开发者", styleAndTaboos: "自然口语", strictNoFabrication: true, displayName: "Alex")
        let judgeUser = PromptBuilder.buildJudgeUserPrompt(
            mode: .screenshotReply,
            contextText: selfOnlyCtx,
            persona: .generic,
            selfProfile: profile,
            scenarioPack: BuiltInScenarioPacks.friends
        )
        XCTAssertTrue(judgeUser.contains("我的常用昵称 / 群名片：Alex"))
        XCTAssertTrue(judgeUser.contains("最高优先级视角锁死"))

        let draftSys = PromptBuilder.buildDraftSystemPrompt(
            selfProfile: profile,
            scenarioPack: BuiltInScenarioPacks.friends,
            replyLanguage: .zh,
            selfLastState: .selfOnly
        )
        XCTAssertTrue(draftSys.contains("严格第一人称「我」的补充/续聊"))
        XCTAssertTrue(draftSys.contains("严禁用空格代替逗号"))
        XCTAssertTrue(draftSys.contains("中文逗号「，」"))
        XCTAssertFalse(draftSys.contains("短分句优先用空格"))

        let datingDraftSys = PromptBuilder.buildDraftSystemPrompt(
            selfProfile: profile,
            scenarioPack: BuiltInScenarioPacks.dating,
            replyLanguage: .zh
        )
        XCTAssertFalse(datingDraftSys.contains("两小句用空格断句"))
        XCTAssertTrue(datingDraftSys.contains("中文逗号「，」"))

        let voiceSys = PromptBuilder.buildVoicePolishSystemPrompt(
            selfProfile: profile,
            scenarioPack: BuiltInScenarioPacks.friends,
            replyLanguage: .zh
        )
        XCTAssertTrue(voiceSys.contains("中文标点自然完整"))
        XCTAssertTrue(voiceSys.contains("严禁用空格代替逗号"))

        // 4. CandidateSanitizer & VoiceFillerCleaner preserve internal Chinese punctuation
        XCTAssertEqual(
            CandidateSanitizer.cleanReplyText("昨天睡着了，不知道在打什么，账号被封了。", scenarioPackId: BuiltInScenarioPacks.idFriends),
            "昨天睡着了，不知道在打什么，账号被封了"
        )
        XCTAssertEqual(
            VoiceFillerCleaner.clean("嗯，昨天睡着了，账号被封了，怎么办？"),
            "昨天睡着了，账号被封了，怎么办？"
        )

        // 5. Pipeline sets judge.isLastMessageFromSelf = true when last speaker is [我]
        let mockGateway = MockLlmGateway()
        let pipeline = JudgeDraftPipeline(gateway: mockGateway)
        let resp = try await pipeline.execute(
            mode: .screenshotReply,
            contextText: selfOnlyCtx,
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            config: AiConfig(),
            apiKey: "test-key",
            selfProfile: profile,
            scenarioPack: BuiltInScenarioPacks.friends
        )
        XCTAssertTrue(resp.judge.isLastMessageFromSelf)
    }

    // MARK: - 15. v1.1.11 QuickSymbolCatalog (1:1 Android Parity, Trilingual Labels & Undo Preservation)

    func testQuickSymbolCatalogCompletenessTrilingualAndUndoPreservation() {
        // 1. Symbol group exact 15 items matching Android QuickSymbolCatalog
        let expectedSymbolCommits = [
            "@", "，", "。", "？", "！", "、", "：", "；", "……", "（", "）", "「", "」", " ", "\n"
        ]
        XCTAssertEqual(QuickSymbolCatalog.items.map(\.commitText), expectedSymbolCommits)
        XCTAssertTrue(QuickSymbolCatalog.items[0].isPrimary, "@ must be marked primary for accent highlight")
        XCTAssertFalse(QuickSymbolCatalog.items[1].isPrimary)

        // 2. Numeric group exact 16 items matching Android QuickSymbolCatalog
        let expectedNumericCommits = [
            "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", ".", ":", "-", "+", " ", "\n"
        ]
        XCTAssertEqual(QuickSymbolCatalog.numericItems.map(\.commitText), expectedNumericCommits)

        // 3. Mode toggle & trilingual labels
        XCTAssertEqual(QuickSymbolCatalog.toggledMode(from: .symbols), .numeric)
        XCTAssertEqual(QuickSymbolCatalog.toggledMode(from: .numeric), .symbols)

        let zhCN = CueKeyStrings.forLanguage(.zhCN)
        let zhHK = CueKeyStrings.forLanguage(.zhHK)
        let en = CueKeyStrings.forLanguage(.en)

        XCTAssertEqual(zhCN.btnQuickSymbol, "@符")
        XCTAssertEqual(zhHK.btnQuickSymbol, "@符")
        XCTAssertEqual(en.btnQuickSymbol, "@#")
        XCTAssertEqual(QuickSymbolCatalog.modeSwitchTitle(for: .symbols, strings: zhCN), "123")
        XCTAssertEqual(QuickSymbolCatalog.modeSwitchTitle(for: .numeric, strings: zhCN), "@符")
        XCTAssertEqual(QuickSymbolCatalog.modeSwitchTitle(for: .numeric, strings: en), "@#")

        let spaceItem = QuickSymbolCatalog.items.first { $0.kind == .space }!
        let newlineItem = QuickSymbolCatalog.items.first { $0.kind == .newline }!
        XCTAssertEqual(spaceItem.localizedLabel(using: zhCN), "空格")
        XCTAssertEqual(spaceItem.localizedLabel(using: en), "Space")
        XCTAssertEqual(newlineItem.localizedLabel(using: zhCN), "换行")
        XCTAssertEqual(newlineItem.localizedLabel(using: zhHK), "換行")
        XCTAssertEqual(newlineItem.localizedLabel(using: en), "Return")

        // 4. Undo buffer preservation: committing quick symbols NEVER modifies undoInsertedLengths
        var undoStack: [Int] = [12, 8]
        var inserted: [String] = []
        QuickSymbolCatalog.commitPreservingUndoState(
            item: QuickSymbolCatalog.items[0],
            undoInsertedLengths: &undoStack
        ) { inserted.append($0) }
        QuickSymbolCatalog.commitPreservingUndoState(
            item: QuickSymbolCatalog.numericItems[0],
            undoInsertedLengths: &undoStack
        ) { inserted.append($0) }

        XCTAssertEqual(inserted, ["@", "1"])
        XCTAssertEqual(undoStack, [12, 8], "Quick symbol commits must NEVER overwrite or push onto the candidate undo buffer")
    }

    // MARK: - 16. v1.1.12 Screenshot-in-Screenshot Micro-Text Filter, Noise Guard & LiveSnapshot Heartbeat

    func testScreenshotInScreenshotMicroTextStickerNoiseAndLiveSnapshotGuard() {
        // 1. Noise fragment classifier rejects sticker/screenshot shards while keeping valid short Chinese/English replies
        for bad in ["小）", "）", "（", "(a", "1)", "Z", "z", "zz", "ZZZ", "x", "…", "···", "  ", "[图片]"] {
            XCTAssertTrue(ChatScreenshotLayoutParser.isOcrNoiseFragment(bad), "Expected '\(bad)' to be classified as OCR noise")
        }
        for good in ["好", "嗯", "晚安", "ok", "好？", "嗯！", "在吗？", "嗯嗯，那我睡了，你也早点休息", "123"] {
            XCTAssertFalse(ChatScreenshotLayoutParser.isOcrNoiseFragment(good), "Valid reply '\(good)' must NOT be rejected as noise")
        }

        // 2. Screenshot-in-screenshot micro-text + sticker noise scenario (Bug 3 reproduction)
        let lines: [OcrTextLine] = [
            OcrTextLine(text: "09:41", leftRatio: 0.05, topRatio: 0.01, rightRatio: 0.16, bottomRatio: 0.03),
            OcrTextLine(text: "林溪", leftRatio: 0.44, topRatio: 0.055, rightRatio: 0.56, bottomRatio: 0.082),
            // Real OTHER bubble (normal 0.028 height)
            OcrTextLine(text: "嗯嗯，那我睡了，你也早点休息", leftRatio: 0.16, topRatio: 0.14, rightRatio: 0.72, bottomRatio: 0.168, pixelToneHint: .otherTint),
            // Sleep sticker noise: giant art word + ZZZ + tiny stray shard
            OcrTextLine(text: "晚安", leftRatio: 0.18, topRatio: 0.19, rightRatio: 0.34, bottomRatio: 0.265, pixelToneHint: .unknown),
            OcrTextLine(text: "ZZZ", leftRatio: 0.36, topRatio: 0.20, rightRatio: 0.42, bottomRatio: 0.214, pixelToneHint: .unknown),
            // Embedded phone screenshot inside a SELF image bubble (dense micro-text 0.010-0.012 height)
            OcrTextLine(text: "Orca Mobile Workspace", leftRatio: 0.48, topRatio: 0.300, rightRatio: 0.78, bottomRatio: 0.311, pixelToneHint: .otherTint),
            OcrTextLine(text: "Session Status Running", leftRatio: 0.48, topRatio: 0.318, rightRatio: 0.76, bottomRatio: 0.329, pixelToneHint: .otherTint),
            OcrTextLine(text: "Build 14 Uploaded", leftRatio: 0.48, topRatio: 0.336, rightRatio: 0.74, bottomRatio: 0.347, pixelToneHint: .otherTint),
            OcrTextLine(text: "小）", leftRatio: 0.52, topRatio: 0.390, rightRatio: 0.57, bottomRatio: 0.402, pixelToneHint: .otherTint),
            // Real SELF green bubble (normal 0.028 height)
            OcrTextLine(text: "早上好，你的设备是什么型号的？", leftRatio: 0.22, topRatio: 0.52, rightRatio: 0.84, bottomRatio: 0.548, pixelToneHint: .selfTint)
        ]

        let parsed = ChatScreenshotLayoutParser.parse(lines)
        XCTAssertEqual(parsed.latestOtherMessages, ["嗯嗯，那我睡了，你也早点休息"])
        XCTAssertFalse(parsed.formattedTranscript.contains("小）"), "Isolated micro-text shard '小）' must never leak")
        XCTAssertFalse(parsed.formattedTranscript.contains("ZZZ"), "Sticker noise 'ZZZ' must never leak")
        XCTAssertFalse(parsed.formattedTranscript.contains("Orca Mobile"), "Screenshot-in-screenshot micro-text must collapse into [图片]")
        XCTAssertTrue(parsed.messages.contains { $0.speaker == .selfSpeaker && $0.text.contains("早上好") })

        // 3. LiveScreenSnapshot safety net filters legacy noise and respects stopped/zero heartbeat
        let noisyLive = LiveScreenSnapshot(
            isBroadcasting: true,
            heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            updatedAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            recentOtherMessages: ["嗯嗯，那我睡了", "小）", "ZZZ"]
        )
        XCTAssertEqual(noisyLive.latestOtherMessage, "嗯嗯，那我睡了")
        XCTAssertTrue(noisyLive.isHeartbeatAlive())

        var stoppedLive = noisyLive
        stoppedLive.isBroadcastActive = false
        XCTAssertFalse(stoppedLive.isHeartbeatAlive(), "Stopped broadcast must NEVER report alive heartbeat")

        let zeroHeartbeat = LiveScreenSnapshot(isBroadcasting: true, heartbeatAtEpochMs: 0, recentOtherMessages: ["你好"])
        XCTAssertFalse(zeroHeartbeat.isHeartbeatAlive(), "Zero heartbeat epoch must NEVER report alive")
    }

    func testRound2GuardrailsLruCacheAndCrossLingualExpansion() {
        // 1. JudgeCache bounded LRU eviction
        var fakeNow = Date(timeIntervalSince1970: 1_767_200_000)
        let cache = JudgeCache(ttlSeconds: 300, maxEntries: 3, nowProvider: { fakeNow })
        let baseJudge = JudgeResult(intent: "分享日常", confidence: 0.9, subtext: "s", risk: 1, riskReason: "r", pacing: "轻松接话", recommendedTones: [])
        for i in 1...4 {
            fakeNow = fakeNow.addingTimeInterval(1)
            cache.put("k\(i)", result: baseJudge)
        }
        XCTAssertEqual(cache.count(), 3, "JudgeCache must enforce maxEntries LRU cap")
        XCTAssertNil(cache.get("k1"), "Oldest entry k1 must be evicted")
        XCTAssertNotNil(cache.get("k4"))

        // 2. CandidateSanitizer.applyGuardrails: deprioritizes ungrounded excuse fabrication & caps dating questions
        let raw = [
            ReplyCandidate(text: "今晚得赶工，明天晚上有空😂", fitScore: 95, angle: "改期"),
            ReplyCandidate(text: "周四晚上可以啊，你想看哪个展？", fitScore: 90, angle: "自然承接"),
            ReplyCandidate(text: "你几点下班？", fitScore: 88, angle: "追问")
        ]
        let guarded = CandidateSanitizer.applyGuardrails(
            raw,
            contextText: "[对方] 周四晚上想去看展，你那边方便一起去吗",
            selfProfile: SelfProfile(facts: "在上海工作", strictNoFabrication: true),
            scenarioPackId: BuiltInScenarioPacks.idDating
        )
        XCTAssertTrue(guarded.first?.text.contains("看哪个展") == true, "Grounded reply must outrank fabricated excuse '赶工'")
        let qCount = guarded.filter { $0.text.hasSuffix("？") || $0.text.hasSuffix("?") }.count
        XCTAssertLessThanOrEqual(qCount, 1, "Dating scenario must cap trailing questions to <= 1")
        XCTAssertFalse(guarded.contains { $0.text.contains("😂") }, "Default AI emojis not in context must be stripped")

        // 3. CrossLingualResolver expanded JA/KO/FR support
        XCTAssertEqual(CrossLingualResolver.normalizeLanguageCode("JA"), "JA")
        XCTAssertEqual(CrossLingualResolver.normalizeLanguageCode("日语"), "JA")
        XCTAssertTrue(CrossLingualResolver.shouldDisplayOriginalGist(detectedOtherLanguage: "JA", originalGistInUiLang: "对方问周末要不要喝咖啡", uiLanguage: .zhCN))
    }

    func testRound3DraftPulseSanitizerPrefixAndDynamicForeignLanguage() {
        // 1. DraftPulseAnalyzer: PII, chasing, workplace over-promise, late-night essay, calm draft
        let pii = DraftPulseAnalyzer.analyze(draft: "我手机号是 13812345678 联系我")
        XCTAssertEqual(pii?.severity, .privacyAlert)

        let chasing = DraftPulseAnalyzer.analyze(draft: "你明天到底几点有空啊，怎么一直不回我消息")
        XCTAssertEqual(chasing?.severity, .cautionAmber)
        XCTAssertEqual(chasing?.shortTitle, "语气偏冲 · 可软化")

        let overPromise = DraftPulseAnalyzer.analyze(draft: "放心吧这个需求明天一定能上线，出事我负责")
        XCTAssertEqual(overPromise?.severity, .cautionAmber)
        XCTAssertEqual(overPromise?.shortTitle, "含绝对承诺 · 留余地")

        var lateComponents = DateComponents(year: 2026, month: 6, day: 15, hour: 1, minute: 30)
        lateComponents.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let lateNight = cal.date(from: lateComponents)!
        let essay = DraftPulseAnalyzer.analyze(
            draft: "其实我今天一直觉得很委屈，也不知道该怎么跟你说才好，总感觉你最近对我态度变淡了很多，我一直在等你的消息。",
            now: lateNight,
            calendar: cal
        )
        XCTAssertEqual(essay?.severity, .cautionAmber)
        XCTAssertEqual(essay?.shortTitle, "深夜长文 · 宜克制")

        let calm = DraftPulseAnalyzer.analyze(draft: "周四晚上我正好有空，一起去看看展")
        XCTAssertEqual(calm?.severity, .calmInfo)

        XCTAssertNil(DraftPulseAnalyzer.analyze(draft: "好的"))

        // 2. CandidateSanitizer leading blacklist stripping + smart Dating question cap
        let prefixRaw = [
            ReplyCandidate(text: "行啊，周四晚上顺路去看看", fitScore: 92, angle: "自然接球"),
            ReplyCandidate(text: "确实，那家展听说人不少", fitScore: 88, angle: "顺势聊"),
            ReplyCandidate(text: "好呀，几点方便？", fitScore: 85, angle: "轻快确认"),
            ReplyCandidate(text: "你下班早吗？", fitScore: 80, angle: "追问")
        ]
        let cleaned = CandidateSanitizer.applyGuardrails(
            prefixRaw,
            contextText: "[对方] 这周想去看展，但怕人太多",
            selfProfile: SelfProfile(),
            scenarioPackId: BuiltInScenarioPacks.idDating
        )
        XCTAssertFalse(cleaned.contains { $0.text.hasPrefix("行啊，") || $0.text.hasPrefix("确实，") })
        let trailingQs = cleaned.filter { $0.text.hasSuffix("？") || $0.text.hasSuffix("?") }
        XCTAssertLessThanOrEqual(trailingQs.count, 1)
        // Ensure no mangled question ending with bare "吗"
        XCTAssertFalse(cleaned.contains { $0.text.hasSuffix("吗") })

        // 3. CrossLingualResolver dynamic JA/KO follow + mother-tongue backTranslation
        let jaPrompt = PromptBuilder.buildDraftSystemPrompt(
            selfProfile: SelfProfile(),
            scenarioPack: BuiltInScenarioPacks.friends,
            replyLanguage: .auto,
            uiLanguage: .zhCN,
            requireBackTranslation: true,
            dynamicForeignLanguageOverride: CrossLingualResolver.dynamicForeignLanguageName(for: "JA")
        )
        XCTAssertTrue(jaPrompt.contains("日语") || jaPrompt.contains("Japanese"), "Auto mode with JA context must instruct Japanese reply")
        XCTAssertTrue(jaPrompt.contains("backTranslation"), "Auto mode with JA context must require mother-tongue backTranslation")
        XCTAssertTrue(
            CrossLingualResolver.needsBackTranslation(
                targetReplyLanguage: .auto,
                uiLanguage: .zhCN,
                detectedOtherLanguage: "JA",
                configuredReplyLanguage: .auto
            )
        )

        // 4. AiConfig default fallbackTextModel enabled out-of-the-box
        XCTAssertEqual(AiConfig().fallbackTextModel, AiConfig.defaultFallbackTextModel)
    }

    func testRound4MultilingualDraftPulseWorkplaceNoReplyAndAskAiDeAiRules() {
        // 1. DraftPulseAnalyzer catches hyphenated / spaced / HK / US PII numbers
        XCTAssertEqual(DraftPulseAnalyzer.analyze(draft: "电话发你 138-1234-5678 方便打")?.severity, .privacyAlert)
        XCTAssertEqual(DraftPulseAnalyzer.analyze(draft: "call me +852 9123 4567 later")?.severity, .privacyAlert)
        XCTAssertEqual(DraftPulseAnalyzer.analyze(draft: "my number +1 (415) 555-0199")?.severity, .privacyAlert)

        // 2. DraftPulseAnalyzer does NOT false-positive on happy enthusiastic "哈哈真的吗？？"
        let happy = DraftPulseAnalyzer.analyze(draft: "哈哈真的吗？？我也想去！！")
        XCTAssertEqual(happy?.severity, .calmInfo, "Happy enthusiastic message must NOT trigger cautionAmber")

        // 3. DraftPulseAnalyzer catches English & Cantonese chasing / over-promise
        XCTAssertEqual(DraftPulseAnalyzer.analyze(draft: "why aren't you replying to my message")?.severity, .cautionAmber)
        XCTAssertEqual(DraftPulseAnalyzer.analyze(draft: "做咩唔覆我消息啊")?.severity, .cautionAmber)
        XCTAssertEqual(DraftPulseAnalyzer.analyze(draft: "I guarantee it will ship by Friday")?.severity, .cautionAmber)

        // 4. NoReplyAdvisor now supports Workplace scenario ("客套寒暄" + "稳妥同步" / "留痕缓处理")
        let workJudge = JudgeResult(
            intent: "客套寒暄",
            confidence: 0.91,
            subtext: "同事确认收到，无需追问",
            risk: 1,
            riskReason: "重复回复反而打扰",
            pacing: "稳妥同步",
            recommendedTones: ["稳妥确认"]
        )
        XCTAssertEqual(
            NoReplyAdvisor.evaluate(judge: workJudge, contextText: "[对方] 收到，辛苦了", mode: .screenshotReply),
            NoReplyAdvisor.noReplyHintText
        )
        XCTAssertEqual(
            NoReplyAdvisor.evaluate(judge: workJudge, contextText: "[对方] Got it, thanks!", mode: .screenshotReply),
            NoReplyAdvisor.noReplyHintText
        )

        // 5. AskAiSession system prompt enforces anti-AI-flavor texting guidelines
        let askPrompt = AskAiSession.buildSystemPrompt()
        XCTAssertTrue(askPrompt.contains("禁止感叹号宣发腔"))
        XCTAssertTrue(askPrompt.contains("咱们"))
    }

    // MARK: - CUEKEY-2 Automotive Center-Console 3-Physical-Key Dashboard Policy & Trilingual Audit

    func testCueKey2DashboardPolicyThreePrimaryKeysDrawerAndTrilingualStrings() {
        // 1. Exactly 3 high-frequency deterministic physical keys on first screen
        XCTAssertEqual(KeyboardDashboardPolicy.primaryPhysicalKeys.count, 3)
        XCTAssertEqual(
            KeyboardDashboardPolicy.primaryPhysicalKeys,
            [.readScreen, .holdToTalkVoice, .tapCandidateInsert]
        )

        // 2. Secondary drawer defaults to collapsed & auto-collapses on conversation switch
        XCTAssertFalse(KeyboardDashboardPolicy.defaultToolsDrawerExpanded)
        XCTAssertTrue(KeyboardDashboardPolicy.autoCollapseDrawerOnDocumentSwitch)

        // 3. All low-frequency / advanced controls remain 100% reachable in secondary drawer
        XCTAssertTrue(KeyboardDashboardPolicy.secondaryDrawerControls.contains(.scenarioAndPersonaPicker))
        XCTAssertTrue(KeyboardDashboardPolicy.secondaryDrawerControls.contains(.profileCreateOrManage))
        XCTAssertTrue(KeyboardDashboardPolicy.secondaryDrawerControls.contains(.voiceModeDirectOrPolish))
        XCTAssertTrue(KeyboardDashboardPolicy.secondaryDrawerControls.contains(.screenshotEngineOcrOrVL))
        XCTAssertTrue(KeyboardDashboardPolicy.secondaryDrawerControls.contains(.candidateRefineAndCustomEdit))

        // 4. Contextual Clear button hides in clean Idle, shows in Result / active Ask AI
        XCTAssertFalse(KeyboardDashboardPolicy.shouldShowClearButton(isIdle: true, isAskAi: false, askAiTurnCount: 0))
        XCTAssertTrue(KeyboardDashboardPolicy.shouldShowClearButton(isIdle: false, isAskAi: false, askAiTurnCount: 0))
        XCTAssertFalse(KeyboardDashboardPolicy.shouldShowClearButton(isIdle: true, isAskAi: true, askAiTurnCount: 0))
        XCTAssertTrue(KeyboardDashboardPolicy.shouldShowClearButton(isIdle: true, isAskAi: true, askAiTurnCount: 1))

        // 5. Draft Pulse surfaces on-demand ONLY when a real risk signal exists
        XCTAssertFalse(KeyboardDashboardPolicy.shouldShowDraftPulseAlert(signal: nil))
        let piiSignal = DraftPulseAnalyzer.analyze(draft: "我的手机号 138-1234-5678 发你")
        XCTAssertTrue(KeyboardDashboardPolicy.shouldShowDraftPulseAlert(signal: piiSignal))

        // 6. Trilingual strings audit (zh-CN / zh-HK / en): non-empty & compact enough for 375pt width
        let now = Date(timeIntervalSince1970: 1_767_200_100)
        let freshCache = SharedScreenshotCache(
            transcript: "[对方] 周末一起喝咖啡吗",
            detectedContactName: "林溪",
            totalCharCount: 18,
            capturedAtEpochMs: Int64((now.timeIntervalSince1970 - 12) * 1000)
        )
        for lang in AppLanguage.allCases {
            let s = CueKeyStrings.forLanguage(lang)
            XCTAssertFalse(s.toolsDrawerExpand.isEmpty)
            XCTAssertFalse(s.toolsDrawerCollapse.isEmpty)
            XCTAssertFalse(s.primaryReadScreenTitle.isEmpty)
            XCTAssertFalse(s.primaryCandidateSlotTitle.isEmpty)
            XCTAssertFalse(s.drawerVoiceDirect.isEmpty)
            XCTAssertFalse(s.drawerVoicePolish.isEmpty)
            XCTAssertFalse(s.drawerEngineOcr.isEmpty)
            XCTAssertFalse(s.drawerEngineVl.isEmpty)
            XCTAssertFalse(s.drawerManageProfiles.isEmpty)
            XCTAssertFalse(s.drawerCustomRefineBtn.isEmpty)
            XCTAssertTrue(s.formatQuickCreateProfile(name: "林溪").contains("林溪"))

            // Compact 3-column 375pt drawer chip labels must stay <= 12 chars so they never overflow
            XCTAssertLessThanOrEqual(s.toolsDrawerExpand.count, 8, "\(lang): toolsDrawerExpand too wide")
            XCTAssertLessThanOrEqual(s.toolsDrawerCollapse.count, 8, "\(lang): toolsDrawerCollapse too wide")
            XCTAssertLessThanOrEqual(s.drawerVoiceDirect.count, 10, "\(lang): drawerVoiceDirect too wide")
            XCTAssertLessThanOrEqual(s.drawerVoicePolish.count, 10, "\(lang): drawerVoicePolish too wide")
            XCTAssertLessThanOrEqual(s.drawerEngineOcr.count, 10, "\(lang): drawerEngineOcr too wide")
            XCTAssertLessThanOrEqual(s.drawerEngineVl.count, 10, "\(lang): drawerEngineVl too wide")
            XCTAssertLessThanOrEqual(s.actionDraftCheckShort.count, 12, "\(lang): actionDraftCheckShort too wide")
            XCTAssertLessThanOrEqual(s.actionIcebreakerShort.count, 12, "\(lang): actionIcebreakerShort too wide")

            // Read-screen status presentation preserves fresh ready, live broadcast, and anti-crosstalk alerts
            let livePres = KeyboardDashboardPolicy.resolveReadScreenPresentation(
                liveAlive: true,
                liveCapturedCount: 2,
                shotValidation: .missing,
                language: lang,
                strings: s,
                now: now
            )
            XCTAssertEqual(livePres.badge, .ready)
            XCTAssertTrue(livePres.isHighlighted)

            let validPres = KeyboardDashboardPolicy.resolveReadScreenPresentation(
                liveAlive: false,
                liveCapturedCount: 0,
                shotValidation: .valid(freshCache),
                language: lang,
                strings: s,
                now: now
            )
            XCTAssertEqual(validPres.badge, .ready)
            XCTAssertTrue(validPres.isHighlighted)
            XCTAssertTrue(validPres.subtitle.contains("林溪"))

            let crossChatPres = KeyboardDashboardPolicy.resolveReadScreenPresentation(
                liveAlive: false,
                liveCapturedCount: 0,
                shotValidation: .alreadyConsumedInOtherConversation(previousContact: "林溪"),
                language: lang,
                strings: s,
                now: now
            )
            XCTAssertEqual(crossChatPres.badge, .crossChatAlert)
            XCTAssertFalse(crossChatPres.isHighlighted)

            let expiredPres = KeyboardDashboardPolicy.resolveReadScreenPresentation(
                liveAlive: false,
                liveCapturedCount: 0,
                shotValidation: .expired(ageSeconds: 90),
                language: lang,
                strings: s,
                now: now
            )
            XCTAssertEqual(expiredPres.badge, .expiredAlert)
            XCTAssertFalse(expiredPres.isHighlighted)

            // CUEKEY-5 blind-audit regression checks: trilingual toast/loading strings & ReplyLanguage badges
            XCTAssertTrue(s.formatProfileCreatedToast(name: "林溪").contains("林溪"))
            XCTAssertTrue(s.formatLoadingRefining(label: s.drawerCustomRefineBtn).contains(s.drawerCustomRefineBtn))
            for replyLang in ReplyLanguage.allCases {
                let badge = replyLang.shortBadge(for: lang)
                XCTAssertFalse(badge.isEmpty)
                XCTAssertLessThanOrEqual(badge.count, 4, "\(lang)/\(replyLang) shortBadge too wide: \(badge)")
            }
        }

        // English singular vs plural live captured count & non-mixed ReplyLanguage badges
        let enStrings = CueKeyStrings.forLanguage(.en)
        let enSingleLive = KeyboardDashboardPolicy.resolveReadScreenPresentation(
            liveAlive: true,
            liveCapturedCount: 1,
            shotValidation: .missing,
            language: .en,
            strings: enStrings,
            now: now
        )
        XCTAssertEqual(enSingleLive.subtitle, "Live · 1 msg captured")
        XCTAssertEqual(ReplyLanguage.auto.shortBadge(for: .en), "Auto")
        XCTAssertEqual(ReplyLanguage.auto.shortBadge(for: .zhHK), "自動")
        XCTAssertEqual(ReplyLanguage.zhHK.shortBadge(for: .zhHK), "粵")

        // State-machine guards verified by blind audit (CUEKEY-5):
        // 1) Collapsing tools drawer clears expanded per-card refine state
        XCTAssertTrue(KeyboardDashboardPolicy.shouldClearExpandedRefine(drawerExpanded: false))
        XCTAssertFalse(KeyboardDashboardPolicy.shouldClearExpandedRefine(drawerExpanded: true))

        // 2) Voice mode toggle blocked while recording or processing
        XCTAssertTrue(KeyboardDashboardPolicy.canToggleVoiceMode(isRecording: false, isProcessing: false))
        XCTAssertFalse(KeyboardDashboardPolicy.canToggleVoiceMode(isRecording: true, isProcessing: false))
        XCTAssertFalse(KeyboardDashboardPolicy.canToggleVoiceMode(isRecording: false, isProcessing: true))

        // 3) Compact 375pt live Draft Pulse dense-mode transitions re-render cleanly unless holding voice
        XCTAssertTrue(KeyboardDashboardPolicy.shouldReRenderOnDraftPulseVisibilityChange(
            isCompactScreen: true,
            wasDenseCompact: false,
            nowDenseCompact: true,
            isHoldingVoiceButton: false
        ))
        XCTAssertFalse(KeyboardDashboardPolicy.shouldReRenderOnDraftPulseVisibilityChange(
            isCompactScreen: true,
            wasDenseCompact: false,
            nowDenseCompact: true,
            isHoldingVoiceButton: true
        ))
        XCTAssertFalse(KeyboardDashboardPolicy.shouldReRenderOnDraftPulseVisibilityChange(
            isCompactScreen: false,
            wasDenseCompact: false,
            nowDenseCompact: false,
            isHoldingVoiceButton: false
        ))
    }

    // MARK: - CUEKEY-6: API Key Light Mode Masked Display & Keyboard Toolbar Done Title

    func testApiKeyMaskedDisplayAndOverlayVisibilityPolicy() {
        // Empty / whitespace keys stay empty and never trigger masked overlay
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay(""), "")
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay("   \n\t  "), "")
        XCTAssertFalse(CueKeyFormatter.shouldShowMaskedApiKeyOverlay(rawKey: "", isRevealed: false, isFocused: false))
        XCTAssertFalse(CueKeyFormatter.shouldShowMaskedApiKeyOverlay(rawKey: "  \n ", isRevealed: false, isFocused: false))

        // Short keys (1...4 chars) mask completely without exposing plaintext
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay("a"), "••••")
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay("abcd"), "••••")

        // Medium keys (5...9 chars) preserve 2-char prefix & 2-char suffix
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay("12345"), "12••••45")
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay("ab12345cd"), "ab••••cd")

        // Standard API key (>= 10 chars, dynamically built to avoid CI secret-scan false positives)
        let syntheticSkKey = ["sk", "-", String(repeating: "a", count: 14), "9f2e"].joined()
        let maskedSk = CueKeyFormatter.maskedApiKeyDisplay("  \(syntheticSkKey)\n")
        XCTAssertEqual(maskedSk, "sk-••••••9f2e")
        XCTAssertFalse(maskedSk.contains("aaaa"), "Masked display must never expose middle secret characters")

        let syntheticOtherKey = ["tok", String(repeating: "z", count: 12), "7890"].joined()
        XCTAssertEqual(CueKeyFormatter.maskedApiKeyDisplay(syntheticOtherKey), "tok••••••7890")

        // Overlay state matrix: visible ONLY when non-empty, hidden, and unfocused
        XCTAssertTrue(CueKeyFormatter.shouldShowMaskedApiKeyOverlay(rawKey: syntheticSkKey, isRevealed: false, isFocused: false))
        XCTAssertFalse(CueKeyFormatter.shouldShowMaskedApiKeyOverlay(rawKey: syntheticSkKey, isRevealed: true, isFocused: false))
        XCTAssertFalse(CueKeyFormatter.shouldShowMaskedApiKeyOverlay(rawKey: syntheticSkKey, isRevealed: false, isFocused: true))
        XCTAssertFalse(CueKeyFormatter.shouldShowMaskedApiKeyOverlay(rawKey: syntheticSkKey, isRevealed: true, isFocused: true))

        // Localized keyboard toolbar Done button titles
        XCTAssertEqual(CueKeyFormatter.keyboardDoneTitle(for: .zhCN), "完成")
        XCTAssertEqual(CueKeyFormatter.keyboardDoneTitle(for: .zhHK), "完成")
        XCTAssertEqual(CueKeyFormatter.keyboardDoneTitle(for: .en), "Done")
    }

    // MARK: - CUEKEY-7: Cross-Process Shortcut Cache Bridge, Keychain Group Validation & Full Access Guards

    func testCueKey7CrossProcessTripleChannelShortcutCacheBridgeAndSplitBrainRecovery() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let dirApp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey7AppIPC-\(UUID().uuidString)", isDirectory: true)
        let dirBrokenFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey7BrokenFile-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dirApp)
            try? FileManager.default.removeItem(at: dirBrokenFile)
        }
        // Create a regular file at dirBrokenFile so creating/writing inside it as a directory fails.
        FileManager.default.createFile(atPath: dirBrokenFile.path, contents: Data("blocker".utf8))

        let suiteApp = "chat.jiaqi.cuekey.test.app.\(UUID().uuidString)"
        let suiteKeyboard = "chat.jiaqi.cuekey.test.kb.\(UUID().uuidString)"
        let udApp = UserDefaults(suiteName: suiteApp)!
        let udKeyboard = UserDefaults(suiteName: suiteKeyboard)!
        defer {
            udApp.removePersistentDomain(forName: suiteApp)
            udKeyboard.removePersistentDomain(forName: suiteKeyboard)
        }

        let sharedMirror = InMemorySharedKeyValueMirror()

        // Scenario 1: Split-brain App Group (Main App has App Group container dirApp, Keyboard has nil container & isolated defaults)
        let appStore = CueKeySharedStore(
            userDefaults: udApp,
            keychainFallback: nil,
            ipcDirectory: dirApp,
            sharedMirror: sharedMirror
        )
        let keyboardStoreSplitBrain = CueKeySharedStore(
            userDefaults: udKeyboard,
            keychainFallback: nil,
            ipcDirectory: nil,
            sharedMirror: sharedMirror
        )

        let shot80 = SharedScreenshotCache(
            transcript: "[对方] 今晚八点要不要一起去吃那家新开的日料，我刚看排队的人不多",
            detectedContactName: nil,
            totalCharCount: 80,
            capturedAtEpochMs: nowMs - 7_000,
            sourceLabel: "Shortcuts"
        )
        appStore.saveScreenshotCache(shot80, notify: false)

        // Main App sees 80-char cache AND Keyboard (even without App Group atomic dir) MUST also read it via shared mirror!
        XCTAssertEqual(appStore.loadScreenshotCache()?.totalCharCount, 80)
        let kbLoaded = keyboardStoreSplitBrain.loadScreenshotCache()
        XCTAssertEqual(kbLoaded?.totalCharCount, 80)
        XCTAssertEqual(kbLoaded?.transcript, shot80.transcript)

        // Validation in Keyboard MUST be .valid (never .missing!)
        let validation = ScreenshotCacheGuard.validate(
            cache: kbLoaded,
            currentDocumentId: "whatsapp-doc-1",
            lastConsumption: keyboardStoreSplitBrain.loadScreenshotConsumption(),
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )
        XCTAssertEqual(validation, .valid(shot80))

        // Scenario 2: Atomic file write failure (unwritable path) still bridges via UserDefaults & shared mirror
        let brokenAtomicAppStore = CueKeySharedStore(
            userDefaults: udApp,
            keychainFallback: nil,
            ipcDirectory: dirBrokenFile,
            sharedMirror: sharedMirror
        )
        let newerShot = SharedScreenshotCache(
            transcript: "[对方] 我已经到楼下了，你下来吧",
            detectedContactName: "林晚",
            totalCharCount: 18,
            capturedAtEpochMs: nowMs - 2_000,
            sourceLabel: "Shortcuts"
        )
        brokenAtomicAppStore.saveScreenshotCache(newerShot, notify: false)

        // Scenario 3: Newest-timestamp reconciliation across backends
        // dirApp still holds older shot80 (t - 7s), while udApp & sharedMirror hold newerShot (t - 2s) -> freshest MUST win!
        XCTAssertEqual(appStore.loadScreenshotCache()?.capturedAtEpochMs, newerShot.capturedAtEpochMs)
        XCTAssertEqual(appStore.loadScreenshotCache()?.detectedContactName, "林晚")
        XCTAssertEqual(keyboardStoreSplitBrain.loadScreenshotCache()?.capturedAtEpochMs, newerShot.capturedAtEpochMs)

        // Scenario 4: clearScreenshotCache removes from ALL 3 channels (atomic + defaults + mirror) so stale data never resurrects
        appStore.clearScreenshotCache()
        XCTAssertNil(appStore.loadScreenshotCache())
        XCTAssertNil(keyboardStoreSplitBrain.loadScreenshotCache())
    }

    func testCueKey7DynamicAppGroupContainerReProbeAfterLateMount() {
        let lateContainerDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey7LateMount-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: lateContainerDir) }

        let suite = "chat.jiaqi.cuekey.test.latemount.\(UUID().uuidString)"
        let cleanupDefaults = UserDefaults(suiteName: suite)
        defer { cleanupDefaults?.removePersistentDomain(forName: suite) }

        let mountedBox = LockedBox<URL?>(nil)
        let emptyMirror = InMemorySharedKeyValueMirror()

        // Simulate Keyboard extension initialized BEFORE App Group container is mounted
        let kbStore = CueKeySharedStore(
            suiteName: suite,
            containerURLProvider: { _ in mountedBox.value },
            sharedMirror: emptyMirror
        )
        XCTAssertFalse(kbStore.isAppGroupAvailable)
        XCTAssertNil(kbStore.loadScreenshotCache())

        // Main App writes directly to the App Group container's CueKeyIPC directory
        let ipcDir = lateContainerDir.appendingPathComponent("CueKeyIPC", isDirectory: true)
        let appAtomic = CueKeyAtomicFileStore(baseDirectory: ipcDir)
        let fresh = SharedScreenshotCache(
            transcript: "[对方] 刚发的截图你收到了吗",
            detectedContactName: "好友",
            totalCharCount: 15,
            capturedAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000) - 3_000
        )
        XCTAssertTrue(appAtomic.write(fresh, fileName: "screenshot_cache.json"))

        // Once App Group container becomes available, kbStore self-heals on next read without recreation!
        mountedBox.value = lateContainerDir
        XCTAssertTrue(kbStore.isAppGroupAvailable)
        XCTAssertEqual(kbStore.loadScreenshotCache()?.transcript, fresh.transcript)
    }

    func testCueKey7KeychainAccessGroupValidationRejectsUnprefixedInfoPlistValue() {
        // Unexpanded or empty-prefix Info.plist values (e.g. broken $(AppIdentifierPrefix)) MUST return nil
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup(nil))
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup(""))
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup("chat.jiaqi.cuekey.shared"))
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup(".chat.jiaqi.cuekey.shared"))
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup("$(AppIdentifierPrefix)chat.jiaqi.cuekey.shared"))
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup("$(DEVELOPMENT_TEAM).chat.jiaqi.cuekey.shared"))
        XCTAssertNil(CueKeyConstants.normalizeKeychainAccessGroup("abcde12345.chat.jiaqi.cuekey.shared"))

        // Valid 10-char Apple Team ID prefix + suffix MUST pass
        XCTAssertEqual(
            CueKeyConstants.normalizeKeychainAccessGroup("A1B2C3D4E5.chat.jiaqi.cuekey.shared"),
            "A1B2C3D4E5.chat.jiaqi.cuekey.shared"
        )
    }

    func testCueKey7NoFullAccessPresentationAnd3KeyLayoutCopy() {
        for lang in AppLanguage.allCases {
            let pack = CueKeyStrings.forLanguage(lang)

            // No Full Access presentation on Physical Key ① must surface explicit auth alert, never idle/missing
            let noAccessPres = KeyboardDashboardPolicy.resolveReadScreenPresentation(
                liveAlive: false,
                liveCapturedCount: 0,
                shotValidation: .missing,
                language: lang,
                strings: pack,
                hasFullAccess: false
            )
            XCTAssertEqual(noAccessPres.badge, .noFullAccessAlert)
            XCTAssertEqual(noAccessPres.subtitle, pack.primaryReadScreenNoFullAccessSub)
            XCTAssertFalse(noAccessPres.isHighlighted)

            // Missing-cache error copy must NEVER reference obsolete "右侧剪贴板" and must guide to Tools drawer
            XCTAssertFalse(pack.noScreenshotOrLiveCacheError.contains("右侧剪贴板"))
            XCTAssertFalse(pack.noFullAccessReadScreenError.isEmpty)
            XCTAssertFalse(pack.fullAccessBannerCompactText.isEmpty)
        }

        let zh = CueKeyStrings.forLanguage(.zhCN)
        XCTAssertTrue(zh.noFullAccessReadScreenError.contains("允许完全访问"))
        XCTAssertTrue(zh.noScreenshotOrLiveCacheError.contains("右上角「工具」"))
    }

    func testCueKey7BlindReviewTombstonePreventsStaleResurrectionAcrossSplitBrainAndLateMount() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let dirApp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey7TombstoneApp-\(UUID().uuidString)", isDirectory: true)
        let lateContainer = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey7TombstoneLate-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dirApp)
            try? FileManager.default.removeItem(at: lateContainer)
        }

        let suiteApp = "chat.jiaqi.cuekey.test.tombstone.app.\(UUID().uuidString)"
        let suiteKb = "chat.jiaqi.cuekey.test.tombstone.kb.\(UUID().uuidString)"
        let suiteLate = "chat.jiaqi.cuekey.test.tombstone.late.\(UUID().uuidString)"
        let udApp = UserDefaults(suiteName: suiteApp)!
        let udKb = UserDefaults(suiteName: suiteKb)!
        let udLate = UserDefaults(suiteName: suiteLate)
        defer {
            udApp.removePersistentDomain(forName: suiteApp)
            udKb.removePersistentDomain(forName: suiteKb)
            udLate?.removePersistentDomain(forName: suiteLate)
        }

        let sharedMirror = InMemorySharedKeyValueMirror()
        let appStore = CueKeySharedStore(userDefaults: udApp, keychainFallback: nil, ipcDirectory: dirApp, sharedMirror: sharedMirror)
        let kbSplitStore = CueKeySharedStore(userDefaults: udKb, keychainFallback: nil, ipcDirectory: nil, sharedMirror: sharedMirror)

        // 1. Main App writes shot1 -> Keyboard clears in split-brain mode -> Main App MUST NOT resurrect shot1 from local atomic/defaults!
        let shot1 = SharedScreenshotCache(
            transcript: "[对方] 旧消息不应该复活",
            detectedContactName: "旧会话",
            totalCharCount: 14,
            capturedAtEpochMs: nowMs - 5_000
        )
        appStore.saveScreenshotCache(shot1, notify: false)
        XCTAssertEqual(kbSplitStore.loadScreenshotCache()?.transcript, shot1.transcript)

        kbSplitStore.clearScreenshotCache()
        XCTAssertNil(kbSplitStore.loadScreenshotCache())
        XCTAssertNil(appStore.loadScreenshotCache(), "Split-brain clearScreenshotCache() must prevent stale resurrection via atomic/defaults")

        // 2. Subsequent fresh capture (newer timestamp) succeeds across both stores
        let shot2 = SharedScreenshotCache(
            transcript: "[对方] 全新截图消息",
            detectedContactName: "新会话",
            totalCharCount: 12,
            capturedAtEpochMs: nowMs + 500
        )
        appStore.saveScreenshotCache(shot2, notify: false)
        XCTAssertEqual(appStore.loadScreenshotCache()?.transcript, shot2.transcript)
        XCTAssertEqual(kbSplitStore.loadScreenshotCache()?.transcript, shot2.transcript)

        // 3. Backdated fixture written right after clearScreenshotCache() on same store clears tombstone cleanly
        appStore.clearScreenshotCache()
        XCTAssertNil(appStore.loadScreenshotCache())
        let backdatedShot = SharedScreenshotCache(
            transcript: "[对方] 回填测试样本",
            detectedContactName: "测试",
            totalCharCount: 12,
            capturedAtEpochMs: nowMs - 3_000
        )
        appStore.saveScreenshotCache(backdatedShot, notify: false)
        XCTAssertEqual(appStore.loadScreenshotCache()?.transcript, backdatedShot.transcript)

        // 4. Late-mount App Group container after clearScreenshotCache() must NOT resurrect stale on-disk file
        let lateIpcDir = lateContainer.appendingPathComponent("CueKeyIPC", isDirectory: true)
        let staleDiskFile = CueKeyAtomicFileStore(baseDirectory: lateIpcDir)
        let staleOnDisk = SharedScreenshotCache(
            transcript: "[对方] 磁盘残留旧缓存",
            detectedContactName: "残留",
            totalCharCount: 13,
            capturedAtEpochMs: nowMs - 8_000
        )
        XCTAssertTrue(staleDiskFile.write(staleOnDisk, fileName: "screenshot_cache.json"))

        let mountedBox = LockedBox<URL?>(nil)
        let lateMirror = InMemorySharedKeyValueMirror()
        let lateStore = CueKeySharedStore(
            suiteName: suiteLate,
            containerURLProvider: { _ in mountedBox.value },
            sharedMirror: lateMirror
        )
        lateStore.clearScreenshotCache()
        mountedBox.value = lateContainer
        XCTAssertTrue(lateStore.isAppGroupAvailable)
        XCTAssertNil(lateStore.loadScreenshotCache(), "Late-mounted stale screenshot_cache.json must never resurrect after clearScreenshotCache()")
    }

    func testCueKey7BlindReviewKeychainMirrorSizeCapAndStoppedLiveSnapshotAntiResurrection() {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let dirApp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey7MirrorCapApp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dirApp) }

        let suiteApp = "chat.jiaqi.cuekey.test.cap.app.\(UUID().uuidString)"
        let suiteKb = "chat.jiaqi.cuekey.test.cap.kb.\(UUID().uuidString)"
        let udApp = UserDefaults(suiteName: suiteApp)!
        let udKb = UserDefaults(suiteName: suiteKb)!
        defer {
            udApp.removePersistentDomain(forName: suiteApp)
            udKb.removePersistentDomain(forName: suiteKb)
        }

        let sharedMirror = InMemorySharedKeyValueMirror()
        let appStore = CueKeySharedStore(userDefaults: udApp, keychainFallback: nil, ipcDirectory: dirApp, sharedMirror: sharedMirror)
        let kbSplitStore = CueKeySharedStore(userDefaults: udKb, keychainFallback: nil, ipcDirectory: nil, sharedMirror: sharedMirror)

        // 1. Oversized (> 30KB UTF-8) screenshot cache must cap Keychain mirror strictly <= maxKeychainMirrorBytes,
        //    keep tail (latest) message for split-brain Keyboard, AND let full atomic copy win in Main App!
        let tailMarker = "[对方] 最后一句关键问题：今晚八点不见不散？"
        let hugeTranscript = String(repeating: "[对方] 历史长文本聊天记录占位段落\n", count: 800) + tailMarker
        let hugeShot = SharedScreenshotCache(
            transcript: hugeTranscript,
            detectedContactName: "长聊对象",
            timestamps: (0..<30).map { "12:\(String(format: "%02d", $0))" },
            totalCharCount: hugeTranscript.count,
            capturedAtEpochMs: nowMs
        )
        appStore.saveScreenshotCache(hugeShot, notify: false)

        let rawMirroredShot = sharedMirror.readData(account: "cuekey.v1.screenshotCache")
        XCTAssertNotNil(rawMirroredShot)
        XCTAssertLessThanOrEqual(
            rawMirroredShot?.count ?? Int.max,
            CueKeySharedStore.maxKeychainMirrorBytes,
            "Keychain mirror payload must never exceed maxKeychainMirrorBytes"
        )
        // Main App gets 100% full transcript via tie-breaker on equal capturedAtEpochMs
        XCTAssertEqual(appStore.loadScreenshotCache()?.transcript.count, hugeTranscript.count)
        // Split-brain Keyboard gets bounded mirror containing the latest tail message
        let kbShot = kbSplitStore.loadScreenshotCache()
        XCTAssertNotNil(kbShot)
        XCTAssertTrue(kbShot?.transcript.contains(tailMarker) == true)
        XCTAssertEqual(kbShot?.capturedAtEpochMs, nowMs)

        // 2. Oversized LiveScreenSnapshot also caps Keychain mirror strictly <= maxKeychainMirrorBytes
        let hugeLive = LiveScreenSnapshot(
            isBroadcasting: true,
            heartbeatAtEpochMs: nowMs,
            updatedAtEpochMs: nowMs,
            detectedContactName: "直播对象",
            formattedTranscript: hugeTranscript,
            recentOtherMessages: ["消息1", "消息2", tailMarker]
        )
        appStore.saveLiveScreenSnapshot(hugeLive, notify: false)
        let rawMirroredLive = sharedMirror.readData(account: "cuekey.v1.liveScreenSnapshot")
        XCTAssertNotNil(rawMirroredLive)
        XCTAssertLessThanOrEqual(
            rawMirroredLive?.count ?? Int.max,
            CueKeySharedStore.maxKeychainMirrorBytes,
            "Live snapshot Keychain mirror payload must never exceed maxKeychainMirrorBytes"
        )
        XCTAssertEqual(appStore.loadLiveScreenSnapshot()?.formattedTranscript.count, hugeTranscript.count)

        // 3. Stopped LiveScreenSnapshot(isBroadcasting: false, heartbeatAtEpochMs: 0) from split-brain store
        //    must stamp updatedAtEpochMs so stale broadcasting snapshot in App Group atomic/defaults NEVER resurrects!
        kbSplitStore.saveLiveScreenSnapshot(
            LiveScreenSnapshot(isBroadcasting: false, heartbeatAtEpochMs: 0),
            notify: false
        )
        let reconciled = appStore.loadLiveScreenSnapshot()
        XCTAssertEqual(reconciled?.isBroadcasting, false, "Stopped live snapshot must override stale active snapshot across channels")
        XCTAssertEqual(reconciled?.isHeartbeatAlive(), false)
    }
}

private final class InMemorySharedKeyValueMirror: SharedKeyValueMirror, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func readData(account: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[account]
    }

    @discardableResult
    func saveData(_ data: Data, account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storage[account] = data
        return true
    }

    @discardableResult
    func deleteSecret(account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: account)
        return true
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T

    init(_ value: T) {
        self._value = value
    }

    var value: T {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _value = newValue
        }
    }
}

private final class MockLlmGateway: LlmGateway, @unchecked Sendable {
    var callCount = 0

    func chatCompletion(
        config: AiConfig,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        maxTokens: Int,
        jsonMode: Bool
    ) async throws -> String {
        callCount += 1
        if systemPrompt.contains("局势研判专家") {
            return """
            {
              "intent": "约饭邀约",
              "confidence": 0.91,
              "detectedOtherLanguage": "EN",
              "originalGistInUiLang": "问明天要不要一起喝咖啡",
              "subtext": "轻松约咖啡，氛围友好",
              "risk": 1,
              "riskReason": "直接答复时间即可，别太客套",
              "pacing": "顺势热聊",
              "recommendedTones": ["自然接话"]
            }
            """
        }
        return """
        {
          "candidates": [
            {"text": "Sure, afternoon works", "fitScore": 95, "angle": "自然爽快", "backTranslation": "好呀，下午有空"},
            {"text": "Count me in, what time?", "fitScore": 88, "angle": "轻松接球", "backTranslation": "算我一个，几点？"}
          ]
        }
        """
    }

    func visionCompletion(config: AiConfig, apiKey: String, prompt: String, base64Jpeg: String, maxTokens: Int) async throws -> String {
        "[对方] 测试识图"
    }

    func jevSystemOneJudge(config: AiConfig, jevApiKey: String, mode: AssistMode, contextText: String, persona: PersonaProfile) async throws -> String {
        "{}"
    }

    func testConnection(config: AiConfig, apiKey: String) async -> ConnectionTestResult {
        ConnectionTestResult(success: true, latencyMs: 12, message: "OK")
    }
}
