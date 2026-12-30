import Foundation

public enum PixelToneHint: String, Codable, Equatable, Sendable {
    case unknown
    case selfTint
    case otherTint
}

/// Normalized OCR text line in [0.0, 1.0] top-left screen coordinates.
public struct OcrTextLine: Equatable, Sendable {
    public let text: String
    public let leftRatio: Float
    public let topRatio: Float
    public let rightRatio: Float
    public let bottomRatio: Float
    public let pixelToneHint: PixelToneHint

    public init(
        text: String,
        leftRatio: Float,
        topRatio: Float,
        rightRatio: Float,
        bottomRatio: Float,
        pixelToneHint: PixelToneHint = .unknown
    ) {
        self.text = text
        self.leftRatio = leftRatio
        self.topRatio = topRatio
        self.rightRatio = rightRatio
        self.bottomRatio = bottomRatio
        self.pixelToneHint = pixelToneHint
    }

    public var centerXRatio: Float { (leftRatio + rightRatio) / 2.0 }
    public var widthRatio: Float { max(rightRatio - leftRatio, 0) }
    public var heightRatio: Float { max(bottomRatio - topRatio, 0) }
}

public enum MessageSpeaker: String, Codable, Equatable, Sendable {
    case other = "OTHER"
    case selfSpeaker = "SELF"
}

public struct ParsedChatMessage: Codable, Equatable, Sendable {
    public let speaker: MessageSpeaker
    public let senderName: String?
    public let text: String
    public let topRatio: Float
    public let bottomRatio: Float

    public init(
        speaker: MessageSpeaker,
        senderName: String? = nil,
        text: String,
        topRatio: Float,
        bottomRatio: Float
    ) {
        self.speaker = speaker
        self.senderName = senderName
        self.text = text
        self.topRatio = topRatio
        self.bottomRatio = bottomRatio
    }
}

public struct ParsedChatScreenshot: Codable, Equatable, Sendable {
    public let detectedContactName: String?
    public let messages: [ParsedChatMessage]
    public let formattedTranscript: String
    public let totalCharCount: Int
    public let looksLikeImageHeavy: Bool
    public let rawLineCount: Int
    public let timestamps: [String]
    public let isGroupChat: Bool
    public let hasDetectedBottomInputBar: Bool
    public let hasDetectedOwnKeyboard: Bool

    public init(
        detectedContactName: String?,
        messages: [ParsedChatMessage],
        formattedTranscript: String,
        totalCharCount: Int,
        looksLikeImageHeavy: Bool,
        rawLineCount: Int,
        timestamps: [String],
        isGroupChat: Bool,
        hasDetectedBottomInputBar: Bool = false,
        hasDetectedOwnKeyboard: Bool = false
    ) {
        self.detectedContactName = detectedContactName
        self.messages = messages
        self.formattedTranscript = formattedTranscript
        self.totalCharCount = totalCharCount
        self.looksLikeImageHeavy = looksLikeImageHeavy
        self.rawLineCount = rawLineCount
        self.timestamps = timestamps
        self.isGroupChat = isGroupChat
        self.hasDetectedBottomInputBar = hasDetectedBottomInputBar
        self.hasDetectedOwnKeyboard = hasDetectedOwnKeyboard
    }

    /// Strict two-sided check (both OTHER and SELF text bubbles present).
    public var hasTwoSidedConversation: Bool {
        let hasOther = messages.contains { $0.speaker == .other && $0.text != ChatScreenshotLayoutParser.imagePlaceholder }
        let hasSelf = messages.contains { $0.speaker == .selfSpeaker && $0.text != ChatScreenshotLayoutParser.imagePlaceholder }
        return hasOther && hasSelf
    }

    /// Relaxed ReplayKit live conversation gate:
    /// Accepts both two-sided chats AND realistic single-side text chats (e.g., SELF sent an image
    /// with no text while OTHER sent text bubbles, or OTHER sent multiple opening messages) as long
    /// as chat UI frame signals exist (contact header, timestamp, bottom input bar, own keyboard,
    /// or image bubble) and the screen is not iOS Settings / Home / non-chat system UI.
    public var hasLiveChatContent: Bool {
        if hasTwoSidedConversation { return true }
        let validOther = messages.filter { $0.speaker == .other && $0.text != ChatScreenshotLayoutParser.imagePlaceholder }
        guard !validOther.isEmpty else { return false }
        let hasAnySelf = messages.contains { $0.speaker == .selfSpeaker }
        let hasChatFrameSignal = hasAnySelf
            || detectedContactName != nil
            || !timestamps.isEmpty
            || hasDetectedBottomInputBar
            || hasDetectedOwnKeyboard
        guard hasChatFrameSignal else { return false }
        return !ChatScreenshotLayoutParser.looksLikeNonChatSystemPage(messages: messages, contactName: detectedContactName)
    }

    public var latestOtherMessages: [String] {
        messages
            .filter {
                $0.speaker == .other &&
                    $0.text != ChatScreenshotLayoutParser.imagePlaceholder &&
                    !ChatScreenshotLayoutParser.isOcrNoiseFragment($0.text)
            }
            .map(\.text)
    }
}

/// Deterministic layout parser converting normalized Apple Vision OCR lines into structured
/// `[对方]` / `[我]` / `[对方·群成员]` transcripts with WeChat unread badge filtering, top-bar
/// contact recognition, centered timestamp preservation, own-keyboard auto-cropping, and
/// two-sided conversation gating for ReplayKit live mode.
public enum ChatScreenshotLayoutParser {
    private static let statusBarMaxY: Float = 0.045
    private static let headerMaxY: Float = 0.105
    private static let headerCoreMinY: Float = 0.045
    private static let headerCoreMaxY: Float = 0.095
    private static let bottomInputFallbackMinY: Float = 0.925
    private static let bottomInputDetectMinY: Float = 0.88
    public static let imageHeavyCharThreshold = 12
    public static let imagePlaceholder = "[图片]"
    private static let tinyImageHeightRatioToBody: Float = 0.62
    private static let minValidChatLineHeightRatio: Float = 0.0165
    private static let maxValidChatLineHeightRatio: Float = 0.056

    private static let timestampPattern =
        "^(?:" +
        "(?:(?:昨天|前天|今天)\\s*)?(?:上午|下午|晚上|凌晨|中午|早上)?\\s*\\d{1,2}[:：]\\d{2}" +
        "|(?:AM|PM)\\s*\\d{1,2}[:：]\\d{2}" +
        "|\\d{1,2}[:：]\\d{2}\\s*(?:AM|PM)" +
        "|\\d{4}[-/年]\\d{1,2}[-/月]\\d{1,2}日?(?:\\s*(?:上午|下午|晚上|凌晨|中午|早上|AM|PM)?\\s*\\d{1,2}[:：]\\d{2})?" +
        "|\\d{1,2}月\\d{1,2}日(?:\\s*(?:上午|下午|晚上|凌晨|中午|早上|AM|PM)?\\s*\\d{1,2}[:：]\\d{2})?" +
        "|(?:星期|周)[一二三四五六日天](?:\\s*(?:上午|下午|晚上|凌晨|中午|早上|AM|PM)?\\s*\\d{1,2}[:：]\\d{2})?" +
        "|(?:Yesterday|Today|Mon|Tue|Wed|Thu|Fri|Sat|Sun)(?:,?\\s*(?:AM|PM)?\\s*\\d{1,2}:\\d{2}(?:\\s*(?:AM|PM))?)?" +
        ")$"

    private static let systemNoticePattern =
        "(?:撤回了一条消息|已是好友|以下为新消息|拍了拍|邀请.*加入群聊|开启了朋友验证|以上是打招呼的内容|你已添加了|现在可以开始聊天了|消息已发出，但被对方拒收|对方正在输入)"

    private static let bottomChromeKeywords = [
        "按住说话", "按住 说话", "复制示例消息", "填入直白草稿",
        "沙盒输入框", "在这里测试", "点击键盘里的候选", "先研判局势"
    ]

    private static let bottomInputPlaceholderPattern =
        "^(?:信息(?:\\.{2,3}|…)?|发消息(?:\\.{2,3}|…)?|输入消息(?:\\.{2,3}|…)?|输入内容(?:\\.{2,3}|…)?|按住\\s*说话|说点什么(?:\\.{2,3}|…)?|聊点什么(?:\\.{2,3}|…)?|Message(?:\\.{2,3}|…)?|Type a message(?:\\.{2,3}|…)?|Send a message(?:\\.{2,3}|…)?|Write a message(?:\\.{2,3}|…)?|Say something(?:\\.{2,3}|…)?)$"

    private static let bottomSendButtonPattern = "^(?:发送|Send)$"

    private static let bubbleDeliveryStatusPattern =
        "^(?:已发送|已送达|已送達|已读|已讀|未读|未讀|发送中|发送失败|Sent|Delivered|Read|Seen|Sending)$"

    private static let ownKeyboardStrongSignatures = [
        "读剪贴板", "体检草稿", "换一批", "读输入框问", "读剪贴板问", "读截图问",
        "+追加剪贴板", "用 VL 看图", "改用 VL 看画面", "先研判局势，再生成建议",
        "读快捷指令", "读屏幕分析", "语音直出", "语音润色"
    ]

    private static let ownKeyboardToolbarTokens: Set<String> = [
        "回消息", "问 AI", "问AI", "读截图", "帮我写", "破冰", "清屏", "收起",
        "切键盘", "语音改", "@符", "自然接话", "轻松幽默", "情绪承接", "温和推进", "留白拉扯", "礼貌收尾"
    ]

    private static let headerIgnoreTokens: Set<String> = [
        "<", "←", "‹", "«", "×", "x", "X", "...", "···", "•••", "⋮", "返回", "搜索", "微信",
        "CueKey", "CueKey · 分寸键盘", "CueKey 分寸键盘", "分寸键盘",
        "AI 研判键盘", "AI研判键盘", "引导", "模型", "档案", "风格", "沙盒"
    ]

    private static let commonShortReplies: Set<String> = [
        "好", "嗯", "行", "哦", "噢", "是", "对", "不", "没", "哈", "好的", "嗯嗯", "行啊",
        "收到", "可以", "没问题", "谢谢", "晚安", "早安", "ok", "OK", "Ok", "yes", "no"
    ]

    public static func parse(_ rawLines: [OcrTextLine], selfDisplayName: String? = nil) -> ParsedChatScreenshot {
        let cleaned = rawLines
            .map { OcrTextLine(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), leftRatio: $0.leftRatio, topRatio: $0.topRatio, rightRatio: $0.rightRatio, bottomRatio: $0.bottomRatio, pixelToneHint: $0.pixelToneHint) }
            .filter { !$0.text.isEmpty }
            .sorted { lhs, rhs in
                if lhs.topRatio != rhs.topRatio { return lhs.topRatio < rhs.topRatio }
                return lhs.leftRatio < rhs.leftRatio
            }

        if cleaned.isEmpty {
            return ParsedChatScreenshot(
                detectedContactName: nil,
                messages: [],
                formattedTranscript: "",
                totalCharCount: 0,
                looksLikeImageHeavy: true,
                rawLineCount: 0,
                timestamps: [],
                isGroupChat: false
            )
        }

        let ownKeyboardCutoffY = detectOwnKeyboardTopY(cleaned)
        let dynamicBottomInputY = detectBottomInputBarTopY(cleaned, ownKeyboardCutoffY: ownKeyboardCutoffY)
        let effectiveBottomCutoffY = dynamicBottomInputY.map { $0 - 0.008 } ?? bottomInputFallbackMinY

        let bodyAndHeader = cleaned.filter { line in
            let inStatusBar = line.bottomRatio <= statusBarMaxY || line.topRatio < 0.036
            let inOwnKeyboard = ownKeyboardCutoffY.map { line.topRatio >= $0 - 0.006 } ?? false
            let inBottomArea = line.topRatio >= effectiveBottomCutoffY
            let isBottomControl = line.topRatio >= 0.72 && (
                isBottomChromeLine(line.text) ||
                    isBottomSendButton(line) ||
                    isBottomInputPlaceholder(line.text)
            )
            let isAppChrome = isAppChromeLine(line.text)
            return !inStatusBar && !inOwnKeyboard && !inBottomArea && !isBottomControl && !isAppChrome
        }

        let headerResult = extractHeaderContact(bodyAndHeader)
        let detectedContactName = headerResult.contactName
        let headerCutoffY = headerResult.cutoffY

        var timestampLines: [OcrTextLine] = []
        var chatLines: [OcrTextLine] = []
        for line in bodyAndHeader {
            if line.topRatio <= headerCutoffY { continue }
            if isSystemNotice(line) { continue }
            if isBottomChromeLine(line.text) { continue }
            if isBubbleDeliveryStatus(line) { continue }
            if isStandaloneFileCardStatus(line.text) { continue }
            if line.heightRatio > maxValidChatLineHeightRatio { continue }
            if isChatTimestamp(line) {
                timestampLines.append(line)
            } else if isOcrNoiseFragment(line.text) {
                continue
            } else {
                chatLines.append(line)
            }
        }

        let filteredChatLines = stripPinnedGroupAnnouncementBanner(
            chatLines,
            headerCutoffY: headerCutoffY,
            isGroupChat: headerResult.isGroupChat
        )

        let initialClassified = filteredChatLines.map { classifyLine($0, contactName: detectedContactName) }
        let timestampYs = timestampLines.map(\.topRatio)
        let reconciled = reconcileSameBubbleContinuations(initialClassified, timestampYs: timestampYs)
        let referenceBodyHeight = computeReferenceBodyHeight(filteredChatLines)
        let classified = collapseDenseTinyImageBlocks(reconciled, timestampYs: timestampYs, referenceBodyHeight: referenceBodyHeight)
        let mergedMessages = mergeBubblesAndGroupSenders(classified, timestampYs: timestampYs, selfDisplayName: selfDisplayName)
        let messages = mergedMessages.compactMap { msg -> ParsedChatMessage? in
            if msg.text == imagePlaceholder { return msg }
            let cleanedText = stripInlineBubbleTimestamp(msg.text)
            guard !cleanedText.isEmpty, !isOcrNoiseFragment(cleanedText) else { return nil }
            if cleanedText == msg.text { return msg }
            return ParsedChatMessage(
                speaker: msg.speaker,
                senderName: msg.senderName,
                text: cleanedText,
                topRatio: msg.topRatio,
                bottomRatio: msg.bottomRatio
            )
        }

        struct TimelineEntry {
            let topRatio: Float
            let orderPriority: Int
            let formatted: String
        }
        var timeline: [TimelineEntry] = []
        for ts in timestampLines {
            timeline.append(TimelineEntry(topRatio: ts.topRatio, orderPriority: 0, formatted: "[时间: \(ts.text)]"))
        }
        for msg in messages {
            let tag: String
            if msg.speaker == .selfSpeaker {
                tag = "[我]"
            } else if let sender = msg.senderName, !sender.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                tag = "[对方·\(sender)]"
            } else {
                tag = "[对方]"
            }
            timeline.append(TimelineEntry(topRatio: msg.topRatio, orderPriority: 1, formatted: "\(tag) \(msg.text)"))
        }
        timeline.sort { lhs, rhs in
            if lhs.topRatio != rhs.topRatio { return lhs.topRatio < rhs.topRatio }
            return lhs.orderPriority < rhs.orderPriority
        }

        var transcriptLines: [String] = []
        if let name = detectedContactName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcriptLines.append("聊天对象：\(name)")
        }
        transcriptLines.append(contentsOf: timeline.map(\.formatted))

        let totalChars = messages.reduce(0) { acc, msg in
            if msg.text == imagePlaceholder { return acc }
            return acc + msg.text.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count
        }

        return ParsedChatScreenshot(
            detectedContactName: detectedContactName,
            messages: messages,
            formattedTranscript: transcriptLines.joined(separator: "\n"),
            totalCharCount: totalChars,
            looksLikeImageHeavy: totalChars < imageHeavyCharThreshold,
            rawLineCount: cleaned.count,
            timestamps: timestampLines.map(\.text),
            isGroupChat: headerResult.isGroupChat || messages.contains { !($0.senderName ?? "").isEmpty },
            hasDetectedBottomInputBar: dynamicBottomInputY != nil,
            hasDetectedOwnKeyboard: ownKeyboardCutoffY != nil
        )
    }

    /// Filters obvious non-chat system pages (e.g. iOS Settings or SpringBoard Home Screen).
    public static func looksLikeNonChatSystemPage(messages: [ParsedChatMessage], contactName: String?) -> Bool {
        let systemTitles: Set<String> = ["设置", "Settings", "通用", "General", "快捷指令", "Shortcuts", "App Store"]
        if let name = contactName?.trimmingCharacters(in: .whitespacesAndNewlines), systemTitles.contains(name) {
            return true
        }
        let settingsTokens = ["飞行模式", "无线局域网", "蓝牙", "蜂窝网络", "个人热点", "通知", "专注模式", "屏幕使用时间", "通用", "控制中心", "Airplane Mode", "Wi-Fi", "Bluetooth", "Cellular"]
        let hitCount = messages.filter { msg in
            settingsTokens.contains { msg.text == $0 || msg.text.hasPrefix($0) }
        }.count
        return hitCount >= 3
    }

    /// Filters OCR fragments from sticker word-art or screenshot-in-screenshot thumbnails
    /// (such as `"小）"`, `"）"`, `"Z"`, `"ZZZ"`, or pure stray punctuation) while preserving
    /// legitimate short replies (`"好"`, `"嗯"`, `"晚安"`, `"ok"`, `"好？"`, `"嗯！"`).
    public static func isOcrNoiseFragment(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == imagePlaceholder { return true }

        // Reject pure symbols / punctuation with zero CJK, Latin letters, or digits
        let hasMeaningfulChar = trimmed.unicodeScalars.contains { scalar in
            CharacterSet.alphanumerics.contains(scalar) ||
                (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) ||
                (scalar.value >= 0x3400 && scalar.value <= 0x4DBF)
        }
        if !hasMeaningfulChar { return true }

        // Reject sleep-sticker / lone ASCII letter OCR artifacts ("Z", "z", "zz", "ZZZ", "x", "I")
        if matchesRegex(trimmed, pattern: "^(?:[zZ]{1,5}|[A-Za-z])$") {
            return true
        }

        // Reject ultra-short fragments (<= 2 chars) containing stray brackets/delimiters (e.g. "小）", "（a", "1)")
        let strayDelimiters = CharacterSet(charactersIn: "）)（(][}{】】【「」><\\/|_*=·•:：;；,，.。")
        if trimmed.count <= 2 && trimmed.unicodeScalars.contains(where: { strayDelimiters.contains($0) }) {
            return true
        }

        // Reject short fragments (<= 4 chars) with unbalanced closing/opening parentheses or brackets
        if trimmed.count <= 4 {
            let openCount = trimmed.filter { "（([【「{".contains($0) }.count
            let closeCount = trimmed.filter { "）)]】」}".contains($0) }.count
            if openCount != closeCount {
                return true
            }
        }

        return false
    }

    /// Merges newly recognized OTHER messages into an existing rolling window of recent unique messages (up to `limit`).
    public static func mergeRecentOtherMessages(existing: [String], incoming: [String], limit: Int = 6) -> [String] {
        var ordered = existing.filter { !isOcrNoiseFragment($0) }
        for msg in incoming {
            let clean = msg.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean != imagePlaceholder, !isOcrNoiseFragment(clean) else { continue }
            if let idx = ordered.firstIndex(of: clean) {
                ordered.remove(at: idx)
            }
            ordered.append(clean)
        }
        if ordered.count > limit {
            return Array(ordered.suffix(limit))
        }
        return ordered
    }

    // MARK: - Header & Contact Extraction

    private struct HeaderExtraction {
        let contactName: String?
        let cutoffY: Float
        let isGroupChat: Bool
    }

    private static func extractHeaderContact(_ lines: [OcrTextLine]) -> HeaderExtraction {
        let mockRegex = try? NSRegularExpression(pattern: "^(?:模拟对话|聊天记录|对话)\\s*[·.•:：\\-\\s]+\\s*(.+)$")
        if let mockRegex,
           let mockHeader = lines.first(where: {
               $0.topRatio <= 0.22 && mockRegex.firstMatch(in: $0.text, range: NSRange($0.text.startIndex..., in: $0.text)) != nil
           }),
           let match = mockRegex.firstMatch(in: mockHeader.text, range: NSRange(mockHeader.text.startIndex..., in: mockHeader.text)),
           let r = Range(match.range(at: 1), in: mockHeader.text) {
            let rawGroup = String(mockHeader.text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            let isGroup = containsRegex(rawGroup, pattern: "\\s*[（(]\\s*\\d+\\s*[)）]\\s*$")
            return HeaderExtraction(contactName: cleanContactName(rawGroup), cutoffY: mockHeader.bottomRatio + 0.008, isGroupChat: isGroup)
        }

        let headerBandLines = lines.filter { $0.topRatio >= 0.040 && $0.topRatio <= headerMaxY && $0.bottomRatio <= 0.120 }
        let navEdgeAnchorY = headerBandLines
            .filter { isHeaderEdgeRegion($0) || headerIgnoreTokens.contains($0.text) || isUnreadBadgeToken($0.text) }
            .map(\.topRatio)
            .min()

        let headerCandidates = headerBandLines.filter { line in
            !matchesRegex(line.text, pattern: timestampPattern, caseInsensitive: true) &&
                !headerIgnoreTokens.contains(line.text) &&
                !isUnreadBadgeToken(line.text) &&
                !isHeaderEdgeRegion(line) &&
                !isHeaderFileStatusNoise(line.text)
        }

        var bestLine: OcrTextLine?
        var bestName: String?
        var bestScore = -1

        for line in headerCandidates {
            guard let cleanedName = cleanContactName(line.text) else { continue }
            if cleanedName.count > 28 || cleanedName.contains("。") || cleanedName.contains("？") { continue }
            var score = 10
            if line.centerXRatio >= 0.22 && line.centerXRatio <= 0.78 {
                score += 40
                let centerProximity = Int(max(0.30 - abs(line.centerXRatio - 0.50), 0) * 40.0)
                score += centerProximity
            }
            if line.topRatio >= headerCoreMinY && line.topRatio <= headerCoreMaxY {
                score += 20
            } else {
                score += 5
            }
            if let anchorY = navEdgeAnchorY, abs(line.topRatio - anchorY) <= 0.018 {
                score += 8
            }
            if (1...24).contains(cleanedName.count) { score += 10 }
            if score > bestScore {
                bestScore = score
                bestName = cleanedName
                bestLine = line
            }
        }

        let cutoffY: Float
        if let bestLine {
            let sameRowBottom = headerBandLines
                .filter { abs($0.topRatio - bestLine.topRatio) <= 0.025 }
                .map(\.bottomRatio)
                .max() ?? bestLine.bottomRatio
            cutoffY = max(bestLine.bottomRatio, sameRowBottom) + 0.008
        } else {
            cutoffY = 0
        }

        let isGroup = bestLine.map { containsRegex($0.text, pattern: "\\s*[（(]\\s*\\d+\\s*[)）]\\s*$") } ?? false
        return HeaderExtraction(contactName: bestName, cutoffY: cutoffY, isGroupChat: isGroup)
    }

    private static func isHeaderFileStatusNoise(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return containsRegex(trimmed, pattern: "(?:(?:^|[^A-Za-z])\\d+(?:\\.\\d+)?\\s*(?:KB|MB|GB|TB)(?![A-Za-z])|未下载|已下载|已过期|下载中|正在下载|已失效|查看原图)", caseInsensitive: true)
    }

    private static func isStandaloneFileCardStatus(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return matchesRegex(trimmed, pattern: "^(?:\\d+(?:\\.\\d+)?\\s*(?:KB|MB|GB|TB)(?:\\s*(?:未下载|已下载|已过期|下载中|正在下载|已失效))?|未下载|已下载|已过期|下载中|正在下载|已失效|查看原图)$", caseInsensitive: true)
    }

    private static func isUnreadBadgeToken(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        return matchesRegex(trimmed, pattern: "^[<←‹«\\s（(\\[]*\\d+\\+?[)）\\]\\s>]*$")
    }

    private static func isHeaderEdgeRegion(_ line: OcrTextLine) -> Bool {
        if line.rightRatio <= 0.20 { return true }
        if line.leftRatio >= 0.80 { return true }
        if line.centerXRatio < 0.18 || line.centerXRatio > 0.82 { return true }
        return false
    }

    private static func cleanContactName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isUnreadBadgeToken(name) || isHeaderFileStatusNoise(name) { return nil }
        name = name.replacingOccurrences(of: "^[<←‹«\\s]+", with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "[…·•⋮\\s]+$", with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "\\s*[（(]\\s*\\d+\\s*[)）]\\s*$", with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: "^\\s*[（(\\[]?\\d+\\+?[)）\\]]?\\s+", with: "", options: .regularExpression)
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || headerIgnoreTokens.contains(name) { return nil }
        if isUnreadBadgeToken(name) || isHeaderFileStatusNoise(name) { return nil }
        if matchesRegex(name, pattern: "^[0-9+:：\\-/.%()（）\\[\\]]+$") { return nil }
        return name
    }

    // MARK: - Line Filtering

    private static func isSystemNotice(_ line: OcrTextLine) -> Bool {
        containsRegex(line.text.trimmingCharacters(in: .whitespacesAndNewlines), pattern: systemNoticePattern)
    }

    /// Filters WeChat's pinned group announcement / notice banner pinned directly below the navigation bar
    /// (e.g. `Jiaqi: hello 各位小伙伴～！ 我想了想，还是需...` or `[群公告] ...`), which spans nearly
    /// full screen width and otherwise leaks into the transcript as an `[对方]` message.
    private static func stripPinnedGroupAnnouncementBanner(
        _ chatLines: [OcrTextLine],
        headerCutoffY: Float,
        isGroupChat: Bool
    ) -> [OcrTextLine] {
        guard !chatLines.isEmpty else { return chatLines }
        let bannerStartMaxY = max(headerCutoffY + 0.085, 0.195)
        let bannerEndMaxY = max(headerCutoffY + 0.125, 0.225)
        let first = chatLines[0]
        guard first.topRatio <= bannerStartMaxY,
              first.pixelToneHint != .selfTint,
              !(first.leftRatio >= 0.25 && first.centerXRatio >= 0.55) else {
            return chatLines
        }

        // Gather the tight top banner cluster (1-3 wrapped lines inside the same pinned card).
        var clusterEnd = 1
        var prev = first
        while clusterEnd < min(chatLines.count, 3) {
            let next = chatLines[clusterEnd]
            let gap = next.topRatio - prev.bottomRatio
            let maxWrapGap = max(0.024, prev.heightRatio * 1.40)
            guard next.topRatio <= bannerEndMaxY,
                  next.pixelToneHint != .selfTint,
                  !(next.leftRatio >= 0.25 && next.centerXRatio >= 0.55),
                  gap >= -0.008 && gap <= maxWrapGap,
                  abs(next.leftRatio - first.leftRatio) <= 0.06 else {
                break
            }
            prev = next
            clusterEnd += 1
        }

        let cluster = Array(chatLines[0..<clusterEnd])
        let firstText = first.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lastText = cluster[cluster.count - 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
        let minLeft = cluster.map(\.leftRatio).min() ?? first.leftRatio
        let maxRight = cluster.map(\.rightRatio).max() ?? first.rightRatio
        let combinedSpan = maxRight - minLeft

        let hasExplicitAnnouncementPrefix =
            firstText.hasPrefix("群公告") ||
            firstText.hasPrefix("[群公告]") ||
            firstText.hasPrefix("【群公告】") ||
            firstText.hasPrefix("公告：") ||
            firstText.hasPrefix("公告:") ||
            firstText.hasPrefix("群待办") ||
            firstText.hasPrefix("置顶")

        let spansIntoAvatarMargin = cluster.contains { $0.leftRatio < 0.145 && $0.rightRatio >= 0.70 }
        let endsWithTruncationEllipsis = lastText.hasSuffix("...") || lastText.hasSuffix("…") || lastText.hasSuffix("..")
        let looksLikeTopPinnedAuthorNotice =
            first.topRatio <= max(headerCutoffY + 0.060, 0.175) &&
            combinedSpan >= 0.54 &&
            looksLikeQuoteBarText(firstText) &&
            (endsWithTruncationEllipsis || minLeft < 0.165 || first.widthRatio >= 0.58)

        let looksLikeTruncatedGroupBanner =
            isGroupChat &&
            first.topRatio <= max(headerCutoffY + 0.075, 0.185) &&
            combinedSpan >= 0.56 &&
            endsWithTruncationEllipsis

        let isPinnedBanner = hasExplicitAnnouncementPrefix ||
            (isGroupChat && spansIntoAvatarMargin) ||
            looksLikeTruncatedGroupBanner ||
            (isGroupChat && looksLikeTopPinnedAuthorNotice)

        guard isPinnedBanner else { return chatLines }
        return Array(chatLines.dropFirst(clusterEnd))
    }

    private static func isChatTimestamp(_ line: OcrTextLine) -> Bool {
        let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard matchesRegex(text, pattern: timestampPattern, caseInsensitive: true) else { return false }
        let isCentered = line.centerXRatio >= 0.25 && line.centerXRatio <= 0.75 && line.widthRatio <= 0.56
        let isCompactStandalone = matchesRegex(text, pattern: "^(?:(?:AM|PM)\\s*)?\\d{1,2}[:：]\\d{2}(?:\\s*(?:AM|PM))?$", caseInsensitive: true)
        return isCentered || isCompactStandalone
    }

    private static func detectOwnKeyboardTopY(_ lines: [OcrTextLine]) -> Float? {
        let lowerLines = lines.filter { $0.topRatio >= 0.30 }
        guard !lowerLines.isEmpty else { return nil }

        let strongHits = lowerLines.filter { line in
            let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return ownKeyboardStrongSignatures.contains(where: { t.contains($0) }) ||
                (t == "回消息" && line.widthRatio <= 0.25) ||
                (t.hasPrefix("回消息") && t.contains("问") && t.count <= 12)
        }
        let toolbarHits = lowerLines.filter { line in
            let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return ownKeyboardToolbarTokens.contains(t) ||
                t.hasPrefix("已自动识别对象：") ||
                t.hasPrefix("识别到对象：") ||
                t.hasPrefix("云端 VL：")
        }

        let anchorY: Float
        if let minStrong = strongHits.map(\.topRatio).min() {
            anchorY = minStrong
        } else if toolbarHits.count >= 2, let minToolbar = toolbarHits.map(\.topRatio).min() {
            anchorY = minToolbar
        } else {
            return nil
        }

        let row1Above = toolbarHits
            .filter { $0.topRatio >= anchorY - 0.16 && $0.topRatio <= anchorY }
            .map(\.topRatio)
            .min()

        return row1Above.map { min(anchorY, $0) } ?? anchorY
    }

    private static func detectBottomInputBarTopY(_ lines: [OcrTextLine], ownKeyboardCutoffY: Float?) -> Float? {
        lines.filter { line in
            let inBottomZone = line.topRatio >= bottomInputDetectMinY
            let justAboveOwnKeyboard = ownKeyboardCutoffY.map {
                line.topRatio >= $0 - 0.09 && line.topRatio <= $0 - 0.006
            } ?? false
            return (inBottomZone || justAboveOwnKeyboard) && (
                isBottomInputPlaceholder(line.text) ||
                    isBottomSendButton(line) ||
                    isBottomChromeLine(line.text)
            )
        }.map(\.topRatio).min()
    }

    private static func isBottomInputPlaceholder(_ text: String) -> Bool {
        matchesRegex(text.trimmingCharacters(in: .whitespacesAndNewlines), pattern: bottomInputPlaceholderPattern, caseInsensitive: true)
    }

    private static func isBottomSendButton(_ line: OcrTextLine) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard matchesRegex(t, pattern: bottomSendButtonPattern, caseInsensitive: true) else { return false }
        return line.leftRatio >= 0.70 || line.widthRatio <= 0.25
    }

    private static func isBubbleDeliveryStatus(_ line: OcrTextLine) -> Bool {
        let t = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard matchesRegex(t, pattern: bubbleDeliveryStatusPattern, caseInsensitive: true) else { return false }
        return line.rightRatio >= 0.72 &&
            line.centerXRatio >= 0.65 &&
            line.widthRatio <= 0.24 &&
            line.pixelToneHint != .selfTint
    }

    private static func isBottomChromeLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if headerIgnoreTokens.contains(t) { return true }
        return bottomChromeKeywords.contains { t.localizedCaseInsensitiveContains($0) }
    }

    private static func isAppChromeLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t == "CueKey" ||
            t == "CueKey · 分寸键盘" ||
            t == "CueKey 分寸键盘" ||
            t == "分寸键盘" ||
            t == "AI 研判键盘" ||
            t == "AI研判键盘" ||
            t.hasPrefix("先研判局势")
    }

    // MARK: - Classification & Bubble Merging

    private struct ClassifiedLine {
        let line: OcrTextLine
        var speaker: MessageSpeaker
        let text: String
        let isImagePlaceholder: Bool
    }

    private static func classifyLine(_ line: OcrTextLine, contactName: String?) -> ClassifiedLine {
        let raw = line.text
        let leftMargin = line.leftRatio
        let rightMargin = max(1.0 - line.rightRatio, 0)
        let center = line.centerXRatio
        let isShort = line.widthRatio < 0.25

        let isStrongRightGeometry = center >= 0.56 && leftMargin > rightMargin + 0.05
        let isRightAlignedQuotePosition = line.rightRatio >= 0.72 && leftMargin > rightMargin + 0.04

        if !isRightAlignedQuotePosition && line.pixelToneHint != .selfTint {
            if raw.hasPrefix("我：") || raw.hasPrefix("我:") {
                let stripped = String(raw.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                return ClassifiedLine(line: line, speaker: .selfSpeaker, text: stripped, isImagePlaceholder: false)
            }
            if let contactName, !contactName.isEmpty,
               (raw.hasPrefix("\(contactName)：") || raw.hasPrefix("\(contactName):")) {
                let stripped = String(raw.dropFirst(contactName.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                return ClassifiedLine(line: line, speaker: .other, text: stripped, isImagePlaceholder: false)
            }
        }

        // Extreme far-left avatar/edge noise check AND left-side colored share-card guard:
        // Never allow left-aligned colored cards (mini-programs, red envelopes, Xiaohongshu shares anchored
        // at left <= 0.175, width >= 0.22, right <= 0.66) to invert into [我], while preserving
        // wide 375pt WeChat green self bubbles (left ≈ 0.185, right ≈ 0.80) and their short wrapped tails (width < 0.22).
        let isExtremeLeftAvatarArtifact = line.leftRatio < 0.145 && line.rightRatio < 0.45
        let isStrongLeftColoredCard = line.leftRatio <= 0.175 && line.rightRatio <= 0.66 && line.widthRatio >= 0.22 && center <= 0.43

        let speaker: MessageSpeaker
        if line.pixelToneHint == .selfTint && !isExtremeLeftAvatarArtifact && !isStrongLeftColoredCard {
            speaker = .selfSpeaker
        } else if isStrongRightGeometry && line.pixelToneHint != .otherTint {
            speaker = .selfSpeaker
        } else if line.pixelToneHint == .otherTint {
            speaker = .other
        } else if center <= 0.44 && rightMargin > leftMargin + 0.05 {
            speaker = .other
        } else if isShort && center > 0.50 {
            speaker = .selfSpeaker
        } else if isShort && center <= 0.50 {
            speaker = .other
        } else if leftMargin > rightMargin + 0.025 {
            speaker = .selfSpeaker
        } else {
            speaker = .other
        }

        return ClassifiedLine(line: line, speaker: speaker, text: raw, isImagePlaceholder: false)
    }

    private static func reconcileSameBubbleContinuations(
        _ lines: [ClassifiedLine],
        timestampYs: [Float]
    ) -> [ClassifiedLine] {
        guard lines.count >= 2 else { return lines }
        var adjusted = lines
        var bubbleSpeaker = adjusted[0].speaker
        var bubbleLeft = adjusted[0].line.leftRatio
        var bubbleRight = adjusted[0].line.rightRatio
        var prevLine = adjusted[0].line

        // Forward pass: inherit SELF speaker onto wrapped left-aligned short tail lines
        // inside wide self bubbles (on 375pt iPhone SE WeChat, leftRatio can reach ~0.18).
        for i in 1..<adjusted.count {
            let curr = adjusted[i]
            let hasInterveningTs = timestampYs.contains { $0 > prevLine.bottomRatio && $0 < curr.line.topRatio }
            let verticalGap = curr.line.topRatio - prevLine.bottomRatio
            let maxIntraGap = max(0.022, prevLine.heightRatio * 1.25)

            let isWrappedSelfTail = bubbleSpeaker == .selfSpeaker &&
                curr.speaker == .other &&
                !hasInterveningTs &&
                verticalGap >= -0.008 && verticalGap <= maxIntraGap &&
                curr.line.leftRatio >= 0.15 &&
                abs(curr.line.leftRatio - bubbleLeft) <= 0.045 &&
                curr.line.rightRatio <= bubbleRight + 0.04 &&
                curr.line.pixelToneHint != .otherTint

            if isWrappedSelfTail {
                adjusted[i].speaker = .selfSpeaker
                bubbleRight = max(bubbleRight, curr.line.rightRatio)
                prevLine = curr.line
            } else if curr.speaker == bubbleSpeaker &&
                !hasInterveningTs &&
                verticalGap >= -0.01 && verticalGap <= maxIntraGap &&
                abs(curr.line.leftRatio - bubbleLeft) <= 0.085 {
                bubbleRight = max(bubbleRight, curr.line.rightRatio)
                prevLine = curr.line
            } else {
                bubbleSpeaker = curr.speaker
                bubbleLeft = curr.line.leftRatio
                bubbleRight = curr.line.rightRatio
                prevLine = curr.line
            }
        }

        // Backward consistency pass: if a lower line inside the same bubble carries explicit `.selfTint`,
        // ensure preceding lines of that exact same bubble (not marked `.otherTint`) stay consistent `.selfSpeaker`.
        for i in stride(from: adjusted.count - 1, through: 1, by: -1) {
            let curr = adjusted[i]
            let prev = adjusted[i - 1]
            guard curr.speaker == .selfSpeaker && curr.line.pixelToneHint == .selfTint else { continue }
            guard prev.speaker == .other && prev.line.pixelToneHint != .otherTint else { continue }
            let hasInterveningTs = timestampYs.contains { $0 > prev.line.bottomRatio && $0 < curr.line.topRatio }
            let verticalGap = curr.line.topRatio - prev.line.bottomRatio
            let maxIntraGap = max(0.022, prev.line.heightRatio * 1.25)
            if !hasInterveningTs &&
                verticalGap >= -0.008 && verticalGap <= maxIntraGap &&
                prev.line.leftRatio >= 0.15 &&
                abs(prev.line.leftRatio - curr.line.leftRatio) <= 0.045 {
                adjusted[i - 1].speaker = .selfSpeaker
            }
        }
        return adjusted
    }

    private static func computeReferenceBodyHeight(_ chatLines: [OcrTextLine]) -> Float {
        guard !chatLines.isEmpty else { return 0 }
        // Prefer normal mobile chat body text band [0.018, 0.055] so dense micro-text inside
        // screenshot-in-screenshot image bubbles (< 0.0165) cannot drag the reference median down.
        let primaryBand = chatLines.filter { $0.heightRatio >= 0.018 && $0.heightRatio <= 0.055 }
        let normalBand = primaryBand.isEmpty
            ? chatLines.filter { $0.heightRatio >= 0.012 && $0.heightRatio <= 0.055 }
            : primaryBand
        guard !normalBand.isEmpty else { return 0.020 }

        let tintedNormal = normalBand.filter { $0.pixelToneHint != .unknown }
        let pool = tintedNormal.isEmpty ? normalBand : tintedNormal
        let maxH = pool.map(\.heightRatio).max() ?? 0.022
        let minH = pool.map(\.heightRatio).min() ?? 0.022
        let effectivePool: [OcrTextLine]
        if minH > 0 && maxH / minH >= 1.55 {
            let upper = pool.filter { $0.heightRatio >= maxH * 0.62 }
            effectivePool = upper.isEmpty ? pool : upper
        } else {
            effectivePool = pool
        }
        let sorted = effectivePool.map(\.heightRatio).sorted()
        let median = sorted[sorted.count / 2]
        if maxH >= 0.020 {
            return max(median, 0.020)
        }
        return median
    }

    private static func collapseDenseTinyImageBlocks(
        _ lines: [ClassifiedLine],
        timestampYs: [Float],
        referenceBodyHeight: Float
    ) -> [ClassifiedLine] {
        guard !lines.isEmpty, referenceBodyHeight > 0 else { return lines }
        // Any text significantly smaller than normal chat body lines (or < 0.015 screen height)
        // is embedded micro-text inside a screenshot image bubble or sticker overlay.
        let tinyThreshold = max(minValidChatLineHeightRatio, referenceBodyHeight * tinyImageHeightRatioToBody)
        let maxClusterGap = max(0.032, referenceBodyHeight * 2.4)

        var result: [ClassifiedLine] = []
        var i = 0
        while i < lines.count {
            let curr = lines[i]
            let isProtectedQuoteLine = curr.line.heightRatio >= 0.012 && looksLikeQuoteBarText(curr.line.text)
            let isProtectedSenderHeader = curr.line.heightRatio >= 0.012 &&
                i + 1 < lines.count &&
                lines[i + 1].line.heightRatio >= tinyThreshold &&
                looksLikeGroupSenderName(curr, next: lines[i + 1])
            if curr.line.heightRatio >= tinyThreshold || isVoiceDurationToken(curr.text) || isProtectedQuoteLine || isProtectedSenderHeader {
                result.append(curr)
                i += 1
                continue
            }

            var cluster = [curr]
            var minLeft = curr.line.leftRatio
            var maxRight = curr.line.rightRatio
            var lastBottom = curr.line.bottomRatio
            var j = i + 1
            while j < lines.count {
                let cand = lines[j]
                let candProtectedQuote = cand.line.heightRatio >= 0.012 && looksLikeQuoteBarText(cand.line.text)
                if cand.line.heightRatio >= tinyThreshold || candProtectedQuote { break }
                if timestampYs.contains(where: { $0 > lastBottom && $0 < cand.line.topRatio }) { break }
                let gap = cand.line.topRatio - lastBottom
                if gap < -0.012 || gap > maxClusterGap { break }
                let related = cand.speaker == curr.speaker ||
                    (cand.line.leftRatio <= maxRight + 0.12 && cand.line.rightRatio >= minLeft - 0.12)
                if !related { break }
                cluster.append(cand)
                minLeft = min(minLeft, cand.line.leftRatio)
                maxRight = max(maxRight, cand.line.rightRatio)
                lastBottom = max(lastBottom, cand.line.bottomRatio)
                j += 1
            }

            let isDenseTinyBlock = cluster.count >= 2 ||
                (curr.text.count >= 6 && !looksLikeQuoteBarText(curr.text))

            if isDenseTinyBlock {
                let selfCount = cluster.filter { $0.speaker == .selfSpeaker }.count
                let blockSpeaker: MessageSpeaker = selfCount > cluster.count / 2 ? .selfSpeaker : .other
                let box = OcrTextLine(
                    text: imagePlaceholder,
                    leftRatio: minLeft,
                    topRatio: cluster[0].line.topRatio,
                    rightRatio: maxRight,
                    bottomRatio: lastBottom,
                    pixelToneHint: blockSpeaker == .selfSpeaker ? .selfTint : .otherTint
                )
                result.append(ClassifiedLine(line: box, speaker: blockSpeaker, text: imagePlaceholder, isImagePlaceholder: true))
            }
            // Isolated micro-text fragment (e.g. lone "小）" or sticker artifact) is dropped completely!
            i = j
        }
        return result
    }

    private static func mergeBubblesAndGroupSenders(
        _ lines: [ClassifiedLine],
        timestampYs: [Float],
        selfDisplayName: String? = nil
    ) -> [ParsedChatMessage] {
        guard !lines.isEmpty else { return [] }
        var result: [ParsedChatMessage] = []
        var pendingGroupSender: String?
        var i = 0

        while i < lines.count {
            let current = lines[i]
            let next = (i + 1 < lines.count) ? lines[i + 1] : nil

            if pendingGroupSender == nil,
               current.speaker == .other,
               let next,
               next.speaker == .other,
               looksLikeGroupSenderName(current, next: next) {
                pendingGroupSender = current.text
                i += 1
                continue
            }

            var textAcc = current.text
            var lastLine = current.line
            var bubbleLeft = current.line.leftRatio
            var bubbleRight = current.line.rightRatio
            var bubbleHasSelfTint = current.line.pixelToneHint == .selfTint
            var j = i + 1

            while j < lines.count {
                let cand = lines[j]
                if cand.speaker != current.speaker { break }
                if current.isImagePlaceholder || cand.isImagePlaceholder { break }
                if isVoiceDurationToken(current.text) || isVoiceDurationToken(cand.text) { break }
                if current.speaker == .other,
                   j + 1 < lines.count,
                   lines[j + 1].speaker == .other,
                   looksLikeGroupSenderName(cand, next: lines[j + 1]) {
                    break
                }
                if timestampYs.contains(where: { $0 > lastLine.bottomRatio && $0 < cand.line.topRatio }) { break }
                if isAttachedQuoteBar(
                    parentSpeaker: current.speaker,
                    parentBubbleLeft: bubbleLeft,
                    parentBubbleRight: bubbleRight,
                    parentHasSelfTint: bubbleHasSelfTint,
                    parentLastLine: lastLine,
                    cand: cand,
                    timestampYs: timestampYs
                ) {
                    break
                }

                let verticalGap = cand.line.topRatio - lastLine.bottomRatio
                let maxGap = max(0.022, lastLine.heightRatio * 1.25)
                if verticalGap < -0.01 || verticalGap > maxGap { break }

                let sameAlignment: Bool
                if current.speaker == .other {
                    sameAlignment = abs(cand.line.leftRatio - current.line.leftRatio) <= 0.085
                } else {
                    sameAlignment = abs(cand.line.leftRatio - current.line.leftRatio) <= 0.10 ||
                        abs(cand.line.rightRatio - current.line.rightRatio) <= 0.085
                }
                if !sameAlignment { break }

                if current.speaker == .other &&
                    lastLine.pixelToneHint == .unknown &&
                    cand.line.pixelToneHint == .otherTint &&
                    lastLine.heightRatio <= cand.line.heightRatio * 0.88 {
                    break
                }

                textAcc = joinWrappedBubbleLines(textAcc, cand.text)
                lastLine = cand.line
                bubbleLeft = min(bubbleLeft, cand.line.leftRatio)
                bubbleRight = max(bubbleRight, cand.line.rightRatio)
                if cand.line.pixelToneHint == .selfTint { bubbleHasSelfTint = true }
                j += 1
            }

            if j < lines.count && isAttachedQuoteBar(
                parentSpeaker: current.speaker,
                parentBubbleLeft: bubbleLeft,
                parentBubbleRight: bubbleRight,
                parentHasSelfTint: bubbleHasSelfTint,
                parentLastLine: lastLine,
                cand: lines[j],
                timestampYs: timestampYs
            ) {
                let quoteFirst = lines[j]
                var quoteAcc = quoteFirst.text
                var quoteLast = quoteFirst.line
                j += 1
                while j < lines.count {
                    let qCont = lines[j]
                    let hasTs = timestampYs.contains { $0 > quoteLast.bottomRatio && $0 < qCont.line.topRatio }
                    let qGap = qCont.line.topRatio - quoteLast.bottomRatio
                    let maxQGap = max(0.020, quoteLast.heightRatio * 1.20)
                    let sameQuoteBox = !hasTs &&
                        qGap >= -0.008 && qGap <= maxQGap &&
                        abs(qCont.line.leftRatio - quoteFirst.line.leftRatio) <= 0.045 &&
                        qCont.line.rightRatio <= max(quoteFirst.line.rightRatio, bubbleRight) + 0.04 &&
                        (current.speaker != .selfSpeaker || qCont.line.pixelToneHint != .selfTint)
                    if !sameQuoteBox { break }
                    quoteAcc = joinWrappedBubbleLines(quoteAcc, qCont.text)
                    quoteLast = qCont.line
                    j += 1
                }
                textAcc += "（引用：\(quoteAcc.trimmingCharacters(in: .whitespacesAndNewlines))）"
                lastLine = quoteLast
            }

            // Support all-left-aligned workplace IMs (Slack / Feishu / Discord) where sender header
            // matches user's own `selfDisplayName` (or "我" / "You").
            let resolvedSpeaker: MessageSpeaker
            let resolvedSenderName: String?
            if current.speaker == .other,
               let sender = pendingGroupSender?.trimmingCharacters(in: .whitespacesAndNewlines),
               !sender.isEmpty,
               matchesSelfSenderName(sender, selfDisplayName: selfDisplayName) {
                resolvedSpeaker = .selfSpeaker
                resolvedSenderName = nil
            } else {
                resolvedSpeaker = current.speaker
                resolvedSenderName = current.speaker == .other ? pendingGroupSender : nil
            }

            result.append(ParsedChatMessage(
                speaker: resolvedSpeaker,
                senderName: resolvedSenderName,
                text: textAcc.trimmingCharacters(in: .whitespacesAndNewlines),
                topRatio: current.line.topRatio,
                bottomRatio: lastLine.bottomRatio
            ))
            pendingGroupSender = nil
            i = j
        }
        return result
    }

    private static func isAttachedQuoteBar(
        parentSpeaker: MessageSpeaker,
        parentBubbleLeft: Float,
        parentBubbleRight: Float,
        parentHasSelfTint: Bool,
        parentLastLine: OcrTextLine,
        cand: ClassifiedLine,
        timestampYs: [Float]
    ) -> Bool {
        if timestampYs.contains(where: { $0 > parentLastLine.bottomRatio && $0 < cand.line.topRatio }) {
            return false
        }
        let verticalGap = cand.line.topRatio - parentLastLine.bottomRatio
        let maxQuoteGap = max(0.058, parentLastLine.heightRatio * 2.8)
        if verticalGap < -0.004 || verticalGap > maxQuoteGap { return false }
        if !looksLikeQuoteBarText(cand.line.text) { return false }

        switch parentSpeaker {
        case .selfSpeaker:
            if cand.line.pixelToneHint == .selfTint { return false }
            // On 375pt iPhone SE WeChat, a wide right green SELF bubble starts around leftRatio ≈ 0.175-0.19,
            // and the light-gray attached quote box directly below it can start around leftRatio ≈ 0.155-0.21.
            let minAllowedLeft = max(Float(0.14), min(Float(0.22), parentBubbleLeft - 0.045))
            if cand.line.leftRatio < minAllowedLeft { return false }
            let rightAligned = cand.line.rightRatio >= 0.68 ||
                abs(cand.line.rightRatio - parentBubbleRight) <= 0.09 ||
                cand.line.centerXRatio >= 0.50
            let tintTransitionOrCompact = (parentHasSelfTint && cand.line.pixelToneHint != .selfTint) ||
                cand.line.heightRatio <= parentLastLine.heightRatio * 1.08
            return rightAligned && tintTransitionOrCompact
        case .other:
            let leftAligned = abs(cand.line.leftRatio - parentBubbleLeft) <= 0.06 && cand.line.centerXRatio <= 0.62
            let compactQuoteFont = cand.line.heightRatio <= parentLastLine.heightRatio * 0.96
            return leftAligned && compactQuoteFont
        }
    }

    private static let structuredKeyValueLabels: Set<String> = [
        "时间", "日期", "地址", "地点", "坐标", "备注", "需求", "预算", "链接", "电话",
        "主题", "人数", "路线", "价格", "项目", "目标", "安排", "日程", "说明", "总结",
        "Time", "Date", "Address", "Location", "Note", "Link", "Agenda"
    ]

    private static func joinWrappedBubbleLines(_ base: String, _ next: String) -> String {
        let a = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return b }
        guard !b.isEmpty else { return a }
        if let lastScalar = a.unicodeScalars.last, let firstScalar = b.unicodeScalars.first {
            let lastIsAsciiWordOrPunct = lastScalar.isASCII && (CharacterSet.alphanumerics.contains(lastScalar) || ",.;:!?)]}".unicodeScalars.contains(lastScalar))
            let firstIsAsciiWord = firstScalar.isASCII && CharacterSet.alphanumerics.contains(firstScalar)
            if lastIsAsciiWordOrPunct && firstIsAsciiWord {
                return "\(a) \(b)"
            }
        }
        return a + b
    }

    private static func stripInlineBubbleTimestamp(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return trimmed }
        let stripped = trimmed.replacingOccurrences(
            of: "\\s+(?:(?:上午|下午|晚上|凌晨|AM|PM)\\s*)?\\d{1,2}:\\d{2}(?:\\s*(?:AM|PM))?(?:\\s*[✓✔]{1,2})?$",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.count >= 2 ? stripped : trimmed
    }

    private static func matchesSelfSenderName(_ sender: String, selfDisplayName: String?) -> Bool {
        let cleanSender = sender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanSender == "我" || cleanSender == "you" { return true }
        if let selfName = selfDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !selfName.isEmpty,
           (cleanSender == selfName || cleanSender.hasPrefix("\(selfName) ") || cleanSender.hasPrefix("\(selfName)@")) {
            return true
        }
        return false
    }

    internal static func looksLikeQuoteBarText(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: "^([^:：\\n]{1,22})([:：])\\s*(\\S.*)$"),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let authorRange = Range(match.range(at: 1), in: trimmed),
              let sepRange = Range(match.range(at: 2), in: trimmed),
              let bodyRange = Range(match.range(at: 3), in: trimmed) else {
            return false
        }
        let author = String(trimmed[authorRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let sep = String(trimmed[sepRange])
        let body = String(trimmed[bodyRange])
        if author.isEmpty { return false }
        if structuredKeyValueLabels.contains(author) { return false }
        if matchesRegex(author, pattern: "^(?:https?|ftp|mailto|tel|file|ssh|\\d{1,2})$", caseInsensitive: true) {
            return false
        }
        if sep == ":" && body.hasPrefix("//") { return false }
        return true
    }

    private static func isVoiceDurationToken(_ raw: String) -> Bool {
        matchesRegex(raw.trimmingCharacters(in: .whitespacesAndNewlines), pattern: "^\\d{1,3}\\s*[\"”'’″]+$")
    }

    private static func looksLikeGroupSenderName(_ current: ClassifiedLine, next: ClassifiedLine) -> Bool {
        if current.isImagePlaceholder { return false }
        let text = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...28).contains(text.count) else { return false }
        if commonShortReplies.contains(text) { return false }
        if isVoiceDurationToken(text) { return false }
        if text.contains(where: { "。！？?!，,；;：".contains($0) }) { return false }

        let hasEnterpriseAt = text.contains("@") && !text.hasPrefix("@") && !text.hasSuffix("@")
        if current.line.pixelToneHint == .otherTint && next.line.pixelToneHint == .unknown { return false }
        if !hasEnterpriseAt && current.line.pixelToneHint == .otherTint && next.line.pixelToneHint == .otherTint { return false }
        if current.line.widthRatio > 0.55 { return false }

        let verticalGap = next.line.topRatio - current.line.bottomRatio
        if verticalGap < 0 || verticalGap > 0.036 { return false }
        if abs(next.line.leftRatio - current.line.leftRatio) > 0.08 { return false }

        let bgToBubble = current.line.pixelToneHint == .unknown && next.line.pixelToneHint == .otherTint
        return next.isImagePlaceholder ||
            (hasEnterpriseAt && current.line.heightRatio <= next.line.heightRatio * 0.98) ||
            current.line.heightRatio <= next.line.heightRatio * 0.92 ||
            (current.line.widthRatio < next.line.widthRatio * 0.65 && bgToBubble)
    }

    private static func matchesRegex(_ text: String, pattern: String, caseInsensitive: Bool = false) -> Bool {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return false }
        return match.range.location == 0 && match.range.length == range.length
    }

    private static func containsRegex(_ text: String, pattern: String, caseInsensitive: Bool = false) -> Bool {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }
}
