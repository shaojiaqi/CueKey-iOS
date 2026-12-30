import Foundation

public enum CandidateSanitizer {
    private static let informalScenarioIds: Set<String> = [
        BuiltInScenarioPacks.idFriends,
        BuiltInScenarioPacks.idDating
    ]

    public static func isInformalScenario(_ scenarioPackId: String?) -> Bool {
        guard let scenarioPackId else { return false }
        return informalScenarioIds.contains(scenarioPackId)
    }

    public static func parseAndClean(
        rawContent: String,
        maxCount: Int = 3,
        expectSplitTwo: Bool = false,
        scenarioPackId: String? = nil
    ) -> [ReplyCandidate] {
        let cleanedRaw = JudgeParser.stripReasoningAndFences(rawContent)
        var parsed = tryParseJsonCandidates(cleanedRaw)
        if parsed.isEmpty {
            parsed = parseFallbackLines(cleanedRaw)
        }

        var orderedKeys: [String] = []
        var deduped: [String: ReplyCandidate] = [:]

        for candidate in parsed {
            let cleanSegments = resolveSegments(
                candidate: candidate,
                expectSplitTwo: expectSplitTwo,
                scenarioPackId: scenarioPackId
            )
            let cleanText = cleanSegments.count >= 2
                ? cleanSegments.joined(separator: "\n")
                : cleanReplyText(candidate.text, scenarioPackId: scenarioPackId)

            guard cleanText.count >= 2 else { continue }
            let normalizedKey = cleanText.lowercased().replacingOccurrences(
                of: "[\\s，。,.!！?？~～]",
                with: "",
                options: .regularExpression
            )
            guard !normalizedKey.isEmpty else { continue }

            let sanitized = ReplyCandidate(
                text: cleanText,
                fitScore: min(max(candidate.fitScore, 1), 100),
                angle: String(candidate.angle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12)),
                segments: cleanSegments,
                backTranslation: candidate.backTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if let existing = deduped[normalizedKey] {
                if sanitized.fitScore > existing.fitScore {
                    deduped[normalizedKey] = sanitized
                }
            } else {
                orderedKeys.append(normalizedKey)
                deduped[normalizedKey] = sanitized
            }
        }

        return orderedKeys
            .compactMap { deduped[$0] }
            .sorted { $0.fitScore > $1.fitScore }
            .prefix(maxCount)
            .map { $0 }
    }

    private static let ungroundedExcuseCues: [String] = [
        "赶工", "在加班", "得加班", "要加班", "出差", "生病", "发烧", "刚下班", "还在开会", "养了猫", "养了狗"
    ]

    private static let blacklistedLeadingPrefixes: [String] = [
        "行啊，", "行啊,", "行啊 ", "确实，", "确实,", "没问题收到，", "没问题收到！", "完全理解你的感受，"
    ]

    private static let blacklistedClichePhrases: [String] = [
        "蹲个链接", "别到时候又鸽了", "懂的都懂", "这波稳了", "安排上了", "笑死我了", "超级治愈", "无论发生什么我都支持你"
    ]

    private static let defaultAiEmojis: [String] = ["😂", "🙏", "🔥", "✨", "🎉"]

    /// Post-generation programmatic guardrail enforcing:
    /// 1. Default AI emoji stripping (unless present in context)
    /// 2. Leading blacklisted cliché stripping & phrase deprioritization
    /// 3. Ungrounded excuse/fact fabrication deprioritization when `strictNoFabrication == true`
    /// 4. Dating max-1-question-mark cap via smart ranking (never mangling grammar!)
    public static func applyGuardrails(
        _ candidates: [ReplyCandidate],
        contextText: String,
        selfProfile: SelfProfile,
        scenarioPackId: String?
    ) -> [ReplyCandidate] {
        guard !candidates.isEmpty else { return [] }
        let groundedCorpus = "\(contextText)\n\(selfProfile.facts)\n\(selfProfile.styleAndTaboos)"

        var scored: [(candidate: ReplyCandidate, penalty: Int, originalIndex: Int)] = []
        for (idx, item) in candidates.enumerated() {
            var updated = item
            // Strip unwanted default AI emojis when user/context did not use them
            for emoji in defaultAiEmojis where !contextText.contains(emoji) {
                updated.text = updated.text.replacingOccurrences(of: emoji, with: "")
                if !updated.segments.isEmpty {
                    updated.segments = updated.segments.map { $0.replacingOccurrences(of: emoji, with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
                }
            }
            // Strip blacklisted stiff leading fillers ("行啊，", "确实，") cleanly when enough text remains
            for prefix in blacklistedLeadingPrefixes {
                if updated.text.hasPrefix(prefix) && updated.text.count > prefix.count + 3 {
                    updated.text = String(updated.text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !updated.segments.isEmpty && updated.segments[0].hasPrefix(prefix) && updated.segments[0].count > prefix.count + 3 {
                        updated.segments[0] = String(updated.segments[0].dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    break
                }
            }
            updated.text = updated.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard updated.text.count >= 2 else { continue }

            var penalty = 0
            for cliche in blacklistedClichePhrases {
                if updated.text.contains(cliche) && !contextText.contains(cliche) {
                    penalty += 25
                }
            }
            if selfProfile.strictNoFabrication {
                for cue in ungroundedExcuseCues {
                    if updated.text.contains(cue) && !groundedCorpus.contains(cue) {
                        penalty += 30
                    }
                }
            }
            scored.append((updated, penalty, idx))
        }

        // Rank clean grounded candidates ahead of any hallucinated/cliché ones
        scored.sort { lhs, rhs in
            if lhs.penalty != rhs.penalty { return lhs.penalty < rhs.penalty }
            if lhs.candidate.fitScore != rhs.candidate.fitScore { return lhs.candidate.fitScore > rhs.candidate.fitScore }
            return lhs.originalIndex < rhs.originalIndex
        }

        var result = scored.map(\.candidate)

        // Dating anti-interrogation cap: keep at most 1 trailing question candidate in top results.
        // Drop redundant extra question candidates when non-question alternatives exist, or soften particle endings safely.
        if scenarioPackId == BuiltInScenarioPacks.idDating {
            var kept: [ReplyCandidate] = []
            var questionCount = 0
            for var item in result {
                let endsWithQuestion = item.text.hasSuffix("？") || item.text.hasSuffix("?")
                if endsWithQuestion {
                    questionCount += 1
                    if questionCount > 1 {
                        // Prefer keeping non-question alternatives; only include softened version if total < 2
                        if kept.count >= 2 { continue }
                        for softEnding in ["吗？", "吧？", "呢？", "？", "?"] {
                            if item.text.hasSuffix(softEnding) && item.text.count > softEnding.count + 2 {
                                item.text = String(item.text.dropLast(softEnding.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                                break
                            }
                        }
                    }
                }
                kept.append(item)
            }
            if !kept.isEmpty {
                result = kept
            }
        }

        return result
    }

    public static func cleanReplyText(_ raw: String, scenarioPackId: String? = nil) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(\\*\\*|__|`)", with: "", options: .regularExpression)

        // Run normalization passes until convergence (max 3 passes) so inputs like `"你好"。` or
        // nested prefix+quote wrappers always unwrap cleanly and satisfy strict idempotency.
        for _ in 0..<3 {
            let before = text
            text = stripLeadingNumbering(text)
            text = unwrapMatchingQuotes(text)
            text = stripLeadingNumbering(text)
            text = text.replacingOccurrences(of: "[!！]{2,}", with: "！", options: .regularExpression)
            text = text.replacingOccurrences(of: "[?？]{2,}", with: "？", options: .regularExpression)

            if text.hasSuffix("！") && text.filter({ $0 == "！" || $0 == "!" }).count >= 2 {
                text.removeLast()
            }

            // Programmatic de-AI safety net for informal Chinese chat (friends / dating):
            // Strip formal trailing Chinese full-stop '。' on informal Chinese replies.
            if isInformalScenario(scenarioPackId),
               text.range(of: "[\\u4e00-\\u9fff]", options: .regularExpression) != nil {
                if text.hasSuffix("。") && !text.hasSuffix("。。") {
                    text.removeLast()
                    while text.last?.isWhitespace == true { text.removeLast() }
                }
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text == before { break }
        }
        return text
    }

    private static func stripLeadingNumbering(_ input: String) -> String {
        input.replacingOccurrences(
            of: "^\\s*(?:[0-9]+[.)、:：\\-]|[-•*]|(?:候选|回复|建议)\\s*(?:[0-9]+[.)、:：\\-]?|[:：]))\\s*",
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unwrapMatchingQuotes(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [
            ("\"", "\""),
            ("'", "'"),
            ("“", "”"),
            ("「", "」"),
            ("『", "』")
        ]
        var changed = true
        while changed && text.count >= 2 {
            changed = false
            for (open, close) in pairs {
                if text.first == open && text.last == close {
                    text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                    break
                }
            }
        }
        return text
    }

    private static func resolveSegments(
        candidate: ReplyCandidate,
        expectSplitTwo: Bool,
        scenarioPackId: String?
    ) -> [String] {
        let fromField = candidate.segments
            .map { cleanReplyText($0, scenarioPackId: scenarioPackId) }
            .filter { $0.count >= 2 }
            .prefix(2)
        if fromField.count == 2 { return Array(fromField) }

        let rawText = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if rawText.contains("||") {
            let parts = rawText.components(separatedBy: "||")
                .map { cleanReplyText($0, scenarioPackId: scenarioPackId) }
                .filter { $0.count >= 2 }
                .prefix(2)
            if parts.count == 2 { return Array(parts) }
        }
        if rawText.contains("\n") {
            let parts = rawText.components(separatedBy: .newlines)
                .map { cleanReplyText($0, scenarioPackId: scenarioPackId) }
                .filter { $0.count >= 2 }
                .prefix(2)
            if parts.count == 2 { return Array(parts) }
        }

        if expectSplitTwo {
            let clean = cleanReplyText(rawText, scenarioPackId: nil)
            let sentences = splitSentences(clean)
                .map { cleanReplyText($0, scenarioPackId: scenarioPackId) }
                .filter { $0.count >= 2 }
            if sentences.count >= 2 {
                let first = sentences[0]
                let second = sentences.dropFirst().joined()
                if second.count >= 2 { return [first, second] }
            }
            let commaParts = clean
                .components(separatedBy: CharacterSet(charactersIn: "，,"))
                .map { cleanReplyText($0, scenarioPackId: scenarioPackId) }
                .filter { $0.count >= 2 }
            if commaParts.count >= 2 {
                let mid = commaParts.count / 2
                return [
                    commaParts.prefix(mid).joined(separator: "，"),
                    commaParts.dropFirst(mid).joined(separator: "，")
                ]
            }
        }
        return []
    }

    private static func splitSentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let terminators: Set<Character> = ["。", "！", "？", "?", "!"]
        for ch in text {
            current.append(ch)
            if terminators.contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { result.append(trimmed) }
                current = ""
            }
        }
        let remainder = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty { result.append(remainder) }
        return result
    }

    private static func tryParseJsonCandidates(_ cleaned: String) -> [ReplyCandidate] {
        guard let jsonText = JudgeParser.extractFirstJsonObject(cleaned),
              let data = jsonText.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let arr = (obj["candidates"] as? [Any]) ?? (obj["replies"] as? [Any]) ?? (obj["options"] as? [Any]) else {
            return []
        }

        var results: [ReplyCandidate] = []
        for (idx, elem) in arr.enumerated() {
            if let str = elem as? String {
                let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    results.append(ReplyCandidate(text: t, fitScore: 92 - idx * 4))
                }
            } else if let dict = elem as? [String: Any] {
                let segments = (dict["segments"] as? [Any])?.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
                let textCandidate = ((dict["text"] ?? dict["reply"] ?? dict["content"]) as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let finalText = textCandidate.isEmpty ? segments.joined(separator: "\n") : textCandidate
                if finalText.isEmpty { continue }
                let score = (dict["fitScore"] as? NSNumber)?.intValue
                    ?? (dict["fit_score"] as? NSNumber)?.intValue
                    ?? (dict["score"] as? NSNumber)?.intValue
                    ?? (94 - idx * 5)
                let angle = ((dict["angle"] ?? dict["tag"] ?? dict["label"]) as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let backTrans = ((dict["backTranslation"] ?? dict["back_translation"] ?? dict["nativeTranslation"]) as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                results.append(ReplyCandidate(
                    text: finalText,
                    fitScore: score,
                    angle: angle,
                    segments: segments,
                    backTranslation: backTrans
                ))
            }
        }
        return results
    }

    private static func parseFallbackLines(_ cleaned: String) -> [ReplyCandidate] {
        cleaned.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("{") && !$0.hasPrefix("}") && !$0.hasPrefix("[") && !$0.hasPrefix("]") }
            .enumerated()
            .map { idx, line in
                ReplyCandidate(text: line, fitScore: max(90 - idx * 5, 60), angle: "")
            }
    }
}
