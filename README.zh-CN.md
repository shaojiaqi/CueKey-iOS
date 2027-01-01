<div align="center">

# CueKey-iOS · 分寸键盘

**先研判局势，再给出恰到好处的回复 —— 原生 SwiftUI + UIKit iOS AI 键盘，内置 Apple Vision 端侧离线 OCR、快捷指令轻点背面静默读屏、按住说话语音润色与 BYOK 自备密钥隐私保护。**

[![TestFlight 公测](https://img.shields.io/badge/TestFlight-%E5%85%AC%E6%B5%8B%E4%B8%8A%E9%99%90%20200%20%E4%BA%BA-0a84ff?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AKhtmvSK)
[![Release](https://img.shields.io/github/v/release/shaojiaqi/CueKey-iOS?style=flat-square&color=4f6f44)](https://github.com/shaojiaqi/CueKey-iOS/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-iOS%2017.0%2B%20(SwiftUI%20%2B%20UIKit)-0a84ff?style=flat-square&logo=apple&logoColor=white)](#快速开始与安装方式)
[![QA Gate](https://img.shields.io/badge/QA%20Gate-44%20Core%20%2B%20210%20UI%20States%20%2B%2015%20OCR%20%2B%20CI%20%2B%20Maestro-brightgreen?style=flat-square)](#工程质量护城河)
[![Android 版](https://img.shields.io/badge/Android%20%E7%89%88-shaojiaqi%2FCueKey-3ddc84?style=flat-square&logo=android&logoColor=white)](https://github.com/shaojiaqi/CueKey)

[English](README.md) | **简体中文** | [繁體中文（香港）](README.zh-TW.md)

**[🚀 加入 TestFlight 公开测试（公测上限 200 人）](https://testflight.apple.com/join/AKhtmvSK)** · [5 分钟上手指南（iOS）](https://jiaqi.chat/cuekey/guide/#ios) · [产品介绍页](https://jiaqi.chat/cuekey/) · [中文技术手册](https://confluence.jiaqi.chat/pages/viewpage.action?pageId=161153045)

[Release 下载 (v1.3.1)](https://github.com/shaojiaqi/CueKey-iOS/releases/latest) · [Android 同源版](https://github.com/shaojiaqi/CueKey) · [核心能力](#核心能力) · [实测截图](#模拟器实测截图) · [系统架构](#系统架构) · [快速开始与安装](#快速开始与安装方式) · [隐私承诺](#隐私与安全承诺)

</div>

---

## CueKey-iOS 是什么，又不是什么

**它是什么：** CueKey-iOS 是一个标准的 iOS 第三方键盘扩展（`UIInputViewController`），专注在聊天回复前 **先看懂局势、判断分寸风险，再生成自然克制的短句候选**。可在微信、WhatsApp、iMessage、Telegram、飞书或任意 iOS 输入框中通过标准 `textDocumentProxy.insertText()` 上屏，零第三方 App 注入，且永不自动发送。

**它不是什么：** CueKey **不是** 用来替代系统 26 键全键盘手打长文的常规输入法，而是专注语境研判、跨语言第一人称语音润色、`@符`/数字快捷微调与随处「问 AI」的副驾键盘。需要连续手动打字时，轻点左下角地球键即可一键切回系统键盘。

> **低内存与合规架构：** `CueKeyKeyboard.appex` 采用 **纯 UIKit** 编写，且将 Apple Vision OCR 物理拆包为独立 `CueKeyVision` 模块，实测独立键盘进程物理内存稳定在 **~33 MB**（远低于 iOS `<50–60 MB` Jetsam 红线）；主 App 采用 4 Tab SwiftUI 卡片设计；核心研判算法位于 `CueKeyCore`。

---

## v1.3.1（Build 20）更新亮点

- **彻底修复捷径已读屏但键盘报无缓存的 5 处跨进程根因（`CUEKEY-7`）**：统一修复 3 个 Target 的 `Info.plist` Keychain Access Group 前缀校验、新增 App Group 原子文件 / UserDefaults / Keychain 三通道桥接与脑裂恢复、支持 App Group 容器延迟挂载动态重探、未开启完全访问时给出明确引导而非误报无缓存，并同步优化首屏 3 键文案。
- **保存 API Key 自动收起键盘与浅色模式空白行修复（`CUEKEY-6`）**：在主 App 保存 API Key、模型配置或档案后自动收起系统键盘，同时根治浅色模式下 API Key 输入行显示为空白的问题。
- **独立盲审 4 项边界加固**：消除保存/显隐切换时的焦点竞态、引入清除墓碑（tombstone）防止脑裂与延迟挂载后旧缓存复活、限制 Keychain 镜像载荷体积上限，并加固停止直播后的快照防复活保护。
- **延续 v1.3.0 基础能力**：保持首屏 3 实体键瘦身、可折叠二级工具栏抽屉与 GitHub Actions `ios-ci` 自动化门禁（现已扩展至 44 项核心与属性测试）。

---

## 核心能力

### 1. 先研判、后起草与跨语言安全上屏
- **双阶段研判管线（Judge → Draft）**：生成回复前先输出意图、潜台词、`0–9` 分寸风险分、雷区与节奏建议；内置 5 分钟 TTL 缓存（按日期与时段隔离），以及主/备模型遇 HTTP `429` / `5xx` / 超时的自动容灾切换。
- **BYOK 自备密钥 + 可选 Track B**：内置硅基流动一键推荐预设（`DeepSeek-V4.1-Flash`、`Qwen3-30B-A3B-Instruct`、`Qwen3-VL-30B-A3B-Instruct`、`SenseVoiceSmall`），兼容任意 OpenAI `/v1/chat/completions` 接口；支持可选 Track B（Jev `/v1/systemone`）概率研判并在异常时自动回退 Track A。
- **6 套内置场景包 + JSON 导入导出**：开箱即用 `日常朋友·通用`、`恋爱社交`、`职场沟通`、`营养师咨询`、`律师合规`、`AI 提问助手`，单包 JSON 协议与 Android 版 `schemaVersion = 1` 完全一致。
- **防捏造、跨天时间锚点与末条我方第一人称视角锁**：
  - 「我的档案（`SelfProfile`）」支持配置常用称呼 `displayName` 与个人事实边界，防止模型胡编没发生过的行程或经历；
  - 自动注入设备当前日期与时段作为时间锚点，正确换算聊天记录中的「昨晚」「明天」等跨天时间词；
  - 识别聊天最后一条气泡是否由自己发出（`isLastMessageFromSelf`），自动切为第一人称顺延补话视角，避免把自己的话当成对方说的来回复。
- **7 条去 AI 味规则与自然标点**：零复述原话、单拍口语短句、多小句按中文习惯使用 `，` / `？` 而非空格断句、非正式场景自动去句尾书面句号 `。`，恋爱场景默认提供 3 槽位异构候选。
- **发前分寸脉搏（`<0.1ms` 端侧实时雷达）**：输入草稿时通过 `textDidChange` 零延迟、零网络识别中/港/美敏感号码、冲动追问、职场过度承诺与深夜长文，原位温和提醒，发前踩一脚刹车。
- **建议留白一键收起键盘 + 首屏自动建档记忆**：日常/职场客套收尾时提供「建议留白 · 收起键盘」克制离场胶囊；OCR 捕捉到对方新偏好时在研判卡正下方首屏呈现 1 行「建档记住」胶囊，一点自动建档持久化。
- **8 语种 OCR + 跨语言核对与安全上屏**：Apple Vision 离线 OCR 支持 8 语种（简/繁/英/日/韩/法/西/德）自动语种检测；局势研判与浅灰母语回译始终以你选择的界面母语显示，**点击候选卡片严格只插入目标语正文，绝不误发回译**。

### 2. 双通道隐私读屏与 Apple Vision 离线 OCR
- **快捷指令 + 轻点背面 / 操作按钮（推荐）**：内置经 Apple 签名的 `.shortcut` 文件（`CueKeyAnalyzeScreenshot.shortcut`）支持一键导入，通过 `AnalyzeScreenshotIntent` 在内存内直接完成 **Apple Vision 离线 OCR**，**不向系统相册写入任何照片**。
- **双信号气泡归属 + 抗干扰排版解析**：结合气泡底色采样（微信浅/深绿、蓝色及浅/深灰）与左右头像边栏采样双信号判断说话人；自动过滤微信左上角未读角标（如 `268`）、群聊置顶公告栏、紧贴气泡的浅灰引用框（折叠归并至父气泡）、截图套截图微字、巨型表情包大字与 OCR 碎块噪点，同时提取顶栏联系人自动匹配档案并保留居中时间戳。
- **可选 ReplayKit 直播读屏（`CueKeyLiveBroadcast`）**：每 2 秒在 `autoreleasepool` 内抽 1 帧灰度图跑端侧离线 OCR，**扩展进程内零网络请求**，保留最近 6 条去重消息；停止录屏时同步清空状态并立刻收起键盘直播横幅。
- **iOS 16+ `UIPasteControl` 免弹窗剪贴板**：原生粘贴控件直接读取已复制聊天记录，告别反复弹出的系统粘贴授权提示框。

### 3. 按住说话语音输入与本地 20ms VAD
- **大厂同款交互**：支持 **按住说话 · 松开即停 · 上滑取消**，一键切换 **`直出`**（识别后直接上屏，支持撤销）与 **`润色`**（直接说母语想法 → 生成地道目标语候选并附母语回译）。
- **默认 60 秒绝对超时自动关麦免跳转通道**：主 App 启动绝不抢占麦克风；手动激活通道后可在微信等 App 内直接按住说话免跳回，空闲达到超时阈值（默认 `60s`，支持 `30s / 60s / 3m`）或收起键盘后自动彻底释放麦克风，并提供一键关麦按钮；通道未激活时平滑回退 `cuekey://voice` 接力录音。
- **本地 20ms PCM 静音拦截 + 个人常用词**：发往 ASR 前先在本地过滤纯静音与误触，省去无效额度消耗；支持个人常用词与易错词确定性替换，可在硅基流动云端 ASR 与 Apple `SFSpeechRecognizer` 端侧离线识别之间自由切换。

### 4. 键盘微编辑、防串台与系统合规
- **可折叠 `@符` 与 `123` 快捷条（`QuickSymbolCatalog`）**：底栏一键展开 34pt 紧凑快捷条，快速输入 `@`（高亮突出，方便群聊艾特）与常用中英文标点/数字，绝不覆盖候选词撤销缓冲。
- **4 重防串台机制（iOS 16+ `documentIdentifier`）**：微信等 App 切换聊天窗口瞬间立刻清空上一对话的 `.result` 候选、「问 AI」上下文、在途网络请求与自动绑定的人设；严禁把上一对话框已消费或超过 60 秒的旧截图缓存带入新对话；所有 IPC 读取直读磁盘原子文件，杜绝内存脏读。
- **App Store Guideline 4.4.1 全合规**：密码/验证码框自动隐藏 AI 面板；根据 `needsInputModeSwitchKey` 自适应 iPhone SE 3（375pt 带地球键）与全面屏 iPhone（如 iPhone 16 Pro Max 440pt）底栏布局。

### 5. 与 Android 版 100% 备份协议互通
- 与 **[CueKey Android（`v2.4.1+`）](https://github.com/shaojiaqi/CueKey)** 共享 `cuekey-backup.json` 备份格式与 `ScenarioPack` 规范，模型参数、我的档案、联系人档案与场景包可双向无缝迁移，导出时自动剥离全部 API Key。
- 仓库内置跨端黄金夹具差异测试（`Tests/CueKeyCoreTests/Fixtures/shared_golden_corpus.json`）与 2×100 组确定性属性测试，确保 iOS 与 Android 解析、清洗、编解码行为长期一致。

---

## 模拟器实测截图

以下截图均采自 **iPhone 16 Pro Max（440×956pt @3x）** 与 **iPhone SE 3（375×667pt @2x）** 模拟器，全部使用脱敏合成测试数据（零真实对话、零密钥明文，且已剥离图片 EXIF 元数据）：

| 首页主界面（iPhone 16 Pro Max · 浅色） | 独立 `CueKeyKeyboard.appex` 待机态（16 Pro Max · 浅色） |
| :---: | :---: |
| <img src="docs/screenshots/01_home_light_promax.png" alt="首页主界面" width="280" /> | <img src="docs/screenshots/02_keyboard_idle_promax_light.png" alt="键盘待机态" width="280" /> |

| 深色模式 + 直播读屏横幅 + `@符 / 123` 快捷条（440pt） | 研判风险卡 + 多行跨语言候选与母语回译 + 微调胶囊 |
| :---: | :---: |
| <img src="docs/screenshots/03_keyboard_symbols_promax_dark.png" alt="深色快捷符号条" width="320" /> | <img src="docs/screenshots/04_keyboard_result_crosslingual.png" alt="跨语言研判结果卡" width="320" /> |

| iPhone SE 3 375pt 紧凑小屏零裁切（地球键 + 蓝发送键） | 模型与语音设置页（Keychain 隔离 · 密钥空态） |
| :---: | :---: |
| <img src="docs/screenshots/05_keyboard_se_compact.png" alt="iPhone SE 小屏紧凑态" width="300" /> | <img src="docs/screenshots/06_models_voice_settings.png" alt="模型与语音设置页" width="280" /> |

---

## 系统架构

```text
[防串台守卫] textDocumentProxy.documentIdentifier -> 切聊天窗口清空旧候选 / 解绑人设 / 拦截跨对话旧截图
          │
[多源输入、按住说话与快捷符号条]
  ├── 快捷指令 + 轻点背面 -> AnalyzeScreenshotIntent -> Apple Vision 离线 OCR（纯内存，相册 0 新增）
  ├── 可选 ReplayKit（CueKeyLiveBroadcast）-> 每 2 秒灰度抽帧 -> 端侧离线 OCR（扩展内零联网）
  ├── iOS 16+ UIPasteControl（免弹窗粘贴）| 体检草稿 | 破冰续聊
  ├── 按住说话语音 -> 16kHz PCM -> 本地 20ms VAD 静音过滤 -> 硅基流动云端 ASR / Apple 离线识别
  │     └── [直出] 直接上屏（可撤销） | [润色] 说母语想法 -> 目标语言候选 + 浅灰母语回译
  ├── 可折叠 @符 / 123 快捷条（QuickSymbolCatalog，不覆盖撤销缓冲）
  └── 键盘内「问 AI」多轮面板（回答仅留面板内，手动确认后插入或复制）
          │
          ▼  (App Group 原子文件 + Darwin 通知；免费 Personal Team 自动降级共享 Keychain)
[Stage 1 · 研判层]（界面母语输出 + 5 分钟 TTL 缓存 + 主备 429/5xx 自动降级）
  ├── 轨道 A（默认）：OpenAI 兼容接口严格 JSON 局势研判
  └── 轨道 B（可选）：Jev /v1/systemone 概率研判（异常自动回退轨道 A）
          │
          ▼
[Stage 2 · 起草层]
  目标语言锁定 + ScenarioPack（红线与本地 FAQ）+ 我的档案（防捏造）
  + 对象档案 + 实时时间锚点 + 末条我方第一人称视角锁 + 7 条去 AI 味规则
          │
          ▼
[安全上屏] 严格只执行 textDocumentProxy.insertText(candidate.text)（绝不混入回译、绝不自动发送）
```

---

## 快速开始与安装方式

> 想看图文精排版一步步配通？直接阅读 **[5 分钟上手指南（iOS）](https://jiaqi.chat/cuekey/guide/#ios)**；更多介绍与完整技术细节可查阅 [产品介绍页](https://jiaqi.chat/cuekey/) 与 [中文技术手册](https://confluence.jiaqi.chat/pages/viewpage.action?pageId=161153045)。

### 方式一：直接加入 TestFlight 公开测试（推荐，免编译）

无需配置 Xcode 或开发者证书，直接在 iPhone 上安装体验（公测上限 200 人）：

1. **加入公开测试**：在 iPhone 上安装 Apple 官方 **TestFlight** 应用，随后打开 **[https://testflight.apple.com/join/AKhtmvSK](https://testflight.apple.com/join/AKhtmvSK)**（支持 iOS 17.0+），点击 **接受 → 安装**。
2. **启用键盘并开启完全访问**：前往 **设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → CueKey**，点进 **CueKey** 开启 **允许完全访问**。
3. **配置自有 API Key（BYOK）**：打开 **CueKey** → **模型与语音**，点击「一键填入硅基流动推荐配置」或填入任意 OpenAI 兼容接口与 API Key，回到首页沙盒框即可测试。
4. **一键配置轻点背面静默读屏**：在首页点击 **「一键导入快捷指令」** 安装内置签名快捷指令，再到 **设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下**（或 iPhone 15 Pro+ 操作按钮）绑定即可。

### 方式二：开发者从源码构建

支持 **免费个人 Apple ID** 与 **付费 Apple 开发者账号（含 TestFlight 分发）**：

1. **打开工程并按需修改 `Config/CueKey.xcconfig`**：
   - 使用 Xcode 16+ 打开 `CueKey.xcodeproj`（iOS 17.0+）。
   - 如需自定唯一 Bundle ID 前缀，仅需修改 [`Config/CueKey.xcconfig`](Config/CueKey.xcconfig) 中的 `CUEKEY_BUNDLE_PREFIX`（例如 `com.yourname.cuekey.ios`）及 `DEVELOPMENT_TEAM`。
2. **为 3 个 Target 选择签名 Team**：
   - 在 Xcode → **CueKey** 项目 → **Signing & Capabilities** 中，分别为 `CueKeyApp`、`CueKeyKeyboard`、`CueKeyLiveBroadcast` 选择你的 Apple ID / Team。
   - **免费个人账号兜底说明**：付费开发者账号默认使用 `App Groups`（`group.<前缀>`）与 `Keychain Sharing`；若使用免费 Personal Team 签名，移除 3 个 Target 的 `com.apple.security.application-groups` 能力即可，`CueKeySharedStore` 会自动无缝降级至共享 Keychain 同步数据。
3. **连接 iPhone 按 `Cmd+R` 编译安装并信任证书**：
   - 连接 iPhone 按 **`Cmd+R`** 安装到真机；
   - 真机上打开 **设置 → 通用 → VPN 与设备管理** 信任开发者证书。
4. **完成初始化配置**：参照上方「方式一」第 2–4 步，启用键盘、填入 BYOK API Key 并导入轻点背面快捷指令即可开始使用。

---

## 工程质量护城河

仓库内置 8 步可重复执行的本地质量门禁（[`scripts/sim_qa.sh`](scripts/sim_qa.sh)）与事故映射评审清单（[`REVIEW.md`](REVIEW.md)）：

```bash
# 1. 运行 CueKeyCore 核心单测 + 跨端黄金夹具差异测试 + 2x100 属性测试（共 44 项，已接入 GitHub Actions ios-ci）
swift test

# 2. 一键运行 8 步 iOS Simulator 全量 QA 门禁：
#    - 44 项 Core 测试 + 21 项 Simulator 集成测试
#    - 210 态组合布局矩阵（覆盖 SE 3 375pt 与 16 Pro Max 440pt 深浅色，零裁切零重叠）
#    - 200 步确定性 FSM 随机游走（seed = 20261230）
#    - 8 场景真实 Apple Vision OCR 对抗语料测试
#    - 真实独立 CueKeyKeyboard.appex + Safari 拉起/切换零崩溃门禁（0 份 .ips 崩溃日志）
#    - 零密钥泄露、Apple 签名 AEA1 快捷指令结构与 AppIntents 商标词审计
#    - Maestro 2.14.0 声明式 E2E 流程（.maestro/）
./scripts/sim_qa.sh

# 3. 单独运行 Maestro 声明式 E2E 测试
./scripts/maestro_qa.sh
```

> 可选真实接口联调：如需在模拟器执行真实硅基流动端到端联调，可将测试 Key 放在仓库外的 `~/.config/cuekey-sim/siliconflow.key`（`chmod 600`），`scripts/sim_qa.sh` 会自动加载；文件不存在时优雅降级执行全套离线/Mock 门禁。

---

## 隐私与安全承诺

- **零中转服务器**：全部模型推理与云端语音识别请求均从你的 iPhone 直连自有配置的接口，项目不设中转服务器，零统计遥测。
- **密钥仅存 Keychain**：所有 API Key 仅加密保存在本机 iOS Keychain，`cuekey-backup.json` 导出时强制剥离全部密钥。
- **绝不污染系统相册**：快捷指令截图与 ReplayKit 抽帧全部在端侧内存中运行 Apple Vision 离线 OCR，用完即弃。
- **严格遵守 iOS 沙盒边界**：仅使用官方键盘扩展、App Intents、`UIPasteControl` 与用户主动开启的 ReplayKit 接口，零注入、零后台偷窥、永不自动发送。

---

## Open-Core 开源与商业化边界

CueKey-iOS 的完整原生客户端、UIKit 键盘扩展、先研判后起草管线、Apple Vision 排版解析器、本地 VAD 引擎及 `ScenarioPack` JSON 开放格式均以 **MIT 协议完全开源**，自备 API Key（BYOK）永久免费且功能完整。

未来若推出托管中转、垂直行业场景包或加密多端同步等增值服务，将严格作为可选扩展提供，绝不限制或锁死本地 BYOK 开源能力。

---

## 开源协议、致谢与免责声明

- 基于 [MIT License](LICENSE) 开源 — Copyright © 2026 Jiaqi Shao。
- 详见 [NOTICE](NOTICE)，特别致谢开源项目 [jev-chat/jev-chat-jarvis](https://github.com/jev-chat/jev-chat-jarvis) 及 `jev-chat-jarvis-ios`（MIT License）在零侵入键盘交互与 50MB 安全 ReplayKit 离线读屏架构上的启发。
- **免责声明**：AI 生成的局势研判、候选回复及垂直场景包建议（含营养师、律师合规包）仅作沟通草稿参考，不构成专业医疗、法律或财务意见；任何消息发送前请由使用者自行核对并承担责任。

---

## 联系反馈与赞赏支持

如果你有功能建议、Bug 反馈，或想支持 CueKey（iOS & Android）持续开源维护，欢迎微信扫码交流或请喝杯咖啡：

| 微信联系作者（欢迎反馈建议） | 微信赞赏码（感谢支持开源） |
| :---: | :---: |
| <img src="docs/assets/wechat_contact_qr.jpg" alt="微信个人二维码" width="220" /> | <img src="docs/assets/wechat_sponsor_qr.jpg" alt="微信赞赏码" width="220" /> |
| 微信扫码添加作者交流反馈 | 微信扫码请作者喝杯咖啡 |
