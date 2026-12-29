import XCTest
@testable import CueKeyCore

/// Cross-platform shared golden differential tests & deterministic property-based tests
/// aligned with CueKey-Android (`schemaVersion: 1`).
final class SharedGoldenDifferentialTests: XCTestCase {

    // MARK: - Golden Fixture Schema

    private struct SharedGoldenCorpus: Decodable {
        let schemaVersion: Int
        let ocr_layout_cases: [OcrLayoutCase]
        let sanitizer_cases: [SanitizerCase]
        let backup_compat_cases: [BackupCompatCase]
    }

    private struct OcrLineFixture: Decodable {
        let text: String
        let left: Float
        let top: Float
        let right: Float
        let bottom: Float
        let tone: String
    }

    private struct OcrExpected: Decodable {
        let detectedContactName: String?
        let isGroupChat: Bool?
        let messageCount: Int?
        let nonImageMessageCount: Int?
        let speakers: [String]?
        let nonImageSpeakers: [String]?
        let lastSpeaker: String?
        let expectedTimestamps: [String]?
        let hasLiveChatContent: Bool?
        let mustContain: [String]?
        let mustNotContain: [String]?
    }

    private struct OcrLayoutCase: Decodable {
        let id: String
        let lines: [OcrLineFixture]
        let expected: OcrExpected
    }

    private struct SanitizerCase: Decodable {
        let id: String
        let scenarioPackId: String?
        let input: String
        let expected: String
    }

    private struct BackupCompatCase: Decodable {
        let id: String
        let mode: String
        let json: String
    }

    private struct SplitMix64: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func nextIndex(upperBound: Int) -> Int {
            Int(next() % UInt64(upperBound))
        }
    }

    private func loadCorpus() throws -> SharedGoldenCorpus {
        let candidates: [URL?] = [
            Bundle(for: SharedGoldenDifferentialTests.self).url(forResource: "shared_golden_corpus", withExtension: "json", subdirectory: "Fixtures"),
            Bundle(for: SharedGoldenDifferentialTests.self).url(forResource: "shared_golden_corpus", withExtension: "json"),
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .appendingPathComponent("Fixtures/shared_golden_corpus.json")
        ]
        guard let url = candidates.compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            XCTFail("Missing shared_golden_corpus.json fixture")
            throw NSError(domain: "SharedGoldenDifferentialTests", code: 1)
        }
        let data = try Data(contentsOf: url)
        let corpus = try JSONDecoder().decode(SharedGoldenCorpus.self, from: data)
        XCTAssertEqual(corpus.schemaVersion, 1)
        return corpus
    }

    private func mapTone(_ raw: String) -> PixelToneHint {
        switch raw {
        case "selfTint": return .selfTint
        case "otherTint": return .otherTint
        default: return .unknown
        }
    }

    // MARK: - 1. Cross-Platform OCR Layout Differential Cases (6 Cases)

    func testSharedGoldenOcrLayoutCases() throws {
        let corpus = try loadCorpus()
        XCTAssertGreaterThanOrEqual(corpus.ocr_layout_cases.count, 6)

        for tc in corpus.ocr_layout_cases {
            let lines = tc.lines.map {
                OcrTextLine(
                    text: $0.text,
                    leftRatio: $0.left,
                    topRatio: $0.top,
                    rightRatio: $0.right,
                    bottomRatio: $0.bottom,
                    pixelToneHint: mapTone($0.tone)
                )
            }
            let parsed = ChatScreenshotLayoutParser.parse(lines)
            let exp = tc.expected

            if let contact = exp.detectedContactName {
                XCTAssertEqual(parsed.detectedContactName, contact, "[\(tc.id)] detectedContactName mismatch")
            }
            if let isGroup = exp.isGroupChat {
                XCTAssertEqual(parsed.isGroupChat, isGroup, "[\(tc.id)] isGroupChat mismatch")
            }
            if let count = exp.messageCount {
                XCTAssertEqual(parsed.messages.count, count, "[\(tc.id)] messageCount mismatch; transcript=\(parsed.formattedTranscript)")
            }
            if let nonImgCount = exp.nonImageMessageCount {
                let nonImg = parsed.messages.filter { $0.text != ChatScreenshotLayoutParser.imagePlaceholder }
                XCTAssertEqual(nonImg.count, nonImgCount, "[\(tc.id)] nonImageMessageCount mismatch; transcript=\(parsed.formattedTranscript)")
            }
            if let speakers = exp.speakers {
                XCTAssertEqual(parsed.messages.map(\.speaker.rawValue), speakers, "[\(tc.id)] speakers mismatch")
            }
            if let nonImgSpeakers = exp.nonImageSpeakers {
                let nonImg = parsed.messages.filter { $0.text != ChatScreenshotLayoutParser.imagePlaceholder }
                XCTAssertEqual(nonImg.map(\.speaker.rawValue), nonImgSpeakers, "[\(tc.id)] nonImageSpeakers mismatch")
            }
            if let lastSpeaker = exp.lastSpeaker {
                XCTAssertEqual(parsed.messages.last?.speaker.rawValue, lastSpeaker, "[\(tc.id)] lastSpeaker mismatch")
            }
            if let timestamps = exp.expectedTimestamps {
                XCTAssertEqual(parsed.timestamps, timestamps, "[\(tc.id)] timestamps mismatch")
            }
            if let liveGate = exp.hasLiveChatContent {
                XCTAssertEqual(parsed.hasLiveChatContent, liveGate, "[\(tc.id)] hasLiveChatContent mismatch")
            }
            for needle in exp.mustContain ?? [] {
                XCTAssertTrue(parsed.formattedTranscript.contains(needle), "[\(tc.id)] missing '\(needle)' in \(parsed.formattedTranscript)")
            }
            for forbidden in exp.mustNotContain ?? [] {
                XCTAssertFalse(parsed.formattedTranscript.contains(forbidden), "[\(tc.id)] leaked '\(forbidden)' in \(parsed.formattedTranscript)")
            }
        }
    }

    // MARK: - 2. Cross-Platform CandidateSanitizer Differential Cases (5 Cases)

    func testSharedGoldenSanitizerCases() throws {
        let corpus = try loadCorpus()
        XCTAssertGreaterThanOrEqual(corpus.sanitizer_cases.count, 5)

        for tc in corpus.sanitizer_cases {
            let actual = CandidateSanitizer.cleanReplyText(tc.input, scenarioPackId: tc.scenarioPackId)
            XCTAssertEqual(actual, tc.expected, "[\(tc.id)] sanitized text mismatch")
            // Also verify strict idempotency on every golden case
            let twice = CandidateSanitizer.cleanReplyText(actual, scenarioPackId: tc.scenarioPackId)
            XCTAssertEqual(twice, actual, "[\(tc.id)] cleanReplyText must be idempotent")
        }
    }

    // MARK: - 3. Cross-Platform LocalBackupCodec Compatibility Cases (2 Cases)

    func testSharedGoldenBackupCompatCases() throws {
        let corpus = try loadCorpus()
        XCTAssertGreaterThanOrEqual(corpus.backup_compat_cases.count, 2)

        for tc in corpus.backup_compat_cases {
            let parsed = try LocalBackupCodec.parseFromJson(tc.json).get()
            XCTAssertTrue(parsed.apiKeysExcluded, "[\(tc.id)] apiKeysExcluded must always be true")

            if tc.mode == "decode_legacy" {
                // Legacy v1.0 JSON missing new voice/ASR/keep-alive fields must decode with safe defaults
                XCTAssertEqual(parsed.config.asrModel, AiConfig.defaultAsrModel)
                XCTAssertEqual(parsed.config.voiceIdleTimeoutSeconds, AiConfig.defaultVoiceIdleTimeoutSeconds)
                XCTAssertTrue(parsed.config.enableBackgroundVoiceKeepAlive)
                XCTAssertEqual(parsed.personas.first?.name, "林川")
                XCTAssertEqual(parsed.selfProfile.displayName, "")
            } else if tc.mode == "roundtrip" {
                let reEncoded = LocalBackupCodec.exportToJson(parsed)
                let reDecoded = try LocalBackupCodec.parseFromJson(reEncoded).get()
                XCTAssertEqual(reDecoded, parsed, "[\(tc.id)] full cross-platform backup must round-trip identically")
                XCTAssertEqual(reDecoded.selfProfile.displayName, "Alex")
                XCTAssertEqual(reDecoded.config.appLanguage, .zhHK)
            }
        }
    }

    // MARK: - 4. Deterministic Property-Based Tests (100 Random Cases Each)

    func testPropertyLocalBackupCodec100RandomRoundTrips() throws {
        var rng = SplitMix64(seed: 20261230)
        let themeModes = ThemeMode.allCases
        let palettes = ColorPalette.allCases
        let appLangs = AppLanguage.allCases
        let replyLangs = ReplyLanguage.allCases
        let voiceEngines = VoiceEngineType.allCases
        let localModels = LocalAsrModelType.allCases
        let shotModes = ScreenshotEngineMode.allCases
        let timeouts = [15, 30, 60, 120, 180, 999]
        let names = ["", "Alex", "林溪", "周明", "CueKeyTester", "阿哲（群）"]
        let factsPool = ["", "独立开发者", "坐标香港，喜欢咖啡", "程序员，周末打球"]

        for i in 0..<100 {
            let rawHeight = Int(rng.next() % 80) + 10 // deliberately includes out-of-range heights to verify normalization
            let cfg = AiConfig(
                baseUrl: "https://api.example-\(i).com/v1",
                textModel: "model-text-\(i % 7)",
                fallbackTextModel: i % 2 == 0 ? "fallback-\(i % 5)" : "",
                visionModel: "vision-\(i % 3)",
                asrModel: "asr-\(i % 4)",
                voiceEngineType: voiceEngines[rng.nextIndex(upperBound: voiceEngines.count)],
                localAsrModelType: localModels[rng.nextIndex(upperBound: localModels.count)],
                voiceAutoCleanFillers: (rng.next() & 1) == 0,
                voiceHotwordsAndReplacements: i % 3 == 0 ? "分词=分寸, CueKey" : "",
                enableBackgroundVoiceKeepAlive: (rng.next() & 1) == 0,
                voiceIdleTimeoutSeconds: timeouts[rng.nextIndex(upperBound: timeouts.count)],
                disableThinking: (rng.next() & 1) == 0,
                enableJevTrackB: (rng.next() & 1) == 0,
                jevBaseUrl: i % 4 == 0 ? "https://jev.local/v1" : "",
                jevModel: "systemone",
                replyLanguage: replyLangs[rng.nextIndex(upperBound: replyLangs.count)],
                screenshotEngineMode: shotModes[rng.nextIndex(upperBound: shotModes.count)],
                oneTapCapturePreference: .followSystem,
                keyboardHeightPercent: rawHeight,
                themeMode: themeModes[rng.nextIndex(upperBound: themeModes.count)],
                colorPalette: palettes[rng.nextIndex(upperBound: palettes.count)],
                appLanguage: appLangs[rng.nextIndex(upperBound: appLangs.count)],
                updateMirrorPrefix: i % 5 == 0 ? "https://mirror.example/" : ""
            )

            let selfProf = SelfProfile(
                facts: factsPool[rng.nextIndex(upperBound: factsPool.count)],
                styleAndTaboos: i % 2 == 0 ? "自然短句" : "",
                strictNoFabrication: (rng.next() & 1) == 0,
                displayName: names[rng.nextIndex(upperBound: names.count)]
            )

            let personaCount = Int(rng.next() % 3) + 1
            let personas = (0..<personaCount).map { pIdx in
                PersonaProfile(
                    id: "p_\(i)_\(pIdx)",
                    name: "对象\(pIdx)",
                    relationshipStage: "阶段\(pIdx)",
                    preferencesAndTaboos: "偏好\(i)",
                    myPositioning: "定位\(pIdx)",
                    scenarioId: BuiltInScenarioPacks.all()[pIdx % BuiltInScenarioPacks.all().count].id,
                    extraFields: pIdx == 0 ? ["note": "v\(i)"] : [:]
                )
            }

            let bundle = AppBackupBundle(
                exportedAtEpochMs: Int64(1_700_000_000_000 + i * 1000),
                apiKeysExcluded: false, // codec must force true
                config: cfg,
                selfProfile: selfProf,
                personas: personas,
                activePersonaId: personas[0].id,
                scenarioPacks: BuiltInScenarioPacks.all(),
                activeScenarioPackId: BuiltInScenarioPacks.all()[i % BuiltInScenarioPacks.all().count].id,
                appPackageBindings: ["com.tencent.mm": "friends"]
            )

            let json = LocalBackupCodec.exportToJson(bundle)
            let decoded = try LocalBackupCodec.parseFromJson(json).get()
            let reExported = LocalBackupCodec.exportToJson(decoded)
            let reDecoded = try LocalBackupCodec.parseFromJson(reExported).get()

            XCTAssertTrue(decoded.apiKeysExcluded, "Property #\(i): apiKeysExcluded must be forced true")
            XCTAssertEqual(decoded.config.keyboardHeightPercent, cfg.normalizedKeyboardHeightPercent())
            XCTAssertEqual(reDecoded, decoded, "Property #\(i): LocalBackupCodec round-trip must be lossless & identical")
        }
    }

    func testPropertyCandidateSanitizer100DirtyStringsInvariantsAndIdempotency() {
        var rng = SplitMix64(seed: 20261231)
        let prefixes = ["", "1. ", "2) ", "建议1. ", "候选2：", "回复3: ", "- ", "• "]
        let quotePairs: [(String, String)] = [("", ""), ("\"", "\""), ("「", "」"), ("“", "”")]
        let bodies = [
            "今天有点忙，晚点聊",
            "你觉得怎么样？要不要改天再约",
            "先这样吧，明天上午十点确认",
            "账号还找得回来吗？还是只能重来",
            "太棒了，周末见",
            "收到，我下午三点前发给你"
        ]
        let mdWrappers: [(String, String)] = [("", ""), ("**", "**"), ("__", "__"), ("`", "`")]
        let suffixes = ["", "。", "！", "！！！", "??", "？？", "   ", "\n  "]
        let scenarios: [String?] = [BuiltInScenarioPacks.idFriends, BuiltInScenarioPacks.idDating, BuiltInScenarioPacks.idWorkplace, nil]

        for i in 0..<100 {
            let p1 = prefixes[rng.nextIndex(upperBound: prefixes.count)]
            let q = quotePairs[rng.nextIndex(upperBound: quotePairs.count)]
            let body = bodies[rng.nextIndex(upperBound: bodies.count)]
            let md = mdWrappers[rng.nextIndex(upperBound: mdWrappers.count)]
            let suf = suffixes[rng.nextIndex(upperBound: suffixes.count)]
            let scenario = scenarios[rng.nextIndex(upperBound: scenarios.count)]

            let dirty = "  \(p1)\(q.0)\(md.0)\(body)\(md.1)\(q.1)\(suf)  "
            let once = CandidateSanitizer.cleanReplyText(dirty, scenarioPackId: scenario)
            let twice = CandidateSanitizer.cleanReplyText(once, scenarioPackId: scenario)

            XCTAssertFalse(once.isEmpty, "Property #\(i): cleaned output unexpectedly empty for '\(dirty)'")
            XCTAssertFalse(once.contains("**"), "Property #\(i): markdown '**' leaked in '\(once)'")
            XCTAssertFalse(once.contains("__"), "Property #\(i): markdown '__' leaked in '\(once)'")
            XCTAssertFalse(once.contains("`"), "Property #\(i): markdown backtick leaked in '\(once)'")
            XCTAssertFalse(once.hasPrefix("建议1."), "Property #\(i): numbering prefix leaked in '\(once)'")
            XCTAssertFalse(once.hasPrefix("候选2："), "Property #\(i): numbering prefix leaked in '\(once)'")

            if body.contains("，") {
                XCTAssertTrue(once.contains("，"), "Property #\(i): internal Chinese comma '，' was stripped from '\(dirty)' -> '\(once)'")
            }
            if body.contains("？") {
                XCTAssertTrue(once.contains("？"), "Property #\(i): internal Chinese question mark '？' was stripped from '\(dirty)' -> '\(once)'")
            }

            XCTAssertEqual(twice, once, "Property #\(i): cleanReplyText NOT idempotent for input '\(dirty)' (once='\(once)', twice='\(twice)')")
        }
    }
}
