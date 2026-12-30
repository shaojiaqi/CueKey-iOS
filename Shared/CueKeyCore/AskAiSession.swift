import Foundation

public struct ChatMessage: Codable, Equatable, Sendable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct AskAiTurn: Codable, Equatable, Sendable {
    public let role: String
    public let content: String
    public let sourceTag: String

    public init(role: String, content: String, sourceTag: String = "") {
        self.role = role
        self.content = content
        self.sourceTag = sourceTag
    }
}

public final class AskAiSession: @unchecked Sendable {
    public static let roleSystem = "system"
    public static let roleUser = "user"
    public static let roleAssistant = "assistant"
    public static let defaultMaxHistory = 10

    private let maxHistoryMessages: Int
    private var turns: [AskAiTurn] = []

    public init(maxHistoryMessages: Int = AskAiSession.defaultMaxHistory) {
        self.maxHistoryMessages = max(maxHistoryMessages, 2)
    }

    public func addUserTurn(_ content: String, sourceTag: String = "提问") {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        turns.append(AskAiTurn(role: Self.roleUser, content: clean, sourceTag: sourceTag))
        trimToWindow()
    }

    public func addAssistantTurn(_ content: String) {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        turns.append(AskAiTurn(role: Self.roleAssistant, content: clean))
        trimToWindow()
    }

    public func history() -> [AskAiTurn] {
        turns
    }

    public func turnCount() -> Int {
        turns.filter { $0.role == Self.roleUser }.count
    }

    public func lastAssistantReply() -> String? {
        turns.last(where: { $0.role == Self.roleAssistant })?.content
    }

    public func clear() {
        turns.removeAll()
    }

    public func buildRequestMessages(
        selfProfile: SelfProfile = SelfProfile(),
        replyLanguage: ReplyLanguage = .auto,
        now: Date = Date(),
        timeZone: TimeZone? = nil
    ) -> [ChatMessage] {
        var result = [
            ChatMessage(
                role: Self.roleSystem,
                content: Self.buildSystemPrompt(
                    selfProfile: selfProfile,
                    replyLanguage: replyLanguage,
                    now: now,
                    timeZone: timeZone
                )
            )
        ]
        for turn in turns {
            result.append(ChatMessage(role: turn.role, content: turn.content))
        }
        return result
    }

    private func trimToWindow() {
        while turns.count > maxHistoryMessages {
            turns.removeFirst()
        }
        while turns.count > 1 && turns.first?.role == Self.roleAssistant {
            turns.removeFirst()
        }
    }

    public static func buildSystemPrompt(
        selfProfile: SelfProfile = SelfProfile(),
        replyLanguage: ReplyLanguage = .auto,
        now: Date = Date(),
        timeZone: TimeZone? = nil
    ) -> String {
        let timeAnchor = TimeContextProvider.anchor(date: now, timeZone: timeZone)
        var parts = [
            "你是嵌入在手机输入法内的「随时问 AI」高效助手，回答将直接展示在紧凑的键盘面板中，并支持用户一键填入任意 App。",
            "真实时间锚点：\(timeAnchor.formatPromptHeader())",
            "时间推理规则：分析聊天记录、日程或截图中的「[时间: ...]」时，必须以当前真实时间和当前时段为基准进行跨天相对日期换算（例如昨天说的「明天」在今天就是「今天」），绝不照搬过时时间词。",
            "回答要求：结论先行、条理清晰、精炼实用，适合手机小屏快速阅读；若用户要求起草聊天开场白、邀约或回复，必须使用松弛克制的真人微信/IM口语（短平快、克制标点、禁止感叹号宣发腔如「太值得了！」「超棒！」，禁止「咱们/宝子/家人们」及公文套话），直接给出可发送成品文本，不要堆砌多余寒暄。",
            "语言要求：\(replyLanguage.promptInstruction)"
        ]
        if selfProfile.hasFacts() {
            parts.append("用户个人背景（仅作参考）：\(selfProfile.facts.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        if selfProfile.hasStyleOrTaboos() {
            parts.append("用户表达习惯与禁用词（必须遵守）：\(selfProfile.styleAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        if selfProfile.strictNoFabrication {
            parts.append("防捏造硬约束：严禁编造用户未提供的个人事实、数据或不存在的 API/链接；不确定的信息直接明确说明。")
        }
        return parts.joined(separator: "\n")
    }
}
