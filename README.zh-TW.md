<div align="center">

# CueKey-iOS · 分寸鍵盤

**先睇清局勢，再畀恰到好處嘅回覆 —— 原生 SwiftUI + UIKit iOS AI 鍵盤，內置 Apple Vision 端側離線 OCR、捷徑輕點背面靜默讀屏、按住說話語音潤飾與 BYOK 自備密鑰私隱保護。**

[![TestFlight 公測](https://img.shields.io/badge/TestFlight-%E5%85%AC%E6%B8%AC%E4%B8%8A%E9%99%90%20200%20%E4%BA%BA-0a84ff?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AKhtmvSK)
[![Release](https://img.shields.io/github/v/release/shaojiaqi/CueKey-iOS?style=flat-square&color=4f6f44)](https://github.com/shaojiaqi/CueKey-iOS/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-iOS%2017.0%2B%20(SwiftUI%20%2B%20UIKit)-0a84ff?style=flat-square&logo=apple&logoColor=white)](#快速開始與安裝方式)
[![QA Gate](https://img.shields.io/badge/QA%20Gate-44%20Core%20%2B%20210%20UI%20States%20%2B%2015%20OCR%20%2B%20CI%20%2B%20Maestro-brightgreen?style=flat-square)](#工程質素門禁)
[![Android 版](https://img.shields.io/badge/Android%20%E7%89%88-shaojiaqi%2FCueKey-3ddc84?style=flat-square&logo=android&logoColor=white)](https://github.com/shaojiaqi/CueKey)

[English](README.md) | [简体中文](README.zh-CN.md) | **繁體中文（香港）**

**[🚀 加入 TestFlight 公開測試（公測上限 200 人）](https://testflight.apple.com/join/AKhtmvSK)** · [5 分鐘上手指南（iOS）](https://jiaqi.chat/cuekey/guide/#ios) · [產品介紹頁](https://jiaqi.chat/cuekey/) · [中文技術手冊](https://confluence.jiaqi.chat/pages/viewpage.action?pageId=161153045)

[Release 下載 (v1.3.1)](https://github.com/shaojiaqi/CueKey-iOS/releases/latest) · [Android 同源版](https://github.com/shaojiaqi/CueKey) · [核心能力](#核心能力) · [實測截圖](#模擬器實測截圖) · [系統架構](#系統架構) · [快速開始與安裝](#快速開始與安裝方式) · [私隱承諾](#私隱與安全承諾)

</div>

---

## CueKey-iOS 係乜嘢，又唔係乜嘢

**佢係乜嘢：** CueKey-iOS 係標準嘅 iOS 第三方鍵盤擴充（`UIInputViewController`），專注喺回覆前 **先睇清語境、評估分寸風險，再建議自然簡短嘅回覆候選**。適用於 WhatsApp、微信、iMessage、Telegram、Slack 或任何 iOS 輸入框，透過標準 `textDocumentProxy.insertText()` 上屏，零第三方 App 注入，亦絕唔會自動傳送。

**佢唔係乜嘢：** CueKey **唔係** 用嚟取代系統 26 鍵全鍵盤手打長文嘅一般輸入法，而係專注語境研判、跨語言第一人稱語音潤飾、`@符`/數字快捷微調與隨處「問 AI」嘅副駕鍵盤。需要連續手動打字時，輕點左下角地球掣即可一鍵切回系統鍵盤。

> **低記憶體與合規架構：** `CueKeyKeyboard.appex` 以 **純 UIKit** 編寫，並將 Apple Vision OCR 物理拆包為獨立 `CueKeyVision` 模組，實測獨立鍵盤進程物理記憶體穩定於 **~33 MB**（遠低於 iOS `<50–60 MB` Jetsam 紅線）；主 App 採用 4 Tab SwiftUI 卡片設計；核心演算法位於 `CueKeyCore`。

---

## v1.3.1（Build 20）更新亮點

- **徹底修復捷徑已讀屏但鍵盤報無快取嘅 5 處跨進程根因（`CUEKEY-7`）**：統一修復 3 個 Target 嘅 `Info.plist` Keychain Access Group 前綴校驗、新增 App Group 原子檔案 / UserDefaults / Keychain 三通道橋接同腦裂恢復、支援 App Group 容器延遲掛載動態重探、未開啟完全取用時給予清晰引導而非誤報無快取，並優化首屏 3 鍵文案。
- **儲存 API Key 自動收起鍵盤與淺色模式空白行修復（`CUEKEY-6`）**：喺主 App 儲存 API Key、模型設定或檔案後自動收起系統鍵盤，同時根治淺色模式下 API Key 輸入行顯示空白嘅問題。
- **獨立盲審 4 項邊界加固**：消除儲存/顯隱切換時嘅焦點競態、引入清除墓碑（tombstone）防止腦裂同延遲掛載後舊快取復活、限制 Keychain 鏡像載荷體積上限，並加固停止直播後嘅快照防復活保護。
- **延續 v1.3.0 基礎能力**：保留首屏 3 實體鍵瘦身、可摺疊二級工具列抽屜同 GitHub Actions `ios-ci` 自動化門禁（現已擴展至 44 項核心與屬性測試）。

---

## 核心能力

### 1. 先研判、後起草與跨語言安全上屏
- **雙階段研判流程（Judge → Draft）**：起草前先判斷意圖、潛台詞、`0–9` 分寸風險分、雷區與節奏；支援 5 分鐘 TTL 快取（按日期與時段隔離），並喺主模型遇 HTTP `429` / `5xx` / 逾時時自動切換備援模型。
- **BYOK 自備密鑰 + 可選 Track B**：內置矽基流動一鍵預設（`DeepSeek-V4.1-Flash`、`Qwen3-30B-A3B-Instruct`、`Qwen3-VL-30B-A3B-Instruct`、`SenseVoiceSmall`），兼容任何 OpenAI `/v1/chat/completions` 介面；亦可選配 Track B（Jev `/v1/systemone`）機率研判並於異常時自動回退 Track A。
- **6 套內置場景能力包 + JSON 匯入匯出**：內置 `日常朋友·通用`、`戀愛社交`、`職場溝通`、`營養師諮詢`、`律師合規`、`AI 提問助手`，與 Android 版 `schemaVersion = 1` 協議完全一致。
- **防捏造、跨日時間錨點與末條我方第一人稱視角鎖**：
  - 「我的檔案（`SelfProfile`）」支援設定常用稱呼 `displayName` 與個人事實邊界，避免模型亂編未發生過嘅行程或經歷；
  - 自動注入裝置當日日期與時段作為時間錨點，準確理解「尋晚」「聽日」等跨日時間詞；
  - 偵測對話最後一條氣泡係咪自己發出（`isLastMessageFromSelf`），自動鎖定第一人稱順延補充視角，唔會誤將自己講過嘅說話當成對方。
- **7 條去 AI 味規則與自然標點**：零複述原話、單拍口語短句、中文多小句以 `，` / `？` 自然斷句、非正式場合自動去掉句尾書面句號 `。`，戀愛場景預設提供 3 槽位異構候選。
- **發前分寸脈搏（`<0.1ms` 端側即時雷達）**：輸入草稿時即時偵測中/港/美敏感號碼、急促追問、職場過度承諾與深夜長文，零網絡原位溫和提醒。
- **建議留白一鍵收起鍵盤 + 首屏自動建檔記憶**：日常/職場客套收尾時提供「建議留白 · 收起鍵盤」克制離場膠囊；OCR 捕捉新偏好時於研判卡下方首屏提供一鍵「建檔記住」。
- **8 語種 OCR + 跨語言核對與安全上屏**：Apple Vision 離線 OCR 支援 8 語種自動偵測；局勢研判與淺灰母語回譯始終以你揀選嘅介面語言呈現，**點按候選嚴格只插入目標語正文，絕不誤發回譯**。

### 2. 雙通道私隱讀屏與 Apple Vision 離線 OCR
- **捷徑 + 輕點背面 / 動作按鈕（推薦）**：隨 App 附帶經 Apple 簽名嘅 `.shortcut`（`CueKeyAnalyzeScreenshot.shortcut`）一鍵匯入，透過 `AnalyzeScreenshotIntent` 直接喺記憶體內完成 **Apple Vision 離線 OCR**，**絕不寫入系統相簿**。
- **雙訊號氣泡歸屬 + 抗干擾排版解析**：結合氣泡底色採樣與左右頭像邊欄雙訊號區分說話人；自動過濾微信左上角未讀角標（如 `268`）、群組置頂公告、緊貼氣泡嘅淺灰引用框、截圖套截圖微字、巨型貼圖大字及 OCR 雜訊碎塊，並自動識別頂欄聯絡人配對檔案與保留居中時間戳。
- **可選 ReplayKit 直播讀畫面（`CueKeyLiveBroadcast`）**：每 2 秒於 `autoreleasepool` 內抽 1 幀灰階圖跑端側離線 OCR，**擴充內零網絡請求**，記住最近 6 條去重訊息；停止錄影時同步清除狀態並即時隱藏橫幅。
- **iOS 16+ `UIPasteControl` 免彈窗剪貼簿**：以原生貼上按鈕讀取已複製對話，避免重複彈出系統貼上授權確認框。

### 3. 按住說話語音輸入與本地 20ms VAD
- **按住說話 · 放手即停 · 上滑取消**：自由切換 **`直出`**（辨識後直接上屏，支援撤銷）與 **`潤飾`**（以母語講出想法 → 生成地道目標語候選並附母語回譯）。
- **預設 60 秒絕對逾時自動關咪免跳轉通道**：主 App 啟動絕唔會佔用咪高峰；手動啟用後可於通訊 App 內直接按住說話免跳轉，閒置滿逾時上限（預設 `60s`，可選 `30s / 60s / 3m`）或收起鍵盤後自動徹底釋放咪高峰，另設一鍵關咪掣；未啟用時平滑回退 `cuekey://voice` 接力錄音。
- **本地 20ms PCM 靜音過濾 + 個人常用詞**：先喺本機攔截純靜音同誤觸再傳送，節省額度；支援個人常用詞與易錯替換規則，並支援矽基流動雲端 ASR 或 Apple `SFSpeechRecognizer` 端側離線辨識。

### 4. 鍵盤微編輯、防串台與系統合規
- **可摺疊 `@符` 與 `123` 快捷條（`QuickSymbolCatalog`）**：一鍵展開 34pt 緊湊快捷條，快速輸入 `@`（高亮顯示，方便群組標註）、常用標點與數字，絕不覆蓋候選撤銷緩衝。
- **4 重防串台機制（iOS 16+ `documentIdentifier`）**：切換對話視窗即時清空舊 `.result` 候選、「問 AI」上下文、未完成請求與自動綁定人設；攔截跨對話重複使用已消費或逾 60 秒嘅舊截圖快取；IPC 一律直讀磁碟原子檔案。
- **App Store Guideline 4.4.1 合規**：密碼/驗證碼輸入框自動隱藏 AI 面板；按 `needsInputModeSwitchKey` 自適應 iPhone SE 3（375pt）與全面屏機型（iPhone 16 Pro Max 440pt）。

### 5. 與 Android 版 100% 備份協議互通
- 與 **[CueKey Android（`v2.4.1+`）](https://github.com/shaojiaqi/CueKey)** 互通 `cuekey-backup.json` 備份與 `ScenarioPack` 規格，設定、我的檔案、聯絡人檔案及場景包雙向遷移零痛點，匯出時自動剝離所有 API Key。
- 透過跨端黃金夾具差異測試（`Tests/CueKeyCoreTests/Fixtures/shared_golden_corpus.json`）與 2×100 組屬性測試確保雙端行為一致。

---

## 模擬器實測截圖

以下截圖全數採自 **iPhone 16 Pro Max（440×956pt @3x）** 及 **iPhone SE 3（375×667pt @2x）** 模擬器，採用脫敏合成測試資料（零真實對話、零密鑰明文，並已剝離 EXIF 元資料）：

| 首頁主介面（iPhone 16 Pro Max · 淺色） | 獨立 `CueKeyKeyboard.appex` 待機態（16 Pro Max · 淺色） |
| :---: | :---: |
| <img src="docs/screenshots/01_home_light_promax.png" alt="首頁主介面" width="280" /> | <img src="docs/screenshots/02_keyboard_idle_promax_light.png" alt="鍵盤待機態" width="280" /> |

| 深色模式 + 直播讀屏橫幅 + `@符 / 123` 快捷條（440pt） | 研判風險卡 + 多行跨語言候選與母語回譯 + 微調膠囊 |
| :---: | :---: |
| <img src="docs/screenshots/03_keyboard_symbols_promax_dark.png" alt="深色快捷符號條" width="320" /> | <img src="docs/screenshots/04_keyboard_result_crosslingual.png" alt="跨語言研判結果卡" width="320" /> |

| iPhone SE 3 375pt 緊湊小屏零裁切（地球掣 + 藍發送掣） | 模型與語音設定頁（Keychain 隔離 · 密鑰空態） |
| :---: | :---: |
| <img src="docs/screenshots/05_keyboard_se_compact.png" alt="iPhone SE 小屏緊湊態" width="300" /> | <img src="docs/screenshots/06_models_voice_settings.png" alt="模型與語音設定頁" width="280" /> |

---

## 系統架構

```text
[防串台守衛] textDocumentProxy.documentIdentifier -> 切對話清空舊候選 / 解綁人設 / 攔截跨對話舊截圖
          │
[多源輸入、按住說話與快捷符號條]
  ├── 捷徑 + 輕點背面 -> AnalyzeScreenshotIntent -> Apple Vision 離線 OCR（純記憶體，相簿 0 新增）
  ├── 可選 ReplayKit（CueKeyLiveBroadcast）-> 每 2 秒灰階抽幀 -> 端側離線 OCR（擴充內零聯網）
  ├── iOS 16+ UIPasteControl（免彈窗貼上）| 體檢草稿 | 破冰續聊
  ├── 按住說話語音 -> 16kHz PCM -> 本地 20ms VAD 靜音過濾 -> 矽基流動雲端 ASR / Apple 離線辨識
  │     └── [直出] 直接上屏（可撤銷） | [潤飾] 母語想法 -> 目標語言候選 + 淺灰母語回譯
  ├── 可摺疊 @符 / 123 快捷條（QuickSymbolCatalog，不覆蓋撤銷緩衝）
  └── 鍵盤內「問 AI」多輪面板（回覆僅留面板內，手動確認後插入或複製）
          │
          ▼  (App Group 原子檔案 + Darwin 通知；免費 Personal Team 自動降級共享 Keychain)
[Stage 1 · 研判層]（介面母語輸出 + 5 分鐘 TTL 快取 + 主備 429/5xx 自動降級）
  ├── 軌道 A（預設）：OpenAI 兼容介面嚴格 JSON 局勢研判
  └── 軌道 B（可選）：Jev /v1/systemone 機率研判（異常自動回退軌道 A）
          │
          ▼
[Stage 2 · 起草層]
  目標語言鎖定 + ScenarioPack（紅線與本地 FAQ）+ 我的檔案（防捏造）
  + 對象檔案 + 即時時間錨點 + 末條我方第一人稱視角鎖 + 7 條去 AI 味規則
          │
          ▼
[安全上屏] 嚴格只執行 textDocumentProxy.insertText(candidate.text)（絕不混入回譯、絕不自動傳送）
```

---

## 快速開始與安裝方式

> 想睇圖文精排版一步步配通？直接閱讀 **[5 分鐘上手指南（iOS）](https://jiaqi.chat/cuekey/guide/#ios)**；更多介紹同完整技術細節可查閱 [產品介紹頁](https://jiaqi.chat/cuekey/) 同 [中文技術手冊](https://confluence.jiaqi.chat/pages/viewpage.action?pageId=161153045)。

### 方式一：直接加入 TestFlight 公開測試（推薦，免編譯）

唔使設定 Xcode 或開發者憑證，直接喺 iPhone 安裝試用（公測上限 200 人）：

1. **加入公開測試**：喺 iPhone 安裝 Apple 官方 **TestFlight** App，再打開 **[https://testflight.apple.com/join/AKhtmvSK](https://testflight.apple.com/join/AKhtmvSK)**（支援 iOS 17.0+），點選 **接受 → 安裝**。
2. **啟用鍵盤並允許完全取用**：前往 **設定 → 一般 → 鍵盤 → 鍵盤 → 新增鍵盤 → CueKey**，再點入 **CueKey** 開啟 **允許完全取用**。
3. **設定自有 API Key（BYOK）**：打開 **CueKey** → **模型與語音**，一鍵套用矽基流動推薦配置或填入任意 OpenAI 兼容 API Key，即可喺首頁沙盒試用。
4. **一鍵設定輕點背面靜默讀屏**：喺首頁點 **「一鍵匯入捷徑」** 安裝內置簽名捷徑，再到 **設定 → 輔助使用 → 觸控 → 輕點背面 → 輕點兩下**（或 iPhone 15 Pro+ 動作按鈕）綁定即可。

### 方式二：開發者從原始碼建置

支援 **免費個人 Apple ID** 及 **付費 Apple 開發者帳號（含 TestFlight 分發）**：

1. **開啟工程並按需修改 `Config/CueKey.xcconfig`**：
   - 使用 Xcode 16+ 開啟 `CueKey.xcodeproj`（iOS 17.0+）。
   - 如需自訂唯一 Bundle ID 前綴，修改 [`Config/CueKey.xcconfig`](Config/CueKey.xcconfig) 內嘅 `CUEKEY_BUNDLE_PREFIX`（例如 `com.yourname.cuekey.ios`）及 `DEVELOPMENT_TEAM`。
2. **為 3 個 Target 揀選簽名 Team**：
   - 喺 Xcode → **CueKey** 專案 → **Signing & Capabilities**，分別為 `CueKeyApp`、`CueKeyKeyboard`、`CueKeyLiveBroadcast` 揀選你嘅 Apple ID / Team。
   - **免費個人帳號說明**：付費帳號預設啟用 `App Groups`（`group.<前綴>`）與 `Keychain Sharing`；如用免費 Personal Team，只需移除 3 個 Target 嘅 `com.apple.security.application-groups`，`CueKeySharedStore` 會自動降級使用共享 Keychain 同步資料。
3. **插線按 `Cmd+R` 編譯安裝並信任憑證**：
   - 連接 iPhone 按 **`Cmd+R`** 安裝到真機；
   - 喺 iPhone 打開 **設定 → 一般 → VPN 與裝置管理** 信任開發者憑證。
4. **完成初始化設定**：參照上方「方式一」第 2–4 步，啟用鍵盤、填入 BYOK API Key 並匯入輕點背面捷徑即可開始使用。

---

## 工程質素門禁

專案內置 8 步可重複執行嘅本地 QA 門禁（[`scripts/sim_qa.sh`](scripts/sim_qa.sh)）及事故映射評審清單（[`REVIEW.md`](REVIEW.md)）：

```bash
# 1. 執行 CueKeyCore 單元測試 + 跨端黃金夾具差異測試 + 2x100 屬性測試（共 44 項，已接入 GitHub Actions ios-ci）
swift test

# 2. 執行完整 8 步 iOS Simulator QA 門禁（含 210 態組合矩陣、200 步 FSM 隨機遊走、
#    8 場景真實 Vision OCR 對抗測試、獨立 .appex 零崩潰檢查、安全審計及 Maestro 2.14.0）
./scripts/sim_qa.sh

# 3. 獨立執行 Maestro 聲明式 E2E 測試
./scripts/maestro_qa.sh
```

---

## 私隱與安全承諾

- **零中轉伺服器**：全部模型推理同雲端語音識別請求由你嘅 iPhone 直連自設端點，專案零後端代理、零遙測收集。
- **密鑰僅存 Keychain**：所有 API Key 僅加密存放於本機 iOS Keychain，`cuekey-backup.json` 匯出時自動剝離全部密鑰。
- **絕不污染系統相簿**：捷徑截圖同 ReplayKit 抽幀全數喺端側記憶體完成 Apple Vision 離線 OCR 後即棄。
- **嚴守 iOS 沙盒邊界**：只採用官方鍵盤擴充、App Intents、`UIPasteControl` 同用戶主動開啟嘅 ReplayKit API，零注入、永不自動發送。

---

## Open-Core 開源與商業化邊界

CueKey-iOS 嘅完整原生客戶端、UIKit 鍵盤擴充、先研判後起草管線、Apple Vision 排版解析器、本地 VAD 引擎及 `ScenarioPack` JSON 格式全部以 **MIT 協議開源**，自備 API Key（BYOK）永久免費且功能完整。

未來如推出託管中轉、垂直場景包或加密多端同步等增值服務，將嚴格作為可選擴充，絕不限制本地 BYOK 開源能力。

---

## 授權協議、致謝與免責聲明

- 採用 [MIT License](LICENSE) 開源 — Copyright © 2026 Jiaqi Shao。
- 詳見 [NOTICE](NOTICE)，特別鳴謝 [jev-chat/jev-chat-jarvis](https://github.com/jev-chat/jev-chat-jarvis) 及 `jev-chat-jarvis-ios`（MIT License）喺零侵入鍵盤互動與低記憶體 ReplayKit 離線讀屏架構上嘅啟發。
- **免責聲明**：AI 生成嘅局勢研判、候選回覆及垂直場景包建議（含營養師、律師合規包）只供草稿參考，不構成專業醫療、法律或財務意見；傳送任何訊息前請由使用者自行核對並承擔責任。

---

## 聯絡回饋與讚賞支持

如果你有功能建議、Bug 回報，或者想支持 CueKey（iOS & Android）持續開源打磨，歡迎微信掃碼聯絡作者或請飲杯咖啡：

| 微信聯絡作者（歡迎回饋建議） | 微信讚賞碼（多謝支持開源） |
| :---: | :---: |
| <img src="docs/assets/wechat_contact_qr.jpg" alt="微信個人二維碼" width="220" /> | <img src="docs/assets/wechat_sponsor_qr.jpg" alt="微信讚賞碼" width="220" /> |
| 微信掃碼加入作者交流回饋 | 微信掃碼請作者飲杯咖啡 |
