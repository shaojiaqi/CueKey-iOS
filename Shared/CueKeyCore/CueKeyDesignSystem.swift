import Foundation
import CoreGraphics

/// Unified 8pt native iOS design grid & SF Symbol catalog shared across
/// CueKeyKeyboard (pure UIKit) and CueKeyApp (SwiftUI).
/// Strict design contract:
/// - Zero emoji used as button icons (100% SF Symbols).
/// - Every row/grid enforces uniform heights, corner radii, and spacing.
public enum CueKeyMetrics {
    public static let gridUnit: CGFloat = 8

    // Keyboard outer padding & stack rhythm
    public static let keyboardHorizontalPadding: CGFloat = 8
    public static let keyboardVerticalPadding: CGFloat = 6
    public static let keyboardSectionSpacing: CGFloat = 6

    // Top bar (strictly single-line aligned)
    public static let topBarHeight: CGFloat = 36
    public static let topControlHeight: CGFloat = 30
    public static let topIconButtonSize: CGFloat = 30
    public static let topBarSpacing: CGFloat = 6

    // Idle 2x2 Action Grid
    public static let idleTileHeight: CGFloat = 54
    public static let idleTileCornerRadius: CGFloat = 12
    public static let idleTileSpacing: CGFloat = 8

    // Voice Dock Panel
    public static let voicePanelMinHeight: CGFloat = 68
    public static let voicePanelCornerRadius: CGFloat = 14
    public static let voiceModeSegmentHeight: CGFloat = 32

    // Result Cards & Chips
    public static let cardCornerRadius: CGFloat = 12
    public static let chipHeight: CGFloat = 30
    public static let chipCornerRadius: CGFloat = 15
    public static let riskAccentBarWidth: CGFloat = 3.5

    // Collapsible Quick Symbol / Numeric Strip
    public static let quickSymbolBarHeight: CGFloat = 34
    public static let quickSymbolButtonHeight: CGFloat = 30
    public static let quickSymbolButtonCornerRadius: CGFloat = 7
    public static let quickSymbolMinKeyWidth: CGFloat = 36
    public static let quickSymbolWideKeyMinWidth: CGFloat = 48

    // Bottom Utility Bar (strictly equal height & hardware keycap radius)
    public static let bottomBarHeight: CGFloat = 40
    public static let bottomButtonHeight: CGFloat = 36
    public static let bottomButtonCornerRadius: CGFloat = 8
    public static let bottomBarSpacing: CGFloat = 5
    public static let bottomBarCompactSpacing: CGFloat = 4

    // Hairline border
    public static let hairlineBorderWidth: CGFloat = 0.5

    // Main App SwiftUI card metrics (8pt grid)
    public static let appSectionSpacing: CGFloat = 16
    public static let appCardCornerRadius: CGFloat = 14
    public static let appButtonHeight: CGFloat = 44
}

/// Centralized SF Symbol names — zero emojis as UI button icons.
public enum CueKeySymbols {
    // Top bar
    public static let chevronDown = "chevron.down"
    public static let clear = "trash"
    public static let dismissKeyboard = "keyboard.chevron.compact.down"

    // 2x2 Idle Tiles
    public static let screenshot = "viewfinder"
    public static let clipboard = "doc.on.clipboard"
    public static let draftCheck = "wand.and.stars"
    public static let icebreaker = "sparkles"

    // Live broadcast & Voice
    public static let liveBroadcast = "record.circle"
    public static let mic = "mic.fill"
    public static let micSlash = "mic.slash.fill"
    public static let stopMic = "stop.circle.fill"
    public static let waveform = "waveform"
    public static let bolt = "bolt.fill"

    // Result & Refine
    public static let judge = "shield.lefthalf.filled"
    public static let warning = "exclamationmark.triangle.fill"
    public static let tip = "lightbulb.fill"
    public static let sliders = "slider.horizontal.3"
    public static let star = "star.fill"
    public static let refresh = "arrow.clockwise"
    public static let checkmark = "checkmark.circle.fill"
    public static let personMemory = "person.crop.circle.badge.plus"

    // Ask AI
    public static let keyboardInput = "text.cursor"
    public static let insertReply = "arrow.turn.down.left"

    // Bottom Bar
    public static let undo = "arrow.uturn.backward"
    public static let backspace = "delete.left"
    public static let clearInput = "xmark.circle"
    public static let globe = "globe"
    public static let settings = "gearshape"

    // Security & Status
    public static let passwordLock = "lock.shield.fill"
    public static let fullAccessBanner = "exclamationmark.shield.fill"
    public static let shortcutImport = "square.and.arrow.down.fill"
}
