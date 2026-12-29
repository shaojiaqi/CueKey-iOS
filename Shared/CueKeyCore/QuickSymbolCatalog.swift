import Foundation

/// Display mode of the collapsible quick symbol strip (1:1 parity with Android `QuickSymbolCatalog`).
public enum QuickSymbolMode: String, CaseIterable, Equatable, Sendable {
    case symbols
    case numeric
}

/// Semantic kind used to localize action keys (`空格`/`Space`, `换行`/`Return`) cleanly.
public enum QuickSymbolKind: String, Equatable, Sendable {
    case standard
    case space
    case newline
}

/// A single key inside the collapsible quick punctuation / `@` / `123` shortcut strip.
public struct QuickSymbolItem: Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let commitText: String
    public let isPrimary: Bool
    public let isWide: Bool
    public let kind: QuickSymbolKind

    public init(
        id: String,
        label: String,
        commitText: String,
        isPrimary: Bool = false,
        isWide: Bool = false,
        kind: QuickSymbolKind = .standard
    ) {
        self.id = id
        self.label = label
        self.commitText = commitText
        self.isPrimary = isPrimary
        self.isWide = isWide
        self.kind = kind
    }

    public func localizedLabel(using strings: CueKeyStrings.Pack) -> String {
        switch kind {
        case .standard: return label
        case .space: return strings.quickSymbolSpace
        case .newline: return strings.quickSymbolNewline
        }
    }
}

/// 1:1 iOS port of Android `QuickSymbolCatalog`:
/// - `items`: `@` (primary highlight for instant group mentions) + full Chinese punctuation + Space + Return
/// - `numericItems`: compact `1`–`0` digits + `.` `:` `-` `+` + Space + Return
/// - `commitPreservingUndoState`: inserts the symbol directly into the host editor WITHOUT overwriting
///   or pushing onto the candidate/voice undo stack.
public enum QuickSymbolCatalog {
    public static let items: [QuickSymbolItem] = [
        QuickSymbolItem(id: "at", label: "@", commitText: "@", isPrimary: true),
        QuickSymbolItem(id: "comma_zh", label: "，", commitText: "，"),
        QuickSymbolItem(id: "period_zh", label: "。", commitText: "。"),
        QuickSymbolItem(id: "question_zh", label: "？", commitText: "？"),
        QuickSymbolItem(id: "exclaim_zh", label: "！", commitText: "！"),
        QuickSymbolItem(id: "dunhao_zh", label: "、", commitText: "、"),
        QuickSymbolItem(id: "colon_zh", label: "：", commitText: "："),
        QuickSymbolItem(id: "semicolon_zh", label: "；", commitText: "；"),
        QuickSymbolItem(id: "ellipsis_zh", label: "……", commitText: "……", isWide: true),
        QuickSymbolItem(id: "lparen_zh", label: "（", commitText: "（"),
        QuickSymbolItem(id: "rparen_zh", label: "）", commitText: "）"),
        QuickSymbolItem(id: "lquote_zh", label: "「", commitText: "「"),
        QuickSymbolItem(id: "rquote_zh", label: "」", commitText: "」"),
        QuickSymbolItem(id: "space", label: "空格", commitText: " ", isWide: true, kind: .space),
        QuickSymbolItem(id: "newline", label: "换行", commitText: "\n", isWide: true, kind: .newline)
    ]

    public static let numericItems: [QuickSymbolItem] = [
        QuickSymbolItem(id: "num_1", label: "1", commitText: "1"),
        QuickSymbolItem(id: "num_2", label: "2", commitText: "2"),
        QuickSymbolItem(id: "num_3", label: "3", commitText: "3"),
        QuickSymbolItem(id: "num_4", label: "4", commitText: "4"),
        QuickSymbolItem(id: "num_5", label: "5", commitText: "5"),
        QuickSymbolItem(id: "num_6", label: "6", commitText: "6"),
        QuickSymbolItem(id: "num_7", label: "7", commitText: "7"),
        QuickSymbolItem(id: "num_8", label: "8", commitText: "8"),
        QuickSymbolItem(id: "num_9", label: "9", commitText: "9"),
        QuickSymbolItem(id: "num_0", label: "0", commitText: "0"),
        QuickSymbolItem(id: "dot", label: ".", commitText: "."),
        QuickSymbolItem(id: "colon_en", label: ":", commitText: ":"),
        QuickSymbolItem(id: "minus", label: "-", commitText: "-"),
        QuickSymbolItem(id: "plus", label: "+", commitText: "+"),
        QuickSymbolItem(id: "num_space", label: "空格", commitText: " ", isWide: true, kind: .space),
        QuickSymbolItem(id: "num_newline", label: "换行", commitText: "\n", isWide: true, kind: .newline)
    ]

    public static func items(for mode: QuickSymbolMode) -> [QuickSymbolItem] {
        switch mode {
        case .symbols: return items
        case .numeric: return numericItems
        }
    }

    public static func toggledMode(from current: QuickSymbolMode) -> QuickSymbolMode {
        current == .symbols ? .numeric : .symbols
    }

    public static func modeSwitchTitle(for currentMode: QuickSymbolMode, strings: CueKeyStrings.Pack) -> String {
        switch currentMode {
        case .symbols: return strings.quickSymbolModeNumeric
        case .numeric: return strings.btnQuickSymbol
        }
    }

    /// Commits a quick symbol/punctuation/digit directly to the host editor while keeping
    /// the AI candidate / voice undo buffer completely intact (matches Android `commitPreservingUndoState`).
    public static func commitPreservingUndoState(
        item: QuickSymbolItem,
        undoInsertedLengths: inout [Int],
        insertText: (String) -> Void
    ) {
        let snapshot = undoInsertedLengths
        insertText(item.commitText)
        undoInsertedLengths = snapshot
    }
}
