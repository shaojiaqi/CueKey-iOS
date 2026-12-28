import Foundation

/// In-app trilingual localization catalog (`zh-Hans`, `zh-HK`, `en`) independent of iOS system language.
/// Synchronized in real time across CueKeyApp and CueKeyKeyboard via App Group `AiConfig.appLanguage`.
public enum CueKeyStrings {
    public struct Pack: Sendable {
        public let appName: String
        public let appTagline: String

        // Tabs
        public let tabHome: String
        public let tabProfiles: String
        public let tabModelsVoice: String
        public let tabSystem: String

        // Keyboard Top Bar & Modes
        public let modeReply: String
        public let modeAskAi: String
        public let clearPanel: String
        public let targetLangPrefix: String

        // Keyboard Idle Actions
        public let actionReadShortcutScreenshot: String
        public let actionReadClipboard: String
        public let actionAppendClipboard: String
        public let actionDraftCheck: String
        public let actionIcebreaker: String
        public let actionVoiceDirect: String
        public let actionVoicePolish: String
        public let liveScreenAnalyzePrefix: String

        // Keyboard Ask AI
        public let askFromInput: String
        public let askFromClipboard: String
        public let askFromScreenshot: String
        public let insertLastAnswer: String

        // Keyboard Result & Bottom Bar
        public let loadingJudging: String
        public let loadingDrafting: String
        public let btnRefreshBatch: String
        public let btnExpandRefine: String
        public let btnSendPart1: String
        public let btnSendPart2: String
        public let btnUndo: String
        public let btnBackspace: String
        public let btnClearInput: String
        public let btnSwitchKeyboard: String
        public let btnSettings: String
        public let factSaveBtn: String
        public let factIgnoreBtn: String
        public let originalGistPrefix: String
        public let backTransPrefix: String
        public let noFullAccessWarning: String
        public let noApiKeyWarning: String

        // Main App Sections
        public let homeKeyboardStatusTitle: String
        public let homeShortcutsGuideTitle: String
        public let homeLiveBroadcastTitle: String
        public let homeSandboxTitle: String
        public let openIosSettings: String
    }

    public static func forLanguage(_ lang: AppLanguage) -> Pack {
        switch lang {
        case .zhCN:
            return Pack(
                appName: "分寸键盘 CueKey",
                appTagline: "先研判局势，再给出恰到好处的回复",
                tabHome: "首页",
                tabProfiles: "档案与场景",
                tabModelsVoice: "模型与语音",
                tabSystem: "外观与系统",
                modeReply: "回消息",
                modeAskAi: "问AI",
                clearPanel: "清屏",
                targetLangPrefix: "语言",
                actionReadShortcutScreenshot: "读快捷指令/截图",
                actionReadClipboard: "读剪贴板",
                actionAppendClipboard: "+追加剪贴板",
                actionDraftCheck: "体检/润色草稿",
                actionIcebreaker: "破冰续聊",
                actionVoiceDirect: "语音直出",
                actionVoicePolish: "语音润色",
                liveScreenAnalyzePrefix: "读屏幕分析",
                askFromInput: "读输入框问",
                askFromClipboard: "读剪贴板问",
                askFromScreenshot: "读截图问",
                insertLastAnswer: "一键填入上次回答",
                loadingJudging: "正在研判局势与风险…",
                loadingDrafting: "研判完成，正在起草候选…",
                btnRefreshBatch: "换一批",
                btnExpandRefine: "微调 ▾",
                btnSendPart1: "发第1句",
                btnSendPart2: "发第2句",
                btnUndo: "撤销",
                btnBackspace: "退格",
                btnClearInput: "清空",
                btnSwitchKeyboard: "切键盘",
                btnSettings: "设置",
                factSaveBtn: "存入档案",
                factIgnoreBtn: "忽略",
                originalGistPrefix: "原意：",
                backTransPrefix: "参考：",
                noFullAccessWarning: "尚未开启「允许完全访问」，请前往系统设置 → 键盘 → CueKey 开启以使用联网研判与剪贴板。",
                noApiKeyWarning: "尚未配置 API Key，请点右下角「设置」前往主 App 配置。",
                homeKeyboardStatusTitle: "键盘启用与完全访问自检",
                homeShortcutsGuideTitle: "快捷指令 + 背面轻点（推荐静默读屏）",
                homeLiveBroadcastTitle: "可选：ReplayKit 直播读屏模式",
                homeSandboxTitle: "内置沙盒测试框",
                openIosSettings: "前往系统设置"
            )
        case .zhHK:
            return Pack(
                appName: "分寸鍵盤 CueKey",
                appTagline: "先睇清局勢，再畀恰到好處嘅回覆",
                tabHome: "首頁",
                tabProfiles: "檔案與場景",
                tabModelsVoice: "模型與語音",
                tabSystem: "外觀與系統",
                modeReply: "覆訊息",
                modeAskAi: "問AI",
                clearPanel: "清屏",
                targetLangPrefix: "語言",
                actionReadShortcutScreenshot: "讀捷徑/最新截圖",
                actionReadClipboard: "讀剪貼簿",
                actionAppendClipboard: "+追加剪貼簿",
                actionDraftCheck: "體檢/潤飾草稿",
                actionIcebreaker: "破冰續聊",
                actionVoiceDirect: "語音直出",
                actionVoicePolish: "語音潤飾",
                liveScreenAnalyzePrefix: "讀畫面分析",
                askFromInput: "讀輸入框問",
                askFromClipboard: "讀剪貼簿問",
                askFromScreenshot: "讀截圖問",
                insertLastAnswer: "一鍵填入上次回答",
                loadingJudging: "正在研判局勢與風險…",
                loadingDrafting: "研判完成，正在起草候選…",
                btnRefreshBatch: "換一批",
                btnExpandRefine: "微調 ▾",
                btnSendPart1: "發第1句",
                btnSendPart2: "發第2句",
                btnUndo: "撤銷",
                btnBackspace: "退格",
                btnClearInput: "清空",
                btnSwitchKeyboard: "轉鍵盤",
                btnSettings: "設定",
                factSaveBtn: "存入檔案",
                factIgnoreBtn: "略過",
                originalGistPrefix: "原意：",
                backTransPrefix: "參考：",
                noFullAccessWarning: "未開啟「允許完全取用」，請到系統設定 → 鍵盤 → CueKey 開啟。",
                noApiKeyWarning: "未設定 API Key，請點右下角「設定」前往主 App 填寫。",
                homeKeyboardStatusTitle: "鍵盤啟用與完全取用自檢",
                homeShortcutsGuideTitle: "捷徑 + 輕點背面（推薦靜默讀圖）",
                homeLiveBroadcastTitle: "可選：ReplayKit 直播讀畫面模式",
                homeSandboxTitle: "內置沙盒測試框",
                openIosSettings: "前往系統設定"
            )
        case .en:
            return Pack(
                appName: "CueKey Keyboard",
                appTagline: "Judge first, then draft replies with restraint",
                tabHome: "Home",
                tabProfiles: "Profiles",
                tabModelsVoice: "Models & Voice",
                tabSystem: "System",
                modeReply: "Reply",
                modeAskAi: "Ask AI",
                clearPanel: "Clear",
                targetLangPrefix: "Lang",
                actionReadShortcutScreenshot: "Shortcut / Shot",
                actionReadClipboard: "Clipboard",
                actionAppendClipboard: "+Append Clip",
                actionDraftCheck: "Check Draft",
                actionIcebreaker: "Icebreaker",
                actionVoiceDirect: "Voice Direct",
                actionVoicePolish: "Voice Polish",
                liveScreenAnalyzePrefix: "Live Screen",
                askFromInput: "Ask Input",
                askFromClipboard: "Ask Clip",
                askFromScreenshot: "Ask Shot",
                insertLastAnswer: "Insert Last Answer",
                loadingJudging: "Analyzing intent & risk…",
                loadingDrafting: "Drafting natural replies…",
                btnRefreshBatch: "More",
                btnExpandRefine: "Refine ▾",
                btnSendPart1: "Send #1",
                btnSendPart2: "Send #2",
                btnUndo: "Undo",
                btnBackspace: "Del",
                btnClearInput: "Clear",
                btnSwitchKeyboard: "Globe",
                btnSettings: "Settings",
                factSaveBtn: "Save Fact",
                factIgnoreBtn: "Ignore",
                originalGistPrefix: "Meaning: ",
                backTransPrefix: "Note: ",
                noFullAccessWarning: "Allow Full Access is OFF. Enable it in Settings → Keyboards → CueKey to use AI analysis and clipboard.",
                noApiKeyWarning: "API Key not configured. Tap Settings to configure in CueKey App.",
                homeKeyboardStatusTitle: "Keyboard & Full Access Check",
                homeShortcutsGuideTitle: "Shortcuts + Back Tap (Recommended)",
                homeLiveBroadcastTitle: "Optional: ReplayKit Live Screen Mode",
                homeSandboxTitle: "Built-in Sandbox Input",
                openIosSettings: "Open iOS Settings"
            )
        }
    }
}
