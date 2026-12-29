# CueKey-iOS Simulator 全面自动化与视觉回归测试报告（v1.1.5 / Build 9）

- **测试日期**：2026-12-29
- **测试环境**：arm64 MacBook · Xcode 27.3 · iOS 27.3 Simulator SDK · Runtime `iOS 26.5 (23F77)`
- **实测机型**：
  1. **iPhone SE (3rd generation)**（`375×667`，佳琪真机同尺寸，Home 键机型 `needsInputModeSwitchKey = true`）
  2. **iPhone 17 Pro**（`402×874`，灵动岛全面屏机型 `needsInputModeSwitchKey = false`）
- **一键复现门禁脚本**：[`scripts/sim_qa.sh`](../scripts/sim_qa.sh)
- **测试套件**：`CueKeyCoreTests`（21 用例，macOS SwiftPM + iOS Simulator 双跑）+ `CueKeySimulatorTests`（6 套端到端/渲染/实时接口测试，Hosted inside `CueKeyApp`）

---

## 1. 测试通过汇总

| 层级 | 套件 / 范围 | 结果 | 说明 |
| --- | --- | --- | --- |
| macOS Core | `swift test` (`CueKeyCoreTests`) | **21 / 21 PASS** | JSON 备份互通、6 场景包、去 AI 味清洗、跨天日期锚点、布局解析、20ms VAD、30 秒绝对截止状态机 |
| iOS Simulator Core | `xcodebuild test` (`CueKeyCoreTests` on iPhone SE 3) | **21 / 21 PASS** | 在真实 iOS 26.5 Runtime 下全绿 |
| iOS Simulator UI & E2E | `CueKeySimulatorTests` on iPhone SE 3 | **6 / 6 PASS** | 8 种键盘状态（浅色+深色 375pt）+ 全面屏 402pt + App Group/Darwin + Vision OCR PNG/HEIC + 零占麦语音 + **真实硅基流动全链路 E2E** |
| iOS Simulator Dynamic Island | `CueKeySimulatorTests` on iPhone 17 Pro | **PASS** | 全面屏自动隐藏地球键、Vision OCR + 零占麦语音状态机全绿 |
| 真实硅基流动接口联调 | `testSimulatorLiveSiliconFlowEndToEndPipeline` | **PASS** | 连通性校验 + 合成中文 16kHz 语音 20ms VAD + SenseVoice 云端 ASR + 截图 OCR→Judge→Draft（去 AI 味、零重叠、点击仅上屏目标语）+ 第一人称语音润色 + Ask AI 多轮问答 |
| 安全与合规门禁 | 密钥审计 + `extract.actionsdata` 商标词审计 | **0 泄露 / 0 违规** | `git grep` 对私钥头、API Key 前缀与 `.p8` 文件零命中；AppIntents 元数据零 `Apple`/`Siri`/`iOS`/`iPhone` 字样 |

---

## 2. 本轮模拟器实测当场发现并修复的 4 个真实 UI Bug

1. **深色模式 `UISegmentedControl` 未选中文字对比度过低**（`KeyboardViewController.swift`）
   - **现象**：iOS 26 深色模式下，顶栏 `回消息 | 问 AI` 与语音区 `直出 | 润色` 未选中项呈深灰/黑字压在暗色背景上难以辨认。
   - **修复**：新增 `styleSegmentedControl(_:)` 显式设置浅/深色 `primaryText`、`.white` 选中文字与主题 `accent` 高亮底色，深浅色均清晰锐利。
2. **悬浮 Toast 在切换状态或进入密码保护态时残留遮挡**（`KeyboardViewController.swift`）
   - **现象**：待机态弹出的 Toast 在用户切到密码框、Loading、Result 或 Ask AI 时未立刻收起，遮挡了研判卡与密码保护图标。
   - **修复**：在进入密码保护态（Guideline 4.4.1）、Loading、Result、切 Tab 与清空面板时自动调用 `hideToast(animated: false)` 立即清除动画与视图。
3. **「模型与语音」页蓝底「试录润色」按钮 `sparkles` 图标同色不可见**（`ModelsVoiceTabView.swift`）
   - **现象**：SwiftUI `Form` 内 `.borderedProminent` 按钮使用 `Label(..., systemImage: "sparkles")` 时图标被染成蓝色与按钮底色融为一体。
   - **修复**：改为显式 `HStack { Image; Text }.foregroundStyle(.white)`，浅色与深色模式均 100% 清晰对齐。
4. **iPhone SE 未开启「允许完全访问」时顶部横幅挤压语音区底部**（`KeyboardViewController.swift`）
   - **现象**：375×667 小屏下两行提示横幅把底部语音区挤出 2–4pt。
   - **修复**：精简横幅为单行并针对小屏+无完全访问态微调卡片高度，使 2×2 卡片 + 语音面板 + 底栏 100% 无裁切同屏呈现。

---

## 3. 截图验收清单（全部已逐张肉眼确认无重叠/无裁切/无密钥泄露）

输出目录：`/tmp/cuekey-sim-qa/`（共 35 张 PNG）

- **主 App 4 Tab（浅色 + 深色 + 繁中/英文 + 系统键盘注册态）**：
  - `app_tab0_home_{light,dark,zhHK,keyboard_enabled}.png`
  - `app_tab1_profiles_{light,dark}.png`
  - `app_tab2_models_voice_{light,dark,en}.png` & `app_tab2_models_voice_bottom_{light,dark}.png`（实测「连聊免跳转保活」默认关闭、个人常用词框、试录直出/试录润色双按钮图标对齐）
  - `app_tab3_system_{light,dark,en}.png`
- **CueKeyKeyboard 全 8 态（375pt iPhone SE 浅色 & 深色 + 402pt 全面屏 + 真实硅基流动结果）**：
  - `keyboard_01_idle_{light,dark}.png`（验证「日常朋友 · 通用」无重复、默认「用完即刻释放麦克风 · 零后台占麦」、底栏地球键+蓝色发送键）
  - `keyboard_02_toast_error_{light,dark}.png` & `keyboard_02b_toast_notice_{light,dark}.png`（100% 不透明红底/深灰底白字、不顶移下方 2×2 卡片）
  - `keyboard_03_loading_{light,dark}.png`
  - `keyboard_04_result_{light,dark}.png`（风控竖条、跨语言原意、风格条+换一批、多行候选+回译+微调按钮零重叠、点击仅上屏英文目标语）
  - `keyboard_05_ask_ai_{light,dark}.png`
  - `keyboard_06_password_guard_{light,dark}.png`（Guideline 4.4.1 密码框屏蔽）
  - `keyboard_07_no_full_access_{light,dark}.png`（优雅降级无裁切）
  - `keyboard_08_return_default_{light,dark}.png`（动态 `.send`/`.search`/`.go`/`.default` 校验）
  - `keyboard_09_fullscreen_402pt_light.png`（灵动岛机型自动隐藏地球键）
  - `keyboard_10_live_siliconflow_result_light.png` & `keyboard_11_live_siliconflow_ask_ai_light.png`（真实硅基流动接口实时渲染验收）

---

## 4. 模拟器覆盖边界说明（仍需真机最后抽检项）

以下系统硬件/跨 App 行为无法在 iOS Simulator 100% 复现，发版前建议在真机快速抽检一次：
1. **iOS 顶部橙色麦克风硬件指示条**：Simulator 无法模拟真实麦克风硬件状态栏，需真机验证默认模式停录后 1 秒内橙条消失、开启 30 秒保活到期/收起键盘 10 秒后橙条消失；
2. **微信/第三方 App 跨进程 ReplayKit Broadcast 与背面轻点快捷指令**：Simulator 不含真实微信客户端及物理加速度计背面轻点，单测与 Simulator 仅覆盖 `VisionChatOcrEngine` + `AnalyzeScreenshotIntent` + `hasLiveChatContent` 解析链路；
3. **`UIPasteControl` 系统安全粘贴槽渲染**：iOS 隐私机制在离屏快照中隐藏跨进程安全槽，真机上可直观验证零弹窗粘贴按钮外观。
