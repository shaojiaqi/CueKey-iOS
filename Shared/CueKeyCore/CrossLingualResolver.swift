import Foundation

public enum CrossLingualResolver {
    public static func uiLanguageDisplayName(_ appLanguage: AppLanguage) -> String {
        switch appLanguage {
        case .zhCN: return "简体中文"
        case .zhHK: return "地道港式廣東話（香港繁體）"
        case .en: return "English"
        }
    }

    public static func normalizeLanguageCode(_ raw: String?) -> String {
        guard let raw else { return "" }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if clean.isEmpty { return "" }

        if clean == "EN" || clean.contains("ENG") || clean.contains("英文") || clean.contains("英语") {
            return "EN"
        }
        if clean == "ZH_SH" || clean == "ZH-SH" || clean == "WUU" || clean == "WU" || clean == "SH" ||
            clean.contains("SHANGHAI") || clean.contains("上海") || clean.contains("沪") ||
            clean.contains("滬") || clean.contains("吴语") || clean.contains("吳語") {
            return "ZH_SH"
        }
        if clean == "ZH_HK" || clean == "ZH-HK" || clean == "YUE" || clean.contains("CANTON") ||
            clean.contains("粤") || clean.contains("粵") || clean.contains("廣東") || clean.contains("广东") {
            return "ZH_HK"
        }
        if clean == "ZH_CN" || clean == "ZH-CN" || clean == "ZH_TW" || clean == "ZH-TW" || clean == "ZH" ||
            clean.contains("MANDARIN") || clean.contains("中文") || clean.contains("普通话") ||
            clean.contains("普通話") || clean.contains("国语") || clean.contains("國語") ||
            clean.contains("简中") || clean.contains("簡中") || clean.contains("繁体") || clean.contains("繁體") {
            return "ZH_CN"
        }
        if clean == "JA" || clean == "JP" || clean.contains("JAPAN") || clean.contains("日文") || clean.contains("日语") || clean.contains("日語") {
            return "JA"
        }
        if clean == "KO" || clean == "KR" || clean.contains("KOREAN") || clean.contains("韩文") || clean.contains("韩语") || clean.contains("韓語") {
            return "KO"
        }
        if clean == "FR" || clean.contains("FRENCH") || clean.contains("法语") || clean.contains("法語") {
            return "FR"
        }
        if clean == "ES" || clean.contains("SPANISH") || clean.contains("西班牙") {
            return "ES"
        }
        if clean == "DE" || clean.contains("GERMAN") || clean.contains("德语") || clean.contains("德語") {
            return "DE"
        }
        return ""
    }

    public static func resolveTargetReplyLanguage(
        configured: ReplyLanguage,
        detectedOtherLanguage: String?,
        uiLanguage: AppLanguage
    ) -> ReplyLanguage {
        if configured != .auto { return configured }
        switch normalizeLanguageCode(detectedOtherLanguage) {
        case "EN": return .en
        case "ZH_HK": return .zhHK
        case "ZH_SH": return .zhSH
        case "ZH_CN": return .zh
        default:
            switch uiLanguage {
            case .en: return .en
            case .zhHK: return .zhHK
            case .zhCN: return .zh
            }
        }
    }

    public static func needsBackTranslation(
        targetReplyLanguage: ReplyLanguage,
        uiLanguage: AppLanguage,
        detectedOtherLanguage: String? = nil,
        configuredReplyLanguage: ReplyLanguage = .auto
    ) -> Bool {
        if configuredReplyLanguage == .auto,
           let foreignName = dynamicForeignLanguageName(for: detectedOtherLanguage), !foreignName.isEmpty {
            return true
        }
        switch uiLanguage {
        case .zhCN:
            return targetReplyLanguage == .en || targetReplyLanguage == .zhHK || targetReplyLanguage == .zhSH
        case .zhHK:
            return targetReplyLanguage == .en || targetReplyLanguage == .zhSH
        case .en:
            return targetReplyLanguage == .zh || targetReplyLanguage == .zhHK || targetReplyLanguage == .zhSH
        }
    }

    /// Returns a human-readable target language instruction for extended non-CJK/EN foreign languages
    /// (`JA`, `KO`, `FR`, `ES`, `DE`) when `replyLanguage == .auto`, preventing silent fallback to Mandarin.
    public static func dynamicForeignLanguageName(for detectedOtherLanguage: String?) -> String? {
        switch normalizeLanguageCode(detectedOtherLanguage) {
        case "JA": return "自然地道的日常日语（日本語）"
        case "KO": return "自然地道的日常韩语（한국어）"
        case "FR": return "自然地道的日常法语（Français）"
        case "ES": return "自然地道的日常西班牙语（Español）"
        case "DE": return "自然地道的日常德语（Deutsch）"
        default: return nil
        }
    }

    public static func shouldDisplayOriginalGist(
        detectedOtherLanguage: String?,
        originalGistInUiLang: String,
        uiLanguage: AppLanguage
    ) -> Bool {
        if originalGistInUiLang.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        let normalizedOther = normalizeLanguageCode(detectedOtherLanguage)
        if normalizedOther.isEmpty { return true }
        switch uiLanguage {
        case .zhCN:
            return normalizedOther != "ZH_CN"
        case .zhHK:
            return normalizedOther != "ZH_HK" && normalizedOther != "ZH_CN"
        case .en:
            return normalizedOther != "EN"
        }
    }

    /// Strict commit invariant: ONLY the target-language `candidate.text` is ever inserted into
    /// the host app's textDocumentProxy; `backTranslation` is display-only for user verification.
    public static func commitPayloadFor(_ candidate: ReplyCandidate) -> String {
        candidate.text
    }
}
