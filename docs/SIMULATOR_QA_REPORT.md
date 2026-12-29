# CueKey-iOS Simulator 全面自动化与视觉回归测试报告（v1.1.12 / Build 16）

- **测试日期**：2026-12-30
- **测试环境**：arm64 MacBook · Xcode 27.3 · iOS 27.3 Simulator SDK · Runtime `iOS 26.5 (23F77)` · Maestro `2.14.0`（OpenJDK 25 LTS）
- **实测机型**：
  1. **iPhone SE (3rd generation)**（`375×667`，佳琪真机同尺寸，Home 键机型 `needsInputModeSwitchKey = true`）
  2. **iPhone 17 Pro**（`402×874`，灵动岛全面屏机型 `needsInputModeSwitchKey = false`）
- **一键复现 8 步门禁脚本**：[`scripts/sim_qa.sh`](../scripts/sim_qa.sh)（独立 Maestro 入口：[`scripts/maestro_qa.sh`](../scripts/maestro_qa.sh)）

---

## 1. 业界标准 4 层防漏测门禁 + Maestro 声明式 E2E 总览

| 层级 | 套件 / 门禁 | 覆盖规模 | 结果 | 说明 |
| --- | --- | --- | --- | --- |
| Core 逻辑单测 | `swift test` + Simulator `CueKeyCoreTests` | **28 / 28 PASS** | **PASS** | 备份互通、6 场景包、去 AI 味、跨天日期锚点、20ms VAD、防串台缓存守卫、群聊置顶公告与引用框、QuickSymbolCatalog（15 符号 + 16 数字 + 撤销保护）、套娃截图微字与噪声碎片过滤 |
| **第 1 层：状态组合矩阵 + 递归几何不变量** | `testLayer1CombinatorialStateMatrixNoClippingOrOverlap` | **126 叠加组合** | **PASS** | 遍历 `[iPhone SE 375pt Light / Dark, iPhone 17 Pro 402pt Light] × [FullAccess, NoFullAccess] × [LiveOff, LiveActive, LiveStoppedStale] × [SymbolsCollapsed, SymbolsExpanded, NumericExpanded] × [Idle, Loading, Result, AskAI, PasswordShield]`，递归断言零裁切、零越界、零兄弟控件重叠、零 Label 重叠、底栏 7/6 键零挤压 |
| **第 2 层：确定性 FSM 随机游走** | `testLayer2Deterministic200StepFsmRandomWalk` | **200 步混乱事件流（`seed = 20261230`）** | **PASS** | 随机交错 `documentIdentifier` 切换（含 ObjC `nil`）、开/推帧/停播/心跳超时、噪声碎片、标点/数字切换、Result/Loading/AskAI/Toast/密码保护/新截屏；每步强制校验 4 条核心不变量与零裁切断言 |
| **第 3 层：对抗性 OCR 黄金样本集** | `testLayer3AdversarialOcrGoldenCorpus8Scenarios` | **8 类真实脏图（真 `Vision.framework`）** | **PASS** | 1) 套娃截图气泡+「晚安/ZZZ」表情包+「小）」碎片（零泄漏）；2) 宽绿气泡+2字折行尾行（浅/深）；3) 群置顶公告+绿气泡+浅灰引用框；4) 仅我方消息；5) 单边文字+图片混合；6) iOS 系统设置非聊天页拒识；7) 中英混排含数字标点；8) 多时间戳跨天对话 |
| **第 4 层：真实独立 `.appex` 扩展进程门禁** | `CueKeyShortcutsUITests.testRealKeyboardExtensionProcessLaunchAndSwitch` | **CueKeyApp + Safari 双轮切键盘** | **PASS** | 真实拉起独立 `CueKeyKeyboard.appex` 进程，2 轮地球仪切换 + 跨 App 进入 Safari 地址栏验证，`DiagnosticReports` 零新增 `CueKeyKeyboard*.ips` 崩溃日志 |
| **真实硅基流动全链路 E2E** | `testSimulatorLiveSiliconFlowEndToEndPipeline` + 自发末句 & 语音标点实测 | **真云端接口全绿** | **PASS** | 连通性校验 + 16kHz 语音 VAD & SenseVoice ASR + 截图 OCR→Judge→Draft + 末句为 `[我]` 严格第一人称不串旁观者 + 多分句语音润色自然中文逗号/问号标点 + Ask AI 多轮问答 |
| **Maestro 声明式 E2E 门禁（Step 8）** | `.maestro/`（3 条 YAML Flow） | **3 / 3 PASS（54s）** | **PASS** | `01_home_and_tabs.yaml`（4 Tab 遍历）、`02_models_and_voice_settings.yaml`（免跳转保活 + 30s/60s/3m 切换 + 保存弹窗）、`03_sandbox_and_keyboard_smoke.yaml`（沙盒输入 + 键盘聚焦与收起） |
| **合规、签名与零密钥审计** | Step 7 + Release Archive 审计 | **0 泄露 / 0 违规** | **PASS** | 零私钥/API Key 泄露、零 `#if DEBUG` 钩子残留在 Release 二进制、`extract.actionsdata` 零 `Apple`/`Siri`/`iOS`/`iPhone` 商标词、`CueKeyAnalyzeScreenshot.shortcut` AEA1 签名结构完整、三目标 App Group 权限齐备 |

---

## 2. 本轮（v1.1.12 / Build 16）根治的 3 个真机 Bug

1. **停播或切 App 后残留蓝色「读屏幕分析」卡片**
   - **根因**：`KeyboardViewController` 原判定条件 `snapshot.isHeartbeatAlive() || !snapshot.recentOtherMessages.isEmpty` 在停播后仍强行渲染残留卡片，且 `SampleHandler.broadcastFinished()` 异步写入可能在扩展被系统回收前丢失通知。
   - **修复**：`SampleHandler.broadcastFinished()` 改为同步写入 `isBroadcasting = false` / `heartbeatAtEpochMs = 0` 并清空旧缓存 + 立刻发送 Darwin 通知；键盘仅在 `isBroadcasting && isHeartbeatAlive()` 且未切换 `documentIdentifier` 时展示横幅，停播或切对话框后秒级彻底隐藏（高度 `0pt`）。
2. **直播横幅展开时把底部语音大按钮纵向裁切一半**
   - **根因**：iPhone SE 3（`375×667`）上原直播横幅（~68pt）叠加 2×2 卡片、语音面板与底栏超出基础键盘高度约束。
   - **修复**：将 `makeLiveScreenCard` 收紧至 `<= 52pt`，并在横幅/标点条叠加时动态紧凑化 2×2 卡片与间距、同步抬高 priority-999 高度约束；经 126 态组合矩阵递归几何断言与截图确认，即使 `NoFullAccess + LiveActive + SymbolsExpanded` 四重叠加在 SE 3 上依然 100% 完整可见、零裁切。
3. **套娃截图图片气泡与表情包微字（`小）` / `ZZZ`）污染读屏横幅**
   - **根因**：图片气泡内大量极小字号行拉低了中位行高基准，且孤立微字碎片（如 `小）`）和表情包浮字（`ZZZ` / 超大艺术字 `晚安`）在合并前未被过滤。
   - **修复**：在 `ChatScreenshotLayoutParser` 升级正文基准行高计算（锚定 `[0.018, 0.055]`）、收紧微字阈值 `max(0.0165, referenceBodyHeight * 0.62)` 并直接丢弃孤立微字与 `> 0.056` 超大贴纸字，新增 `isOcrNoiseFragment` 在合并前、`mergeRecentOtherMessages` 与 `LiveScreenSnapshot.latestOtherMessage` 三处兜底拦截 `小）`/`ZZZ` 等噪声碎片。

---

## 3. 关键视觉与运行证据清单

- **组合矩阵截图（375pt iPhone SE 3 浅/深）**：
  - `matrix_01_se375_live_active_symbols_light.png`（直播条 + 2×2 + 语音大按钮 + `@符` 标点条 + 7 键底栏零裁切）
  - `matrix_02_se375_live_active_no_access_symbols_light.png`（无完全访问 + 直播条 + `@符` 四重叠加零裁切）
  - `matrix_03_se375_live_stopped_stale_hidden_light.png`（停播后蓝色直播卡片彻底消失）
  - `matrix_04_se375_live_active_numeric_dark.png`（深色模式直播条 + `123` 数字条零裁切）
- **对抗性 OCR 黄金样本**：`corpus_01_screenshot_in_screenshot.png`、`ocr_wechat_375pt_{light,dark}.png`、`ocr_wechat_group_self_only_quote.png`
- **独立 `.appex` 真扩展运行截图**：`appex_real_keyboard_live.png`、`appex_real_keyboard_safari.png`、`appex_switch_{out,back}_cycle_{1,2}.png`
- **Maestro 声明式 E2E 截图**：`maestro_01_home.png` ～ `maestro_06_sandbox_input.png`
