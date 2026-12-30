# CueKey-iOS Simulator 全面自动化与视觉回归测试报告（v1.1.13 / Build 17）

- **测试日期**：2026-12-30
- **测试环境**：arm64 MacBook · Xcode 27.3 · iOS 27.3 Simulator SDK · Runtime `iOS 26.5 (23F77)` · Maestro `2.14.0`（OpenJDK 25 LTS）
- **实测三机型（双真机同款模拟器全量跑通）**：
  1. **iPhone SE (3rd generation)**（`375×667 @2x`，Home 键机型 `needsInputModeSwitchKey = true`）
  2. **iPhone 17 Pro**（`402×874 @3x`，灵动岛全面屏机型 `needsInputModeSwitchKey = false`）
  3. **iPhone 16 Pro Max**（`440×956 @3x`，6.9 英寸大屏灵动岛全面屏 `needsInputModeSwitchKey = false`，实机同款 Simulator `CueKey-iPhone-16-Pro-Max`）
- **一键复现 8 步门禁脚本**：[`scripts/sim_qa.sh`](../scripts/sim_qa.sh)（独立 Maestro 入口：[`scripts/maestro_qa.sh`](../scripts/maestro_qa.sh)）

---

## 1. 全量 4 层防漏测门禁 + 跨端黄金夹具 + Maestro E2E 总览

| 层级 | 套件 / 门禁 | 覆盖规模 | 结果 | 说明 |
| --- | --- | --- | --- | --- |
| Core 逻辑 & 跨端差异 + 属性测试 | `swift test` + Simulator `CueKeyCoreTests`（SE 3 + 16 Pro Max） | **33 / 33 PASS** | **PASS** | 28 项核心单测 + 5 项跨端黄金差异与属性测试（`shared_golden_corpus.json` 6 OCR + 5 清洗 + 2 备份兼容 + `LocalBackupCodec` 100 组随机往返 + `CandidateSanitizer` 100 组脏串幂等不变量） |
| **第 1 层：多机型状态组合矩阵** | `testLayer1CombinatorialStateMatrixNoClippingOrOverlap` | **210 叠加组合** | **PASS** | 遍历 `[SE 375 Light, SE 375 Dark, 17 Pro 402 Light, 16 Pro Max 440 Light, 16 Pro Max 440 Dark] × [FullAccess, NoFullAccess] × [LiveOff, LiveActive, LiveStoppedStale] × [SymbolsCollapsed, SymbolsExpanded, NumericExpanded] × [Idle, Loading, Result, AskAI, PasswordShield]`，递归断言零裁切、零越界、零兄弟控件重叠、零 Label 重叠 |
| **第 2 层：确定性 FSM 随机游走** | `testLayer2Deterministic200StepFsmRandomWalk` | **200 步混乱事件流（`seed = 20261230`）** | **PASS** | 随机交错 `documentIdentifier` 切换（含 ObjC `nil`）、开/推帧/停播/心跳超时、噪声碎片、标点/数字切换、Result/Loading/AskAI/Toast/密码保护/新截屏；每步强制校验 4 条核心不变量与零裁切断言 |
| **第 3 层：对抗性 OCR 黄金样本集 + 440×956 大屏 OCR** | `testLayer3AdversarialOcrGoldenCorpus8Scenarios` + `testProMax440x956OcrScaleAvatarRailAndVoiceHeroVisuals` | **8 类 375pt 脏图 + 440×956 `@3x` 全场景** | **PASS** | 真 `Vision.framework` 实测：440×956 `@3x`（`1320×2868`）下窄头像边栏（`[0.027, 0.118]` / `[0.882, 0.973]`）浅/深/灰度三态说话人零误判、2 字短尾行合并、群置顶公告+浅灰引用框归属 `[我]`、套娃截图微字与 `小）`/`ZZZ` 零泄漏 |
| **第 4 层：独立 `.appex` 真扩展双机型生存门禁** | `CueKeyShortcutsUITests.testRealKeyboardExtensionProcessLaunchAndSwitch` | **iPhone SE 3 + iPhone 16 Pro Max 双机型（含 Safari + `@符` 展开输入）** | **PASS** | 真实拉起独立 `CueKeyKeyboard.appex`，在主 App 沙盒点击 `@符` 展开标点条并上屏 `@`，2 轮地球仪切出/切回 + 跨 App 进入 Safari 地址栏验证，`DiagnosticReports` 零新增 `CueKeyKeyboard*.ips` 崩溃日志 |
| **真实硅基流动全链路 E2E** | `testSimulatorLiveSiliconFlowEndToEndPipeline` + 自发末句 & 语音标点实测 | **真云端接口全绿** | **PASS** | 连通性校验 + 16kHz 语音 VAD & SenseVoice ASR + 截图 OCR→Judge→Draft + 末句为 `[我]` 第一人称锁 + 多分句中文逗号/问号标点 + Ask AI 多轮问答 |
| **Maestro 2.14.0 声明式 E2E（Step 8）** | `.maestro/`（3 条 YAML Flow） | **SE 3（3/3）+ 16 Pro Max（3/3）双机型 PASS** | **PASS** | `01_home_and_tabs.yaml`、`02_models_and_voice_settings.yaml`、`03_sandbox_and_keyboard_smoke.yaml`（兼容 CueKeyKeyboard 与系统键盘收起） |
| **合规、签名与零密钥审计** | Step 7 + Release Archive 审计 | **0 泄露 / 0 违规** | **PASS** | 零 API Key/私钥泄露、Release 二进制零 `#if DEBUG` 钩子、`extract.actionsdata` 零商标词、`CueKeyAnalyzeScreenshot.shortcut` AEA1 签名完整、三目标 App Group 权限齐备 |

---

## 2. 本轮 iPhone 16 Pro Max（440×956pt `@3x`）实测发现并根治的专属问题（v1.1.13 / Build 17）

1. **大屏 6.9 英寸待机态底部出现 ~135pt 空白死区（`KeyboardViewController.swift`）**
   - **现象**：在 iPhone 16 Pro Max（`956pt` 高）真扩展实测中，原 `46%` 屏幕高度公式算出 `440pt`（再叠加系统底部 `74pt` 地球仪栏总高 `514pt`，超过半屏），导致待机态语音大按钮下方出现约 `135pt` 尴尬空白区。
   - **修复**：在 `updateKeyboardHeightConstraint()` 中区分可滚动富内容态（`Result` / `AskAI`，保留高达 `440pt` 以便同时完整浏览 2 张候选卡）与 `Idle` / `Loading` / `PasswordShield` 态（按自然内容高度温和封顶至 `300~356pt`，随用户高度滑块微调，并在展开 `@符` / `liveBanner` / `NoFullAccess` 时精准叠加高度），彻底消除大屏待机空洞，同时 SE 3 体验 100% 保持不变。
2. **附带收敛修复：`CandidateSanitizer.cleanReplyText` 幂等性（`CandidateSanitizer.swift`）**
   - 100 组属性测试发现外层引号+非正式句尾句号（如 `"今天有点忙，晚点聊"。`）单次清洗会残留外层引号，已改为有界收敛循环（最多 3 轮），严格满足 `clean(clean(x)) == clean(x)`。
3. **Maestro Flow 3 兼容自定义键盘激活态（`.maestro/03_sandbox_and_keyboard_smoke.yaml`）**
   - 当 Simulator 当前激活的是 `CueKeyKeyboard` 而非系统 QWERTY 时，优先可选点按顶栏 `收起键盘` 再执行 `hideKeyboard`，确保在 SE 3 与 16 Pro Max 上均 3/3 稳定通过。

---

## 3. 视觉验收截图核查清单（SE 3 + 16 Pro Max 全量肉眼确认）

- **iPhone 16 Pro Max（440×956 `@3x`）**：
  - 键盘矩阵：`promax440_01_idle_light.png`、`promax440_02_idle_dark.png`、`promax440_03_live_symbols_light.png`、`promax440_04_live_numeric_dark.png`、`promax440_05_result_light.png`、`promax440_06..08_voice_{holding,cancel,processing}_light.png`
  - 独立 `.appex` 真系统渲染：`appex_real_keyboard_live.png`、`appex_real_keyboard_symbols_expanded.png`、`appex_real_keyboard_safari.png`（确认隐藏内部地球键后 6 键底栏均衡无变形、与 Pro Max 系统底栏无缝衔接、Safari 动态蓝键自动变为「前往」）
  - 主 App 4 Tab：`pm_app_tab0..3_{light,dark}.png`
  - 440×956 `@3x` OCR 样本：`ocr_promax440_light.png`、`ocr_promax440_group_quote.png`、`ocr_promax440_microtext.png`
- **iPhone SE 3（375×667 `@2x`）**：全量 8 步 `scripts/sim_qa.sh` 截图（含 `matrix_01..04`、`corpus_01`、`appex_real_keyboard_{live,safari}`、4 Tab 浅/深/繁/英）全部复跑通过。
