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
        let trimmed = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("随口客套") || trimmed.contains("随口寒暄")
    }

    public static func isCoolDownPacing(_ pacing: String) -> Bool {
        let trimmed = pacing.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("留白") || trimmed.contains("降温")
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
