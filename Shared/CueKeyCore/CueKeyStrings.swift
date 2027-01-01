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
        public let btnQuickSymbol: String
        public let quickSymbolModeNumeric: String
        public let quickSymbolSpace: String
        public let quickSymbolNewline: String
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

        // Hold-to-Talk Voice (v1.1.6 trilingual)
        public let voiceHoldDirectTitle: String
        public let voiceHoldPolishTitle: String
        public let voiceActivateTitle: String
        public let voiceActivateSubtitle: String
        public let voiceSingleShotTitle: String
        public let voiceSingleShotSubtitle: String
        public let voiceListeningTitle: String
        public let voiceCancelZoneTitle: String
        public let voiceCancelZoneSubtitle: String
        public let voiceProcessingDirect: String
        public let voiceProcessingPolish: String
        public let voiceCancelledToast: String
        public let voiceTooShortToast: String
        public let voiceMicOffBtn: String
        public let voiceSettingsKeepAliveToggle: String
        public let voiceSettingsIdleTimeoutLabel: String
        public let voiceReadyIdleFormat: String

        // CUEKEY-2: 3-Key Dashboard & Collapsible Secondary Drawer (trilingual)
        public let toolsDrawerExpand: String
        public let toolsDrawerCollapse: String
        public let backToReply: String
        public let dismissKeyboardAccessibility: String
        public let primaryReadScreenTitle: String
        public let primaryReadScreenIdleSub: String
        public let primaryReadScreenReadyBadge: String
        public let primaryReadScreenAlertBadge: String
        public let primaryReadScreenCompact: String
        public let primaryCandidateSlotTitle: String
        public let primaryCandidateSlotSub: String
        public let primaryCandidateSlotEmptyToast: String
        public let drawerVoiceDirect: String
        public let drawerVoicePolish: String
        public let drawerEngineOcr: String
        public let drawerEngineVl: String
        public let drawerManageProfiles: String
        public let drawerQuickCreateProfileFormat: String
        public let drawerProfileCreatedToastFormat: String
        public let drawerCustomRefineBtn: String
        public let drawerCustomRefineEmptyHint: String
        public let loadingRefiningFormat: String
        public let drawerVlEnabledToast: String
        public let drawerOcrEnabledToast: String
        public let drawerVoiceDirectToast: String
        public let drawerVoicePolishToast: String
        public let actionDraftCheckShort: String
        public let actionIcebreakerShort: String
        public let btnRefineShort: String

        // CUEKEY-7: Full Access & 3-Key Layout Cache Guidance (trilingual)
        public let fullAccessBannerCompactText: String
        public let noFullAccessReadScreenError: String
        public let noFullAccessActionTitle: String
        public let noScreenshotOrLiveCacheError: String
        public let primaryReadScreenNoFullAccessSub: String
        public let primaryReadScreenNoFullAccessBadge: String

        public func formatVoiceReadySubtitle(timeoutSeconds: Int) -> String {
            String(format: voiceReadyIdleFormat, timeoutSeconds)
        }

        public func formatQuickCreateProfile(name: String) -> String {
            String(format: drawerQuickCreateProfileFormat, name)
        }

        public func formatProfileCreatedToast(name: String) -> String {
            String(format: drawerProfileCreatedToastFormat, name)
        }

        public func formatLoadingRefining(label: String) -> String {
            String(format: loadingRefiningFormat, label)
        }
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
                btnQuickSymbol: "@符",
                quickSymbolModeNumeric: "123",
                quickSymbolSpace: "空格",
                quickSymbolNewline: "换行",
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
                openIosSettings: "前往系统设置",
                voiceHoldDirectTitle: "按住说话 · 语音直出",
                voiceHoldPolishTitle: "按住说话 · 第一人称润色",
                voiceActivateTitle: "点按激活免跳转语音通道",
                voiceActivateSubtitle: "激活后返回原 App 即可按住说话",
                voiceSingleShotTitle: "点按说话 · 用完即关麦",
                voiceSingleShotSubtitle: "单次录音 · 录完立即释放麦克风",
                voiceListeningTitle: "松开结束 · 上滑取消",
                voiceCancelZoneTitle: "松开手指 · 取消录音",
                voiceCancelZoneSubtitle: "松手即可取消 · 下滑继续说",
                voiceProcessingDirect: "正在转写…",
                voiceProcessingPolish: "正在第一人称润色…",
                voiceCancelledToast: "已取消录音",
                voiceTooShortToast: "说话时间太短，请按住说话",
                voiceMicOffBtn: "关麦",
                voiceSettingsKeepAliveToggle: "免跳转语音通道（默认开，无操作自动灭橙点）",
                voiceSettingsIdleTimeoutLabel: "空闲自动关麦时长",
                voiceReadyIdleFormat: "免跳转就绪 · %d秒自动关麦",
                toolsDrawerExpand: "工具",
                toolsDrawerCollapse: "收起",
                backToReply: "回消息",
                dismissKeyboardAccessibility: "收起键盘",
                primaryReadScreenTitle: "读屏出建议",
                primaryReadScreenIdleSub: "快捷指令 / 直播屏 · 点按即出建议",
                primaryReadScreenReadyBadge: "就绪",
                primaryReadScreenAlertBadge: "需重截",
                primaryReadScreenCompact: "读屏",
                primaryCandidateSlotTitle: "点选候选词直接上屏",
                primaryCandidateSlotSub: "读屏或说话后即出 3 条自然候选",
                primaryCandidateSlotEmptyToast: "请先点「读屏出建议」或「按住说话」生成候选回复",
                drawerVoiceDirect: "语音·直出",
                drawerVoicePolish: "语音·润色",
                drawerEngineOcr: "读屏·OCR",
                drawerEngineVl: "读屏·VL",
                drawerManageProfiles: "新建 / 管理档案",
                drawerQuickCreateProfileFormat: "建档「%@」",
                drawerProfileCreatedToastFormat: "已新建对象档案「%@」",
                drawerCustomRefineBtn: "提要求改",
                drawerCustomRefineEmptyHint: "先在输入框写微调要求（如更委婉），再点「提要求改」",
                loadingRefiningFormat: "正在按「%@」微调…",
                drawerVlEnabledToast: "已切至云端 VL 读屏引擎",
                drawerOcrEnabledToast: "已切至离线 OCR 优先引擎",
                drawerVoiceDirectToast: "语音已切至直出模式",
                drawerVoicePolishToast: "语音已切至第一人称润色模式",
                actionDraftCheckShort: "体检草稿",
                actionIcebreakerShort: "破冰续聊",
                btnRefineShort: "微调",
                fullAccessBannerCompactText: "未开「允许完全访问」，无法读捷径缓存与联网",
                noFullAccessReadScreenError: "请先在 系统设置 → 键盘 → CueKey 开启「允许完全访问」，否则无法读取捷径缓存与联网。",
                noFullAccessActionTitle: "去开启",
                noScreenshotOrLiveCacheError: "暂未读取到截图或直播屏缓存，请先轻点背面截屏、开启直播，或点右上角「工具」里的读剪贴板。",
                primaryReadScreenNoFullAccessSub: "请先在系统设置开启「允许完全访问」",
                primaryReadScreenNoFullAccessBadge: "需授权"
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
                btnQuickSymbol: "@符",
                quickSymbolModeNumeric: "123",
                quickSymbolSpace: "空格",
                quickSymbolNewline: "換行",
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
                openIosSettings: "前往系統設定",
                voiceHoldDirectTitle: "按住講嘢 · 語音直出",
                voiceHoldPolishTitle: "按住講嘢 · 第一人稱潤飾",
                voiceActivateTitle: "點按啟用免跳轉語音通道",
                voiceActivateSubtitle: "啟用後返去原 App 即可按住講嘢",
                voiceSingleShotTitle: "點按講嘢 · 用完即關咪",
                voiceSingleShotSubtitle: "單次錄音 · 錄完即刻釋放咪高峰",
                voiceListeningTitle: "鬆手結束 · 上滑取消",
                voiceCancelZoneTitle: "鬆開手指 · 取消錄音",
                voiceCancelZoneSubtitle: "鬆手即可取消 · 下滑繼續講",
                voiceProcessingDirect: "正在轉寫…",
                voiceProcessingPolish: "正在第一人稱潤飾…",
                voiceCancelledToast: "已取消錄音",
                voiceTooShortToast: "講嘢時間太短，請按住講嘢",
                voiceMicOffBtn: "關咪",
                voiceSettingsKeepAliveToggle: "免跳轉語音通道（預設開，空閒自動滅橙點）",
                voiceSettingsIdleTimeoutLabel: "空閒自動關咪時長",
                voiceReadyIdleFormat: "免跳轉就緒 · %d秒自動關咪",
                toolsDrawerExpand: "工具",
                toolsDrawerCollapse: "收起",
                backToReply: "覆訊息",
                dismissKeyboardAccessibility: "收起鍵盤",
                primaryReadScreenTitle: "讀屏出建議",
                primaryReadScreenIdleSub: "捷徑 / 直播畫面 · 點按即出建議",
                primaryReadScreenReadyBadge: "就緒",
                primaryReadScreenAlertBadge: "需重截",
                primaryReadScreenCompact: "讀屏",
                primaryCandidateSlotTitle: "點選候選詞直接上屏",
                primaryCandidateSlotSub: "讀屏或講嘢後即出 3 條自然候選",
                primaryCandidateSlotEmptyToast: "請先點「讀屏出建議」或「按住講嘢」生成候選回覆",
                drawerVoiceDirect: "語音·直出",
                drawerVoicePolish: "語音·潤飾",
                drawerEngineOcr: "讀屏·OCR",
                drawerEngineVl: "讀屏·VL",
                drawerManageProfiles: "新建 / 管理檔案",
                drawerQuickCreateProfileFormat: "建檔「%@」",
                drawerProfileCreatedToastFormat: "已新建對象檔案「%@」",
                drawerCustomRefineBtn: "提要求改",
                drawerCustomRefineEmptyHint: "先喺輸入框寫微調要求（如更委婉），再點「提要求改」",
                loadingRefiningFormat: "正在按「%@」微調…",
                drawerVlEnabledToast: "已切換至雲端 VL 讀屏引擎",
                drawerOcrEnabledToast: "已切換至離線 OCR 優先引擎",
                drawerVoiceDirectToast: "語音已切換至直出模式",
                drawerVoicePolishToast: "語音已切換至第一人稱潤飾模式",
                actionDraftCheckShort: "體檢草稿",
                actionIcebreakerShort: "破冰續聊",
                btnRefineShort: "微調",
                fullAccessBannerCompactText: "未開「允許完全取用」，無法讀捷徑快取與聯網",
                noFullAccessReadScreenError: "請先喺 系統設定 → 鍵盤 → CueKey 開啟「允許完全取用」，否則無法讀取捷徑快取與聯網。",
                noFullAccessActionTitle: "去開啟",
                noScreenshotOrLiveCacheError: "暫未讀取到截圖或直播畫面快取，請先輕點背面截圖、開啟直播，或點右上角「工具」裡的讀剪貼簿。",
                primaryReadScreenNoFullAccessSub: "請先喺系統設定開啟「允許完全取用」",
                primaryReadScreenNoFullAccessBadge: "需授權"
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
                btnQuickSymbol: "@#",
                quickSymbolModeNumeric: "123",
                quickSymbolSpace: "Space",
                quickSymbolNewline: "Return",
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
                openIosSettings: "Open iOS Settings",
                voiceHoldDirectTitle: "Hold to Talk · Direct",
                voiceHoldPolishTitle: "Hold to Talk · Polish",
                voiceActivateTitle: "Tap to Activate No-Jump Voice",
                voiceActivateSubtitle: "Return to chat to hold & talk",
                voiceSingleShotTitle: "Tap to Speak · Auto Mic-Off",
                voiceSingleShotSubtitle: "Single-shot · Releases mic immediately",
                voiceListeningTitle: "Release to Send · Slide Up",
                voiceCancelZoneTitle: "Release to Cancel",
                voiceCancelZoneSubtitle: "Release to cancel · Slide down",
                voiceProcessingDirect: "Transcribing…",
                voiceProcessingPolish: "Polishing reply…",
                voiceCancelledToast: "Recording cancelled",
                voiceTooShortToast: "Too short — hold while speaking",
                voiceMicOffBtn: "Mic Off",
                voiceSettingsKeepAliveToggle: "No-Jump Voice Channel (auto mic-off on idle)",
                voiceSettingsIdleTimeoutLabel: "Auto Mic-Off Timeout",
                voiceReadyIdleFormat: "Ready · %ds auto mic-off",
                toolsDrawerExpand: "Tools",
                toolsDrawerCollapse: "Hide",
                backToReply: "Reply",
                dismissKeyboardAccessibility: "Dismiss",
                primaryReadScreenTitle: "Read Screen",
                primaryReadScreenIdleSub: "Shortcut / Live · Tap for replies",
                primaryReadScreenReadyBadge: "Ready",
                primaryReadScreenAlertBadge: "Stale",
                primaryReadScreenCompact: "Scan",
                primaryCandidateSlotTitle: "Tap a reply to insert",
                primaryCandidateSlotSub: "3 natural replies appear after scan or voice",
                primaryCandidateSlotEmptyToast: "Tap Read Screen or Hold to Talk first",
                drawerVoiceDirect: "Direct",
                drawerVoicePolish: "Polish",
                drawerEngineOcr: "OCR",
                drawerEngineVl: "Cloud VL",
                drawerManageProfiles: "New / Manage Profiles",
                drawerQuickCreateProfileFormat: "Save \"%@\"",
                drawerProfileCreatedToastFormat: "Saved profile \"%@\"",
                drawerCustomRefineBtn: "Custom Edit",
                drawerCustomRefineEmptyHint: "Type edit instructions in the box first, then tap Custom Edit",
                loadingRefiningFormat: "Refining (%@)…",
                drawerVlEnabledToast: "Switched to Cloud VL engine",
                drawerOcrEnabledToast: "Switched to Offline OCR engine",
                drawerVoiceDirectToast: "Voice switched to Direct",
                drawerVoicePolishToast: "Voice switched to Polish",
                actionDraftCheckShort: "Check Draft",
                actionIcebreakerShort: "Icebreaker",
                btnRefineShort: "Refine",
                fullAccessBannerCompactText: "Allow Full Access OFF — enable for Shortcuts & AI",
                noFullAccessReadScreenError: "Enable Allow Full Access in Settings → Keyboards → CueKey to read Shortcut cache and use AI.",
                noFullAccessActionTitle: "Settings",
                noScreenshotOrLiveCacheError: "No screenshot or live screen cache found. Capture via Back Tap, start Live Broadcast, or tap Clipboard in top-right Tools.",
                primaryReadScreenNoFullAccessSub: "Enable Allow Full Access in Settings first",
                primaryReadScreenNoFullAccessBadge: "Off"
            )
        }
    }
}
