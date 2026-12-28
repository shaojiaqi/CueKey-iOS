# CueKey-iOS（分寸鍵盤 iOS 版）

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文（香港）](README.zh-TW.md)

**先睇清局勢，再畀恰到好處嘅回覆** —— 原生 Swift 開發嘅 iOS 分寸鍵盤，內置 6 套可插拔場景能力包、Apple Vision 端側離線 OCR、捷徑 + 輕點背面靜默截圖、可選 ReplayKit 直播讀畫面、第一人稱跨語言語音潤飾，並與 Android 版 `cuekey-backup.json` **100% 互通**。

> 鍵盤擴充採用 **純 UIKit** 嚴守 iOS `<50–60 MB` 記憶體紅線；主 App 採用 4 Tab SwiftUI 卡片化設計；核心邏輯抽離為純 Foundation/Vision 模組 `CueKeyCore`。

---

## 核心特色

- **先研判再起草（Judge-First）**：起草前先判斷意圖、潛台詞、0–9 風險分、雷區與節奏；支援 5 分鐘快取、可選 Track B Jev `/v1/systemone`、主備模型 429/5xx 自動降級。
- **7 條去 AI 味鐵律 + 防捏造約束**：零複述原話、單拍自然口語、非正式場景自動去掉句尾書面句號 `。`、嚴格遵守「我的檔案」絕不亂編事實。
- **6 套內置場景能力包**：`戀愛社交`、`職場溝通`、`日常朋友·通用`、`營養師諮詢`、`律師合規`、`AI 提問助手`，支援 JSON 匯入匯出。
- **三語獨立切換 + 跨語言安全上屏**：可喺 App 內直接切換簡中 / 港式粵語 / English（無須改系統語言）；候選卡片附淺灰母語回譯核對，**點按上屏嚴格只插入目標語正文**。
- **Apple Vision 離線 OCR + 幾何排版解析**：自動區分左右氣泡、過濾微信左上角未讀角標（如 `268`）認人配對檔案、保留居中時間戳 `[時間: ...]`、自動裁走誤截入嘅本鍵盤區域。
- **兩種讀圖方案**：
  1. **捷徑 + 輕點背面 / 動作按鈕（推薦）**：透過 `AnalyzeScreenshotIntent` 記憶體內離線 OCR，**絕不寫入系統相簿**；
  2. **可選 ReplayKit 直播讀畫面**：每 2 秒抽 1 幀 720px 灰階離線 OCR，設有 **雙側氣泡對話門控**，記住最近 6 條去重對方訊息，擴充內零網絡請求。
- **主 App 語音接力 + 20ms 本地靜音過濾**：支援矽基流動雲端 ASR 同 Apple `SFSpeechRecognizer` 端側離線識別。

---

## 3 步用個人免費 Apple ID 裝入 iPhone（Xcode）

1. **開啟工程**：
   - 用 Xcode 開啟 `CueKey.xcodeproj`；如需自訂 Bundle ID 前綴，修改 [`Config/CueKey.xcconfig`](Config/CueKey.xcconfig) 內嘅 `CUEKEY_BUNDLE_PREFIX` 後執行 `xcodegen generate`。
2. **為 3 個 Target 揀選你嘅 Personal Team**：
   - 喺 Xcode → **CueKey** → **Signing & Capabilities**，分別為 `CueKeyApp`、`CueKeyKeyboard`、`CueKeyLiveBroadcast` 揀選你嘅個人 Apple ID Team，並確認 3 個 Target 嘅 **App Groups** 一致。
3. **插線按 `Cmd+R` 安裝並啟用鍵盤**：
   - 揀選你嘅 iPhone 按 **`Cmd+R`**；
   - 喺 iPhone **設定 → 一般 → VPN 與裝置管理** 信任開發者憑證；
   - **設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤 → CueKey**，再開啟 **允許完全取用**；
   - 打開 **CueKey** → **模型與語音** 填入 API Key（只加密存於 Keychain），即刻可以喺首頁沙盒試用！

---

## 捷徑 + 輕點背面設定

1. 打開系統 **捷徑** App → 右上角 **+** 新增；
2. 加入動作 **截圖（Take Screenshot）**；
3. 加入動作 **CueKey 分析截图** 並傳入上一步截圖；
4. 前往 **設定 → 輔助使用 → 觸控 → 輕點背面 → 輕點兩下** 綁定呢個捷徑。

---

## 授權與致謝

本專案採用 [MIT License](LICENSE) 開源，詳見 [NOTICE](NOTICE)。特別鳴謝 [jev-chat / jev-chat-jarvis](https://github.com/jev-chat/jev-chat-jarvis)（MIT）帶來嘅鍵盤互動與低記憶體 ReplayKit 讀屏架構啟發。
