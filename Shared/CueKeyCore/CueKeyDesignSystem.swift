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

    // Idle 2x2 Action Grid (legacy) & CUEKEY-2 3-Key Dashboard Primary Tiles
    public static let idleTileHeight: CGFloat = 54
    public static let idleTileCornerRadius: CGFloat = 12
    public static let idleTileSpacing: CGFloat = 8
    public static let primaryReadScreenHeight: CGFloat = 64
    public static let primaryReadScreenCompactHeight: CGFloat = 60
    public static let primaryReadScreenDenseHeight: CGFloat = 48
    public static let primaryVoiceHeight: CGFloat = 68
    public static let primaryVoiceCompactHeight: CGFloat = 64
    public static let primaryVoiceDenseHeight: CGFloat = 54
    public static let primaryCandidateSlotHeight: CGFloat = 42
    public static let primaryCandidateSlotCompactHeight: CGFloat = 38
    public static let drawerCornerRadius: CGFloat = 12
    public static let drawerRowHeight: CGFloat = 30
    public static let draftPulseBannerHeight: CGFloat = 40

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
    // Top bar & Drawer
    public static let chevronDown = "chevron.down"
    public static let chevronUp = "chevron.up"
    public static let chevronLeft = "chevron.left"
    public static let chevronRight = "chevron.right"
    public static let clear = "trash"
    public static let dismissKeyboard = "keyboard.chevron.compact.down"
    public static let textBubble = "text.bubble.fill"
    public static let eye = "eye.fill"
    public static let globeLang = "globe.asia.australia"
    public static let pencilRefine = "pencil.and.outline"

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

// MARK: - CUEKEY-2 Automotive Center-Console 3-Physical-Key Dashboard Policy

/// Pure Foundation contract defining the decluttered first-screen keyboard layout:
/// - First screen reserves primary focus for 3 high-frequency deterministic physical keys:
///   1. Read Screen -> Suggestions
///   2. Hold-to-Talk Voice Input (preserving slide-up cancel & 60s auto mic-off)
///   3. Tap Candidate Reply -> Direct Insert
/// - Low-frequency / advanced controls live inside a 1-tap expandable Secondary Drawer (collapsed by default).
/// - Critical safety alerts (anti-crosstalk stale screenshot, ReplayKit live banner, Draft Pulse risk,
///   No Full Access, Password Shield) always surface on demand.
public enum KeyboardDashboardPolicy {
    public enum PrimaryPhysicalKey: String, CaseIterable, Equatable, Sendable {
        case readScreen
        case holdToTalkVoice
        case tapCandidateInsert
    }

    public enum SecondaryDrawerControl: String, CaseIterable, Equatable, Sendable {
        case scenarioAndPersonaPicker
        case profileCreateOrManage
        case replyLanguageCycle
        case voiceModeDirectOrPolish
        case screenshotEngineOcrOrVL
        case askAiModeSwitch
        case readClipboard
        case draftCheck
        case icebreaker
        case toneSwitcherAndRefresh
        case candidateRefineAndCustomEdit
    }

    public enum ReadScreenStatusBadge: Equatable, Sendable {
        case ready
        case crossChatAlert
        case expiredAlert
        case noFullAccessAlert
        case neutral
    }

    public struct ReadScreenKeyPresentation: Equatable, Sendable {
        public let subtitle: String
        public let badge: ReadScreenStatusBadge
        public let isHighlighted: Bool

        public init(subtitle: String, badge: ReadScreenStatusBadge, isHighlighted: Bool) {
            self.subtitle = subtitle
            self.badge = badge
            self.isHighlighted = isHighlighted
        }
    }

    public static let defaultToolsDrawerExpanded: Bool = false
    public static let autoCollapseDrawerOnDocumentSwitch: Bool = true
    public static let primaryPhysicalKeys: [PrimaryPhysicalKey] = PrimaryPhysicalKey.allCases
    public static let secondaryDrawerControls: [SecondaryDrawerControl] = SecondaryDrawerControl.allCases

    public static func shouldShowClearButton(
        isIdle: Bool,
        isAskAi: Bool,
        askAiTurnCount: Int
    ) -> Bool {
        if isAskAi {
            return !isIdle || askAiTurnCount > 0
        }
        return !isIdle
    }

    public static func shouldShowDraftPulseAlert(signal: DraftPulseSignal?) -> Bool {
        signal != nil
    }

    public static func shouldClearExpandedRefine(drawerExpanded: Bool) -> Bool {
        !drawerExpanded
    }

    public static func canToggleVoiceMode(isRecording: Bool, isProcessing: Bool) -> Bool {
        !isRecording && !isProcessing
    }

    public static func shouldReRenderOnDraftPulseVisibilityChange(
        isCompactScreen: Bool,
        wasDenseCompact: Bool,
        nowDenseCompact: Bool,
        isHoldingVoiceButton: Bool
    ) -> Bool {
        guard isCompactScreen, !isHoldingVoiceButton else { return false }
        return wasDenseCompact != nowDenseCompact
    }

    public static func resolveReadScreenPresentation(
        liveAlive: Bool,
        liveCapturedCount: Int,
        shotValidation: ScreenshotCacheValidation,
        language: AppLanguage,
        strings: CueKeyStrings.Pack,
        hasFullAccess: Bool = true,
        now: Date = Date()
    ) -> ReadScreenKeyPresentation {
        if !hasFullAccess {
            return ReadScreenKeyPresentation(
                subtitle: strings.primaryReadScreenNoFullAccessSub,
                badge: .noFullAccessAlert,
                isHighlighted: false
            )
        }

        if liveAlive {
            let sub: String
            switch language {
            case .zhCN:
                sub = liveCapturedCount > 0 ? "直播中 · 已捕获 \(liveCapturedCount) 条" : "直播中 · 等待聊天气泡"
            case .zhHK:
                sub = liveCapturedCount > 0 ? "直播中 · 已擷取 \(liveCapturedCount) 條" : "直播中 · 等待對話氣泡"
            case .en:
                if liveCapturedCount == 1 {
                    sub = "Live · 1 msg captured"
                } else {
                    sub = liveCapturedCount > 0 ? "Live · \(liveCapturedCount) msgs captured" : "Live · Waiting for chat"
                }
            }
            return ReadScreenKeyPresentation(subtitle: sub, badge: .ready, isHighlighted: true)
        }

        switch shotValidation {
        case .valid(let cache):
            let ageSeconds = max(0, Int(now.timeIntervalSince1970 - Double(cache.capturedAtEpochMs) / 1000.0))
            let contact = cache.detectedContactName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let sub: String
            switch language {
            case .zhCN:
                let ageText = ageSeconds < 5 ? "刚刚" : "\(ageSeconds)秒前"
                if !contact.isEmpty {
                    sub = "\(cache.totalCharCount)字(\(ageText)·\(String(contact.prefix(4))))"
                } else {
                    sub = "\(cache.totalCharCount)字(\(ageText)) · 点击研判"
                }
            case .zhHK:
                let ageText = ageSeconds < 5 ? "剛剛" : "\(ageSeconds)秒前"
                if !contact.isEmpty {
                    sub = "\(cache.totalCharCount)字(\(ageText)·\(String(contact.prefix(4))))"
                } else {
                    sub = "\(cache.totalCharCount)字(\(ageText)) · 點擊研判"
                }
            case .en:
                let ageText = ageSeconds < 5 ? "now" : "\(ageSeconds)s ago"
                if !contact.isEmpty {
                    sub = "\(cache.totalCharCount)ch (\(ageText)·\(String(contact.prefix(6))))"
                } else {
                    sub = "\(cache.totalCharCount)ch (\(ageText)) · Tap"
                }
            }
            return ReadScreenKeyPresentation(subtitle: sub, badge: .ready, isHighlighted: true)

        case .alreadyConsumedInOtherConversation:
            let sub: String
            switch language {
            case .zhCN: sub = "上一对话旧图 · 请重截屏"
            case .zhHK: sub = "上一段對話舊圖 · 請重截屏"
            case .en: sub = "Previous chat shot · Re-capture"
            }
            return ReadScreenKeyPresentation(subtitle: sub, badge: .crossChatAlert, isHighlighted: false)

        case .expired:
            let sub: String
            switch language {
            case .zhCN: sub = "已过期 · 请重新截屏"
            case .zhHK: sub = "已過期 · 請重新截屏"
            case .en: sub = "Expired · Re-capture screen"
            }
            return ReadScreenKeyPresentation(subtitle: sub, badge: .expiredAlert, isHighlighted: false)

        case .missing:
            return ReadScreenKeyPresentation(
                subtitle: strings.primaryReadScreenIdleSub,
                badge: .neutral,
                isHighlighted: false
            )
        }
    }
}
