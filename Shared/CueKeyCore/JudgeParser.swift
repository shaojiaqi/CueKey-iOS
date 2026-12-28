import Foundation

public enum JudgeParser {
    public static func stripReasoningAndFences(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let thinkRegex = try? NSRegularExpression(pattern: "<think>[\\s\\S]*?</think>", options: [.caseInsensitive]) {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            cleaned = thinkRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let fenceRegex = try? NSRegularExpression(pattern: "```(?:json)?\\s*([\\s\\S]*?)```", options: [.caseInsensitive]) {
            let range = NSRange(cleaned.startIndex..., in: cleaned)
            if let match = fenceRegex.firstMatch(in: cleaned, range: range),
               let contentRange = Range(match.range(at: 1), in: cleaned) {
                cleaned = String(cleaned[contentRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return cleaned
    }

    public static func extractFirstJsonObject(_ raw: String) -> String? {
        let cleaned = stripReasoningAndFences(raw)
        let chars = Array(cleaned)
        guard let start = chars.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false

        for i in start..<chars.count {
            let c = chars[i]
            if inString {
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inString = false
                }
            } else {
                if c == "\"" {
                    inString = true
                } else if c == "{" {
                    depth += 1
                } else if c == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(chars[start...i])
                    }
                }
            }
        }
        return nil
    }

    public static func parseTrackA(
        rawContent: String,
        availableToneNames: [String] = ToneStyle.defaultNames,
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating
    ) -> JudgeResult {
        let effectiveTones = availableToneNames.isEmpty
            ? (scenarioPack.tones.isEmpty ? ToneStyle.defaultNames : scenarioPack.tones.map(\.name))
            : availableToneNames

        guard let jsonText = extractFirstJsonObject(rawContent),
              let data = jsonText.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return fallbackJudge(
                reason: "模型未返回标准 JSON，已启用保守研判兜底。",
                availableToneNames: effectiveTones,
                scenarioPack: scenarioPack
            )
        }

        return parseFromDictionary(
            obj,
            track: .trackALLM,
            availableToneNames: effectiveTones,
            scenarioPack: scenarioPack
        )
    }

    public static func parseTrackBJev(
        rawContent: String,
        availableToneNames: [String] = ToneStyle.defaultNames,
        scenarioPack: ScenarioPack = BuiltInScenarioPacks.dating
    ) -> JudgeResult? {
        let effectiveTones = availableToneNames.isEmpty
            ? (scenarioPack.tones.isEmpty ? ToneStyle.defaultNames : scenarioPack.tones.map(\.name))
            : availableToneNames

        guard let jsonText = extractFirstJsonObject(rawContent),
              let data = jsonText.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        let payload = (root["data"] as? [String: Any])
            ?? (root["result"] as? [String: Any])
            ?? root

        var merged = payload
        if let probsObj = (payload["probabilities"] as? [String: Any]) ?? (payload["probs"] as? [String: Any]),
           !probsObj.isEmpty {
            var bestKey: String?
            var bestVal: Float = -1
            for (k, v) in probsObj {
                let f = floatValue(v) ?? 0
                if f > bestVal {
                    bestVal = f
                    bestKey = k
                }
            }
            if merged["intent"] == nil, let bestKey {
                merged["intent"] = bestKey
            }
            if merged["confidence"] == nil, bestVal >= 0 {
                merged["confidence"] = bestVal
            }
        }

        return parseFromDictionary(
            merged,
            track: .trackBJev,
            availableToneNames: effectiveTones,
            scenarioPack: scenarioPack
        )
    }

    private static func parseFromDictionary(
        _ obj: [String: Any],
        track: JudgeTrack,
        availableToneNames: [String],
        scenarioPack: ScenarioPack
    ) -> JudgeResult {
        let schema = scenarioPack.judgeSchema
        let rawIntent = stringAny(obj, keys: ["intent", "top_intent", "category"])
        let resolvedIntent = resolveSchemaOption(
            raw: rawIntent,
            allowed: schema.intents,
            datingFallback: { IntentCategory.fromLabel(rawIntent).label }
        )

        let rawConfidence = floatAny(obj, keys: ["confidence", "score", "probability"]) ?? 0.72
        let normalizedConf = min(max(rawConfidence > 1 && rawConfidence <= 100 ? rawConfidence / 100 : rawConfidence, 0), 1)

        let rawRisk = intAny(obj, keys: ["risk", "riskScore", "risk_score"]) ?? defaultRiskFor(resolvedIntent)
        let clampedRisk = min(max(rawRisk, 0), 9)

        let rawPacing = stringAny(obj, keys: ["pacing", "rhythm", "pace"])
        let resolvedPacing: String
        if let rawPacing, !rawPacing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedPacing = resolveSchemaOption(
                raw: rawPacing,
                allowed: schema.pacingOptions,
                datingFallback: { PacingAdvice.fromLabel(rawPacing).label }
            )
        } else {
            resolvedPacing = defaultPacingFor(schema.pacingOptions, risk: clampedRisk)
        }

        let subtext = stringAny(obj, keys: ["subtext", "interpretation", "summary"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "结合当前场景先稳妥接住核心诉求，留意对方边界。"

        let riskReason = stringAny(obj, keys: ["riskReason", "risk_reason", "warning", "pitfall"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? "注意措辞分寸，避免越界承诺或过度情绪化。"

        let rawTones = extractStringList(obj["recommendedTones"] ?? obj["recommended_tones"] ?? obj["tones"])
        let canonical = canonicalizeTones(rawTones, availableToneNames: availableToneNames)
        let finalTones = Array((canonical.isEmpty ? defaultTonesFor(resolvedIntent, availableToneNames: availableToneNames) : canonical).prefix(2))

        let rawFacts = extractStringList(obj["extractedFacts"] ?? obj["extracted_facts"] ?? obj["newFacts"])
        var uniqueFacts: [String] = []
        for f in rawFacts {
            let trimmed = f.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 2 && trimmed.count <= 40 && !uniqueFacts.contains(trimmed) {
                uniqueFacts.append(trimmed)
            }
            if uniqueFacts.count >= 5 { break }
        }

        let detectedOtherLanguage = CrossLingualResolver.normalizeLanguageCode(
            stringAny(obj, keys: ["detectedOtherLanguage", "detected_other_language", "otherLanguage", "other_language"])
        )
        let originalGistInUiLang = (stringAny(obj, keys: ["originalGistInUiLang", "original_gist_in_ui_lang", "originalGist", "gist"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let cautionBanner = computeCautionBanner(
            intent: resolvedIntent,
            risk: clampedRisk,
            threshold: schema.cautionThreshold,
            hint: schema.cautionHint
        )

        return JudgeResult(
            intent: resolvedIntent,
            confidence: normalizedConf,
            subtext: subtext,
            risk: clampedRisk,
            riskReason: riskReason,
            pacing: resolvedPacing,
            recommendedTones: finalTones,
            track: track.label,
            fromCache: false,
            riskLabel: schema.riskLabel,
            cautionBanner: cautionBanner,
            extractedFacts: uniqueFacts,
            detectedOtherLanguage: detectedOtherLanguage,
            originalGistInUiLang: originalGistInUiLang
        )
    }

    private static func computeCautionBanner(
        intent: String,
        risk: Int,
        threshold: Int,
        hint: String
    ) -> String? {
        let isColdOrReject = intent.contains("冷淡") ||
            intent.contains("敷衍") ||
            intent.contains("拒") ||
            intent.contains("甩锅") ||
            intent.contains("诱导承诺") ||
            intent.contains("红旗") ||
            intent.contains("急症")
        if risk >= threshold || isColdOrReject {
            return hint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "高风险或低投入信号，建议暂缓回复或礼貌结束"
                : hint
        }
        return nil
    }

    private static func resolveSchemaOption(
        raw: String?,
        allowed: [String],
        datingFallback: () -> String
    ) -> String {
        if allowed.isEmpty { return datingFallback() }
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return allowed[0]
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = allowed.first(where: { $0 == trimmed }) { return exact }
        if let contains = allowed.first(where: { trimmed.contains($0) || $0.contains(trimmed) }) { return contains }
        let datingCandidate = datingFallback()
        if allowed.contains(datingCandidate) { return datingCandidate }
        let trimmedSet = Set(trimmed)
        let best = allowed.max { a, b in
            a.filter { trimmedSet.contains($0) }.count < b.filter { trimmedSet.contains($0) }.count
        }
        return best ?? allowed[0]
    }

    private static func extractStringList(_ value: Any?) -> [String] {
        if let arr = value as? [Any] {
            return arr.compactMap { item -> String? in
                if let s = item as? String {
                    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? nil : t
                }
                return nil
            }
        }
        if let str = value as? String {
            return str
                .components(separatedBy: CharacterSet(charactersIn: "、,，/|"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    private static func canonicalizeTones(_ rawTones: [String], availableToneNames: [String]) -> [String] {
        let pool = availableToneNames.isEmpty ? ToneStyle.defaultNames : availableToneNames
        var resolved: [String] = []
        for raw in rawTones {
            if let exact = pool.first(where: { $0 == raw }) {
                if !resolved.contains(exact) { resolved.append(exact) }
                continue
            }
            var fuzzy = pool.first(where: { $0.contains(raw) || raw.contains($0) })
            if fuzzy == nil {
                if raw.contains("自然") || raw.contains("日常") {
                    fuzzy = pool.first(where: { $0.contains("自然") })
                } else if raw.contains("幽默") || raw.contains("调侃") || raw.contains("轻松") {
                    fuzzy = pool.first(where: { $0.contains("幽默") || $0.contains("调侃") })
                } else if raw.contains("情绪") || raw.contains("共情") || raw.contains("安抚") {
                    fuzzy = pool.first(where: { $0.contains("情绪") || $0.contains("温和") })
                } else if raw.contains("推进") || raw.contains("升温") || raw.contains("约") {
                    fuzzy = pool.first(where: { $0.contains("推进") || $0.contains("约") })
                } else if raw.contains("留白") || raw.contains("拉扯") || raw.contains("克制") {
                    fuzzy = pool.first(where: { $0.contains("留白") || $0.contains("边界") })
                } else if raw.contains("礼貌") || raw.contains("收尾") || raw.contains("拒绝") {
                    fuzzy = pool.first(where: { $0.contains("收尾") || $0.contains("拒") })
                }
            }
            if let fuzzy, !resolved.contains(fuzzy) {
                resolved.append(fuzzy)
            }
        }
        return resolved
    }

    private static func defaultRiskFor(_ intent: String) -> Int {
        if intent.contains("拒") || intent.contains("诱导") || intent.contains("甩锅") { return 8 }
        if intent.contains("试探") || intent.contains("不满") || intent.contains("批评") { return 7 }
        if intent.contains("冷淡") || intent.contains("敷衍") { return 6 }
        if intent.contains("安抚") || intent.contains("焦虑") { return 5 }
        return 2
    }

    private static func defaultPacingFor(_ pacingOptions: [String], risk: Int) -> String {
        guard !pacingOptions.isEmpty else { return PacingAdvice.steady.label }
        if risk >= 7 { return pacingOptions.last! }
        if risk <= 2 { return pacingOptions.first! }
        return pacingOptions[pacingOptions.count / 2]
    }

    private static func defaultTonesFor(_ intent: String, availableToneNames: [String]) -> [String] {
        let pool = availableToneNames.isEmpty ? ToneStyle.defaultNames : availableToneNames
        if intent.contains("拒") || intent.contains("冷淡") || intent.contains("敷衍") {
            let safe = pool.filter { $0.contains("收尾") || $0.contains("留白") || $0.contains("边界") || $0.contains("拒") }
            if !safe.isEmpty { return Array(safe.prefix(2)) }
        }
        return Array(pool.prefix(min(2, pool.count)))
    }

    private static func fallbackJudge(
        reason: String,
        availableToneNames: [String],
        scenarioPack: ScenarioPack
    ) -> JudgeResult {
        let schema = scenarioPack.judgeSchema
        let pool = availableToneNames.isEmpty ? ToneStyle.defaultNames : availableToneNames
        let defaultIntent = schema.intents.count > 1
            ? schema.intents[1]
            : (schema.intents.first ?? IntentCategory.casualPoliteness.label)
        let defaultPacing = schema.pacingOptions.count > 1
            ? schema.pacingOptions[1]
            : (schema.pacingOptions.first ?? PacingAdvice.steady.label)
        return JudgeResult(
            intent: defaultIntent,
            confidence: 0.5,
            subtext: reason,
            risk: 4,
            riskReason: "上下文信息有限，建议保持简短自然、留有余地。",
            pacing: defaultPacing,
            recommendedTones: Array(pool.prefix(min(2, pool.count))),
            track: JudgeTrack.trackALLM.label,
            fromCache: false,
            riskLabel: schema.riskLabel,
            cautionBanner: nil
        )
    }

    private static func stringAny(_ obj: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = obj[key] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return s
            }
        }
        return nil
    }

    private static func floatValue(_ value: Any?) -> Float? {
        if let n = value as? NSNumber { return n.floatValue }
        if let s = value as? String {
            return Float(s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func floatAny(_ obj: [String: Any], keys: [String]) -> Float? {
        for key in keys {
            if let v = floatValue(obj[key]) { return v }
        }
        return nil
    }

    private static func intAny(_ obj: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let n = obj[key] as? NSNumber { return n.intValue }
            if let s = obj[key] as? String,
               let f = Float(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return Int(f)
            }
        }
        return nil
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
