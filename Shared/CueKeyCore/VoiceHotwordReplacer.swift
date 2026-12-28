import Foundation

public struct HotwordReplacementRule: Equatable, Sendable {
    public let wrong: String
    public let right: String

    public init(wrong: String, right: String) {
        self.wrong = wrong
        self.right = right
    }
}

public struct ParsedHotwordConfig: Equatable, Sendable {
    public let hotwords: [String]
    public let rules: [HotwordReplacementRule]

    public var isEmpty: Bool {
        hotwords.isEmpty && rules.isEmpty
    }

    public func allPromptVocabulary() -> [String] {
        var merged: [String] = []
        for w in hotwords where !merged.contains(w) {
            merged.append(w)
        }
        for rule in rules {
            if !rule.right.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !merged.contains(rule.right) {
                merged.append(rule.right)
            }
        }
        return merged
    }
}

public enum VoiceHotwordReplacer {
    public static func parse(_ rawConfig: String?) -> ParsedHotwordConfig {
        guard let rawConfig, !rawConfig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ParsedHotwordConfig(hotwords: [], rules: [])
        }
        var hotwords: [String] = []
        var rulesByKey: [String: HotwordReplacementRule] = [:]

        let entries = rawConfig.components(separatedBy: CharacterSet(charactersIn: "\r\n,，;；、"))
        let opRegex = try? NSRegularExpression(pattern: "\\s*(?:=>|->|→|=|＝)\\s*")

        for rawEntry in entries {
            let entry = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }
            let nsRange = NSRange(entry.startIndex..., in: entry)
            if let opRegex, let match = opRegex.firstMatch(in: entry, range: nsRange),
               let r = Range(match.range, in: entry) {
                let left = String(entry[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(entry[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty && !right.isEmpty && left != right {
                    rulesByKey[left.lowercased()] = HotwordReplacementRule(wrong: left, right: right)
                }
            } else if !hotwords.contains(entry) {
                hotwords.append(entry)
            }
        }

        let sortedRules = rulesByKey.values.sorted { $0.wrong.count > $1.wrong.count }
        return ParsedHotwordConfig(hotwords: hotwords, rules: sortedRules)
    }

    public static func applyLocalReplacements(_ text: String, rawConfig: String?) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let rawConfig, !rawConfig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }
        return applyLocalReplacements(text, parsed: parse(rawConfig))
    }

    public static func applyLocalReplacements(_ text: String, parsed: ParsedHotwordConfig) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !parsed.isEmpty else {
            return text
        }
        var result = text
        for rule in parsed.rules {
            let escaped = NSRegularExpression.escapedPattern(for: rule.wrong)
            let pattern = isPureAsciiWord(rule.wrong)
                ? "(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
                : escaped
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(
                    in: result,
                    range: range,
                    withTemplate: NSRegularExpression.escapedTemplate(for: rule.right)
                )
            }
        }

        for word in parsed.hotwords where word.count >= 2 && isPureAsciiWord(word) {
            let escaped = NSRegularExpression.escapedPattern(for: word)
            let pattern = "(?<![A-Za-z0-9_])\(escaped)(?![A-Za-z0-9_])"
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(
                    in: result,
                    range: range,
                    withTemplate: NSRegularExpression.escapedTemplate(for: word)
                )
            }
        }
        return result
    }

    private static func isPureAsciiWord(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 65 && scalar.value <= 90) ||
                (scalar.value >= 97 && scalar.value <= 122) ||
                (scalar.value >= 48 && scalar.value <= 57) ||
                scalar == "_" || scalar == "-"
        }
    }
}
