import Foundation

public enum NoReplyAdvisor {
    public static let noReplyHintText = "本轮也可直接不回，留白结束"
    private static let maxClosingCoreLength = 18

    private static let interrogativeOrOpenBallCues = [
        "?", "？", "吗", "怎么", "什么", "啥", "哪", "几点", "什么时候", "多久", "多少",
        "要不要", "行不行", "可不可以", "可以吗", "好吗", "有空", "约", "发我", "发一下",
        "告诉我", "帮我", "为什么", "咋", "你呢", "你咋", "你在"
    ]

    private static let leadingSoftenerPrefixes = [
        "哈哈哈哈", "哈哈哈", "哈哈", "嘿嘿嘿", "嘿嘿", "嘻嘻嘻", "嘻嘻", "呵呵",
        "嗯嗯嗯", "嗯嗯", "嗯", "哦哦哦", "哦哦", "哦", "噢噢", "噢",
        "哎呀", "那好吧", "那好", "那", "你也", "你先", "我也", "我先"
    ]

    private static let closingPhrases: Set<String> = [
        "好", "好的", "好哒", "好滴", "好嘞", "好呀", "好哟", "好哦", "好呢", "好吧",
        "好的呀", "好的哦", "好的呢", "好的吧", "好的啦", "好的嘛",
        "行", "行吧", "行呀", "行哦", "行哒", "可以", "可以呀", "可以的", "可以哦",
        "没问题", "收到", "了解", "明白", "知道了", "知道啦", "晓得了", "懂了",
        "谢谢", "谢谢呀", "谢谢啦", "谢谢哦", "谢谢你", "多谢", "辛苦了", "辛苦啦",
        "麻烦了", "客气了", "不客气", "没事", "没事儿", "没事啦", "没关系", "不用谢",
        "嗯", "嗯嗯", "嗯嗯嗯", "嗯呐", "嗯哼", "嗯好", "嗯好的", "嗯好哒", "嗯好滴",
        "哦", "哦哦", "哦好", "哦好的", "噢", "噢噢", "噢好", "噢好的",
        "哈", "哈哈", "哈哈哈", "哈哈哈哈", "嘿嘿", "嘻嘻", "呵呵",
        "确实", "也是", "对呀", "对的", "是呀", "是的", "这样呀", "这样啊", "原来如此",
        "晚安", "晚安呀", "晚安啦", "晚安哦",
        "早点睡", "早点睡呀", "早点睡啦", "早点睡哦", "早睡",
        "早点休息", "早点休息呀", "早点休息啦", "早些休息", "好好休息", "快去睡吧",
        "先睡了", "先睡啦", "睡了", "睡啦", "去睡了", "去睡啦",
        "拜拜", "拜拜呀", "拜拜啦", "再见", "回见", "下次聊", "改天聊", "回头聊", "晚点聊", "明天聊",
        "先忙了", "先忙啦", "先去忙了", "去忙吧", "忙吧", "忙去吧", "先这样", "那先这样",
        "ok", "okay", "okk", "okkk", "k", "kk", "got it", "sounds good", "alright", "cool", "sure",
        "thanks", "thx", "ty", "thank you", "np", "no problem",
        "bye", "byebye", "bye bye", "good night", "goodnight", "gn", "night", "see you", "see ya", "ttyl",
        "haha", "hahaha", "lol", "hehe"
    ]

    public static func enrich(judge: JudgeResult, contextText: String, mode: AssistMode) -> JudgeResult {
        let hint = evaluate(judge: judge, contextText: contextText, mode: mode)
        if hint == judge.optionalNoReplyHint { return judge }
        var copy = judge
        copy.optionalNoReplyHint = hint
        return copy
    }

    public static func evaluate(judge: JudgeResult, contextText: String, mode: AssistMode) -> String? {
        guard mode == .screenshotReply || mode == .clipboardReply else { return nil }
        guard isCasualPolitenessIntent(judge.intent), isCoolDownPacing(judge.pacing) else { return nil }
        guard let latestOther = extractLatestOtherMessage(contextText) else { return nil }
        return isNaturalClosingUtterance(latestOther) ? noReplyHintText : nil
    }

    public static func isCasualPolitenessIntent(_ intent: String) -> Bool {
        let trimmed = intent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.contains("客套") || trimmed.contains("寒暄") || trimmed.contains("casual") || trimmed.contains("acknowledg")
    }

    public static func isCoolDownPacing(_ pacing: String) -> Bool {
        let trimmed = pacing.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.contains("留白")
            || trimmed.contains("降温")
            || trimmed.contains("收尾")
            || trimmed.contains("留痕")
            || trimmed.contains("稳妥")
            || trimmed.contains("cool")
            || trimmed.contains("close")
    }

    public static func extractLatestOtherMessage(_ contextText: String) -> String? {
        let meaningfulLines = contextText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.range(of: "^\\s*(?:聊天对象[:：]|截图类型[:：]|\\[时间[:：]|氛围线索[:：])", options: .regularExpression) == nil }

        guard let lastLine = meaningfulLines.last else { return nil }
        if lastLine.range(of: "^\\s*(?:\\[我]|我[:：])", options: .regularExpression) != nil {
            return nil
        }
        let stripped = lastLine.replacingOccurrences(
            of: "^\\s*(?:\\[对方(?:[·•][^\\]]*)?]|\\[消息\\d+]|对方[:：])\\s*",
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    public static func isNaturalClosingUtterance(_ rawMessage: String) -> Bool {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lowered = trimmed.lowercased()
        if interrogativeOrOpenBallCues.contains(where: { lowered.contains($0.lowercased()) }) {
            return false
        }
        let cleaned = stripDecorations(trimmed).lowercased()
        guard !cleaned.isEmpty else { return false }
        let compactLen = cleaned.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
        guard compactLen <= maxClosingCoreLength else { return false }
        if matchesClosingClause(cleaned) { return true }

        let punctClauses = cleaned
            .components(separatedBy: CharacterSet(charactersIn: ",，、!！。.~～"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if (2...3).contains(punctClauses.count) && punctClauses.allSatisfy(matchesClosingClause) {
            return true
        }
        let clauses = cleaned.components(separatedBy: CharacterSet(charactersIn: " \t,，、!！。.~～")).filter { !$0.isEmpty }
        if (2...3).contains(clauses.count) && clauses.allSatisfy(matchesClosingClause) {
            return true
        }
        return false
    }

    private static func matchesClosingClause(_ clause: String) -> Bool {
        let normalized = stripDecorations(clause).lowercased()
        guard !normalized.isEmpty else { return false }
        if closingPhrases.contains(normalized) { return true }

        var remaining = normalized
        var peeled = true
        while peeled && !remaining.isEmpty {
            peeled = false
            for prefix in leadingSoftenerPrefixes {
                if remaining.hasPrefix(prefix) && remaining.count > prefix.count {
                    let rest = String(remaining.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if closingPhrases.contains(rest) { return true }
                    if !rest.isEmpty {
                        remaining = rest
                        peeled = true
                        break
                    }
                }
            }
        }
        return closingPhrases.contains(remaining)
    }

    private static func stripDecorations(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "^[!！。.~～、，,\\s\\p{So}]+", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "[!！。.~～、，,\\s\\p{So}]+$", with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - On-Device Zero-Latency Pre-Send Draft Pulse ("发前分寸脉搏")

public enum DraftPulseSeverity: String, Equatable, Sendable {
    case calmInfo
    case cautionAmber
    case privacyAlert
}

public struct DraftPulseSignal: Equatable, Sendable {
    public let severity: DraftPulseSeverity
    public let shortTitle: String
    public let subtitle: String

    public init(severity: DraftPulseSeverity, shortTitle: String, subtitle: String) {
        self.severity = severity
        self.shortTitle = shortTitle
        self.subtitle = subtitle
    }
}

/// 100% on-device (<0.1ms, zero network, zero tokens) pre-send draft guardrail that quietly spots
/// high-regret patterns in the host text box before the user taps Send:
/// 1. Sensitive PII leakage (phone / ID card / bank card)
/// 2. Aggressive interrogation or chasing ("怎么一直不回", "到底几点", "??")
/// 3. Over-promising workplace commitments ("一定能上线", "出事我负责")
/// 4. Late-night emotional essays (23:00–05:00, >= 42 chars)
public enum DraftPulseAnalyzer {
    private static let chasingCues = [
        "到底", "怎么一直", "怎么不回", "已读不回", "几个意思", "为什么不", "能不能给个准话", "你到底",
        "做咩唔覆", "做乜唔覆", "点解唔回", "why aren't you replying", "still no reply", "why did you ignore"
    ]
    private static let positiveLaughCues = [
        "哈哈", "嘿嘿", "嘻嘻", "太好", "期待", "太赞", "太棒", "好耶", "哈哈", "lol", "haha", "awesome", "yay"
    ]
    private static let overPromiseCues = [
        "一定能上线", "肯定没问题", "绝对没问题", "保证没问题", "出事我负责", "出问题我负责", "包在我身上", "百分之百",
        "一定搞掂", "绝对搞掂", "i guarantee", "100% sure it will"
    ]
    private static let lateNightEmotionCues = [
        "难受", "失望", "委屈", "崩溃", "算了", "解释", "其实我", "我觉得你", "为什么",
        "disappointed", "exhausted", "overthinking"
    ]

    public static func analyze(
        draft: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DraftPulseSignal? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return nil }
        let lowered = trimmed.lowercased()

        // 1. Sensitive PII check (normalize spaces/hyphens/parentheses inside digit runs so
        //    "138-1234-5678", "138 1234 5678", "+852 9123 4567", "+1 (415) 555-0199" are all caught!)
        let compactDigits = trimmed.replacingOccurrences(of: "[\\s\\-().]+", with: "", options: .regularExpression)
        if compactDigits.range(
            of: "(?<!\\d)(?:(?:\\+?86)?1[3-9]\\d{9}|\\+852[5689]\\d{7}|\\+1\\d{10}|\\d{17}[0-9Xx]|\\d{16,19})(?!\\d)",
            options: .regularExpression
        ) != nil {
            return DraftPulseSignal(
                severity: .privacyAlert,
                shortTitle: "含敏感号码",
                subtitle: "确认隐私后再发"
            )
        }

        // 2. Aggressive chasing / interrogation tone (avoid false-positive on happy "哈哈真的吗？？")
        let questionCount = trimmed.filter { $0 == "?" || $0 == "？" }.count
        let exclamationCount = trimmed.filter { $0 == "!" || $0 == "！" }.count
        let hasChasingCue = chasingCues.contains { lowered.contains($0) }
        let hasPositiveCue = positiveLaughCues.contains { lowered.contains($0) }
        let hasHostilePunctuation = !hasPositiveCue && (questionCount >= 2 || exclamationCount >= 2)
        if hasChasingCue || hasHostilePunctuation {
            return DraftPulseSignal(
                severity: .cautionAmber,
                shortTitle: "语气偏冲 · 可软化",
                subtitle: "点此调柔 · 保留立场"
            )
        }

        // 3. Workplace over-commitment / liability risk
        if overPromiseCues.contains(where: { lowered.contains($0) }) {
            return DraftPulseSignal(
                severity: .cautionAmber,
                shortTitle: "含绝对承诺 · 留余地",
                subtitle: "建议留缓冲空间"
            )
        }

        // 4. Late-night emotional essay (23:00–04:59, >= 42 chars with emotional cues)
        let hour = calendar.component(.hour, from: now)
        let isLateNight = (hour >= 23 || hour < 5)
        if isLateNight && trimmed.count >= 42 && lateNightEmotionCues.contains(where: { lowered.contains($0) }) {
            return DraftPulseSignal(
                severity: .cautionAmber,
                shortTitle: "深夜长文 · 宜克制",
                subtitle: "点此精简 · 更从容"
            )
        }

        // 5. Calm preview when user already has a draft ready to polish
        let preview = String(trimmed.prefix(7))
        return DraftPulseSignal(
            severity: .calmInfo,
            shortTitle: "体检 / 润色草稿",
            subtitle: "「\(preview)…」可优化"
        )
    }
}
