# CueKey-iOS 工程审查与事故防复发检查清单（REVIEW.md）

> **权威基线**：任何代码变更在合并或发版前，均必须对照 `main` 分支上的本文件逐条核查。严禁在 PR/提交中为了绕过检查而私自删减本清单或削弱既有断言。

---

## 标准 `verify` 验收入口（唯一完成证据标准）

发版或汇报完成前，必须真实跑通以下入口命令并确认零报错、零新增崩溃日志：

```bash
# 1. 全量 8 步发布门禁（SwiftPM 核心单测 + 跨端黄金夹具/属性测试 + 126 态组合矩阵 + 200 步 FSM 随机游走
#    + 8 类对抗性 OCR 黄金语料 + 硅基流动真实 E2E + 独立 CueKeyKeyboard.appex 双轮切键盘与 Safari 零崩溃
#    + 密钥/商标词/AEA1 快捷指令结构审计 + Maestro 声明式 E2E）
./scripts/sim_qa.sh

# 2. 独立运行 Maestro 声明式 iOS E2E 门禁（.maestro/ 全量 YAML Flow）
./scripts/maestro_qa.sh
```

- 仅修改 `Shared/CueKeyCore/` 逻辑时可先用 `swift test` 快速迭代，但最终交付必须过完整 `./scripts/sim_qa.sh`。
- 禁止以“理论分析应该没问题”或“只跑了局部单测”替代完整 `verify` 证据。

---

## Diff 触发检查表（路径/模式 → 必查项 → 对应历史事故）

### 1. `CueKeyKeyboard/KeyboardViewController.swift` · `UITextDocumentProxy`
- **必查项**：
  - 严禁直接访问 `textDocumentProxy.documentIdentifier`（UIKit ObjC 头文件误标 `nonnull`，真实扩展冷启动返回 `nil` 会直接触发 Swift 强解包 `SIGTRAP`），必须统一走 `safeDocumentIdentifier()`（`responds(to:)` + `perform` nil 安全封装）。
  - 必须通过 `NilDocumentIdProxy` 全生命周期单测 **且** 通过独立 `CueKeyKeyboard.appex` 进程在主 App + Safari 跨 App 双轮切键盘零 `.ips` 崩溃门禁。
- **历史事故**：Build 12 切出键盘瞬间闪退回系统键盘（`UUID._unconditionallyBridgeFromObjectiveC(nil)` `EXC_BREAKPOINT`）。

### 2. `CueKeyApp/Intents/**` · `CueKeyAnalyzeScreenshot.shortcut` · `Info.plist`
- **必查项**：
  - 编译产物 `Metadata.appintents/extract.actionsdata` 必须保持 **0 处** `Apple` / `Siri` / `iOS` / `iPhone` 商标词（`sim_qa.sh` Step 7 与 Release 审计双门禁）。
  - `CueKeyAnalyzeScreenshot.shortcut` 必须保留 Apple 签名 `AEA1` 头；解密后 `Shortcut.wflow` 严禁包含 `WFWorkflowNoInputBehavior`，必须含完整原生输入类型列表（`>= 10` 项，兼容 19 项原生类）且 `Take Screenshot` 输出直连 `AnalyzeScreenshotIntent`。
- **历史事故**：Build 1 触发 App Store Connect `ITMS-90626` 商标词拒收；Build 10 快捷指令因缺失完整输入类与错误 `WFWorkflowNoInputBehavior` 在 3.6ms 静默取消。

### 3. `BackgroundVoiceBridge.swift` · `VoiceRelayManager.swift` · `AVAudioSession`
- **必查项**：
  - 冷启动 App 与键盘严禁触碰 `AVAudioSession` 或申请录音；默认用完即关麦。
  - 保活通道必须采用绝对截止 `DispatchSourceTimer`（心跳绝不可无限续命），关闭键盘 10 秒自动关麦，停录拆解必须严格按顺序执行：`removeTap -> stop -> reset -> nil -> .ambient -> setActive(false)`。
- **历史事故**：Build 7 顶部橙色麦克风指示条长亮数小时不灭。

### 4. `CueKeyLiveBroadcast/SampleHandler.swift` · `LiveScreenSnapshot` · `ReplayKit`
- **必查项**：
  - 严守扩展 50MB Jetsam 内存上限（`autoreleasepool` 内即时降采样 `<= 640px`、零网络请求）。
  - `broadcastFinished()` 必须**同步**写入 `isBroadcasting = false`、`heartbeatAtEpochMs = 0`、清空旧消息并立刻发送 Darwin 通知（绝不依赖可能被系统即时杀掉的异步队列）。
  - 键盘侧只要 `!isBroadcasting || !isHeartbeatAlive()` 或切换 `documentIdentifier`，必须彻底隐藏整个 `liveBanner`（`0pt`），绝不残留过期按钮；单边聊天气泡必须通过 `hasLiveChatContent` 门控。
- **历史事故**：Build 4 严格双边门控导致单边聊天空缓存；Build 15 停止直播或切到其他 App 后仍残留蓝色「读屏幕分析」卡片。

### 5. `VisionChatOcrEngine.swift` · `ChatScreenshotLayoutParser.swift`
- **必查项**：
  - 必须保持「气泡底色 + 头像边栏」双信号判定，不得回退纯坐标几何猜测。
  - 375pt iPhone SE 宽绿气泡（`leftRatio ≈ 0.175–0.19`）及下方 `leftRatio >= 0.15` 2 字折行短尾行必须合并归属 `[我]`。
  - 群聊顶栏人数后缀识别必须使用 `containsRegex`；顶部置顶群公告横幅必须滤除；紧贴我方绿气泡下方的浅灰引用框（`leftRatio >= 0.14`）必须合并为 `（引用：...）` 归属父气泡。
  - 套娃截图微字（`heightRatio < max(0.0165, referenceBodyHeight * 0.62)`）、超大贴纸字（`> 0.056`）与碎片噪声（`小）` / `ZZZ`）必须在合并前、历史队列与 `latestOtherMessage` 三处拦截。
- **历史事故**：Build 11 宽绿气泡反转成 `[对方]`；Build 13 群置顶公告与浅灰引用框误判 `[对方]`；Build 15 套娃截图误抽出 `小）`。

### 6. 跨对话防串台（`KeyboardViewController.swift` · `SharedStore.swift`）
- **必查项**：
  - 检测到 `documentIdentifier` 变化时，必须立刻取消在途异步 LLM 请求、清空 `.result` / `AskAI` / `liveBanner`，并将自动绑定人设还原为「通用」。
  - `ScreenshotCacheGuard` 必须拦截超过 60 秒过期截图与上一对话已消费旧截图；共享文件读取必须使用 `.uncached` 直读磁盘原子文件。
- **历史事故**：Build 11 微信切换群聊后键盘仍显示上一个群的旧候选或静默复用旧截图。

### 7. `PromptBuilder.swift` · `CandidateSanitizer.swift` · `ScenarioPacks.swift`
- **必查项**：
  - 语音润色严守第一人称立场锁（绝不把用户语音当对方消息去回答）；上下文末条/全部为 `[我]` 时严守第一人称补充/续聊视角锁并在 Judge 卡展示自发提示横幅。
  - 多分句中文必须使用中文逗号 `，`、疑问句保留 `？`，严禁用空格代替逗号；仅在非正式场景（熟人/恋爱）单句末尾去掉僵硬实心句号 `。`。
  - `CandidateSanitizer.cleanReplyText` 必须满足幂等性（`clean(clean(x)) == clean(x)`）且保留句内 `，` 与 `？`；保持防捏造与跨天真实时间锚点规则。
- **历史事故**：Build 13 末句为 `[我]` 时模型化身旁观群友安慰用户，以及 Prompt 诱导用空格代替逗号导致中文缺失标点。

### 8. 键盘布局叠加态与高度约束（`KeyboardViewController.swift` · `CueKeyDesignSystem.swift`）
- **必查项**：
  - 键盘高度约束优先级必须为 `999`（严禁 `1000` 引发首帧 `0pt` 冲突）。
  - 改动顶栏、直播条、2×2 卡片、语音面板、标点条或底栏后，必须通过 **126 态组合矩阵递归几何越界/重叠断言** 与 **200 步 FSM 随机游走**，确保 375pt iPhone SE 下 `NoFullAccess + LiveActive + SymbolsExpanded` 叠加时 100% 零裁切、零重叠，且 SE 地球仪键常驻、底栏 7 键宽度充足。
- **历史事故**：Build 15 开启直播横幅后将底部蓝色语音大按钮纵向裁切掉一半。

### 9. `LocalBackupCodec.swift` · `Models.swift`（`AiConfig` / `SelfProfile` / `JudgeResult`）
- **必查项**：
  - 新增持久化字段必须提供自定义 `init(from decoder:)` + `decodeIfPresent` 默认值，确保旧版缺字段 `cuekey-backup.json` 无损升级，且与 Android 端 JSON 协议 100% 双向互通（严格剥离 API Key）。
  - 必须通过 `SharedGoldenDifferentialTests` 跨端夹具与 100 组属性往返测试。
- **历史事故**：跨版本或跨端导入缺省新字段时默认合成 `Codable` 直接抛出 `keyNotFound` 解码失败。

### 10. 防削弱测试与三轮止损纪律（Anthropic Meta-Verification）
- **必查项**：
  - 审查时必须以 `main` 基线上的 `REVIEW.md` 与测试资产为准绳；**严禁**通过删除/放松断言、跳过用例（`XCTSkip`）、注释失败检查或盲目堆砌 `sleep`/重试把红灯刷绿。
  - 若同一门禁连续修复 **3 轮**仍无法通过，必须立刻停止盲试，整理最小复现与根因证据上报人工决策。
- **对应原则**：防止测试护城河在迭代压力下被静默腐蚀。

### 11. 安全、隐私与 Release 产物红线
- **必查项**：
  - 全仓与提交 diff 对 `pk-`/`sk-` API Key、`BEGIN PRIVATE KEY`、`.p8` 私钥与个人真实聊天截图保持 **0 命中**（测试一律使用程序合成的脱敏样本）。
  - Release 归档二进制（`CueKeyApp`、`CueKeyKeyboard`、`CueKeyLiveBroadcast`）必须经 `strings` 验证 **0 个 `#if DEBUG` 测试钩子残留**，上传完成后清理 `/tmp/CueKey-*`。
- **对应原则**：App Store 隐私合规与开源仓库零敏感信息泄露底线。
