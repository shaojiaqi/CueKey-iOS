# CueKey-iOS（分寸键盘 iOS 版）

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文（香港）](README.zh-TW.md)

**先研判局势，再给出恰到好处的回复** —— 原生 Swift 打造的 iOS 分寸键盘，内置 6 套可插拔场景能力包、Apple Vision 端侧离线 OCR、快捷指令+背面轻点静默截屏、可选 ReplayKit 直播读屏、第一人称跨语言语音润色，并与 Android 版 `cuekey-backup.json` **100% 互通**。

> 键盘扩展采用 **纯 UIKit** 死守 iOS `<50–60 MB` 内存红线；主 App 采用 4 Tab SwiftUI 卡片化设计；核心算法抽离为纯 Foundation/Vision 模块 `CueKeyCore`。

---

## 核心特性

- **双阶段研判优先（Judge-First）**：起草前先判意图、潜台词、0–9 风险分、雷区与节奏；支持 5 分钟缓存（按日期/时段隔离）、Track B 可选 Jev `/v1/systemone`、主备模型 429/5xx 自动降级。
- **7 条去 AI 味铁律 + 防捏造硬约束**：零复述原话、单拍输出、非正式场景自动去句尾中文句号 `。`、恋爱场景 3 槽位异构候选、严格受「全局我的档案」约束绝不胡编经历。
- **6 套内置场景能力包**：`恋爱社交`、`职场沟通`、`日常朋友·通用`、`营养师咨询`、`律师合规`、`AI 提问助手`，支持单包 JSON 导入导出。
- **跨语言安全上屏**：研判结论与浅灰母语回译始终以你的母语呈现（支持 App 内独立切换简中/香港繁体粤语/英文），**点按候选严格只插入目标语正文，绝不误发回译**。
- **Apple Vision 离线 OCR + 几何排版解析**：自动区分左右气泡 `[对方]` / `[我]`、过滤微信左上角未读角标（如 `268`）提取顶栏联系人自动匹配档案、按序保留居中时间戳 `[时间: ...]`、自动裁掉误截入的本键盘区域。
- **双读屏方案自由选择**：
  1. **快捷指令 + 轻点背面 / 操作按钮（推荐）**：通过 `AnalyzeScreenshotIntent` 直接在内存里跑离线 OCR 并写入 App Group，**绝不写入系统相册**；
  2. **可选 ReplayKit 直播读屏（`CueKeyLiveBroadcast`）**：每 2 秒抽 1 帧 720px 灰度图跑离线 OCR，内置 **双侧气泡会话门控**（防主页/文章误入），记住最近 6 条去重对方消息，扩展内零网络请求。
- **主 App 语音接力 + 20ms 本地静音过滤**：支持从键盘一键跳入 `cuekey://voice?mode=direct|polish`，先过本地 20ms PCM VAD 拦截静音不浪费 Token，支持硅基流动云端 ASR 与 Apple `SFSpeechRecognizer` 端侧离线识别，完成后一键返回自动上屏。
- **与 Android 100% 备份互通**：支持导出/导入 `cuekey-backup.json`，严格剥离所有 API Key（密钥仅加密存在 iOS Keychain）。

---

## 3 步用个人免费 Apple ID 装入 iPhone（Xcode）

无需付费开发者账号，普通免费 Apple ID 即可在 Mac 上通过 Xcode 签名安装：

1. **打开工程（按需改前缀）**：
   - 双击打开 `CueKey.xcodeproj`；
   - 如个人免费 Apple ID 提示 Bundle ID 已被占用，只需修改 [`Config/CueKey.xcconfig`](Config/CueKey.xcconfig) 中的 `CUEKEY_BUNDLE_PREFIX`（例如改为 `com.你的名字.cuekey.ios`），再在终端执行 `xcodegen generate`。
2. **为 3 个 Target 选中你的 Personal Team**：
   - 在 Xcode 左侧点击 **CueKey** 项目 → **Signing & Capabilities**，分别为以下 3 个 Target 勾选 **Automatically manage signing** 并选择你的个人 Apple ID Team：
     - `CueKeyApp`
     - `CueKeyKeyboard`
     - `CueKeyLiveBroadcast`
   - **App Groups 共享容器 + 免费 Personal Team 自动兜底**：默认 Entitlements 已在 3 个 Target 启用 `App Groups`（`group.chat.jiaqi.cuekey`）与 `Keychain Sharing`，适配付费开发者账号与 TestFlight；如使用免费个人账号，只需移除 `com.apple.security.application-groups`，`CueKeySharedStore` 会自动无缝降级至共享 Keychain 同步数据。
3. **插上 iPhone 按 `Cmd+R` 安装并启用键盘**：
   - 顶部设备栏选中你的 iPhone，按 **`Cmd+R`** 编译安装；
   - 在 iPhone 上打开：**设置 → 通用 → VPN 与设备管理** → 信任你的开发者证书；
   - 启用键盘：**设置 → 通用 → 键盘 → 键盘 → 添加新键盘 → CueKey**，再点进 **CueKey** 打开 **允许完全访问**；
   - 打开 **CueKey** App → **模型与语音** → 点「一键填入硅基流动推荐配置」并填入你的 API Key → 回到 **首页** 沙盒输入框即可立即体验！

---

## 配置「快捷指令 + 轻点背面」静默读屏

1. 打开 iPhone 自带 **快捷指令** App → 点右上角 **+** 新建；
2. 添加动作 **截屏（Take Screenshot）**；
3. 添加动作 **CueKey 分析截图**，将上一步的「截屏」作为输入参数；
4. 前往 **设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下**（或 iPhone 15 Pro 及以上机型绑定到 **操作按钮**），选择刚建好的快捷指令；
5. 在微信/WhatsApp/iMessage 聊天界面轻敲两下手机背面，再点分寸键盘里的 **「读快捷指令/截图」** 即可 1 秒研判！

---

## 可选：ReplayKit 直播读屏模式

1. 打开 **CueKey** 主 App → **首页** → 找到 **可选：ReplayKit 直播读屏模式** 卡片；
2. 点击左侧圆标按钮，选择 **CueKey 直播读屏** 开始直播；
3. 切回微信或其他聊天 App，只要屏幕同时出现左右双侧对话气泡，分寸键盘待机区会自动亮出 **「读屏幕分析：『最新对方消息』」** 卡片，点一下即刻研判，还支持回溯最近 6 条对方消息。

---

## 命令行测试与编译验证

```bash
# 运行 CueKeyCore 全量单元测试
swift test

# 修改 project.yml 或 Config/CueKey.xcconfig 后重新生成工程
xcodegen generate

# 验证 3 个 iOS Target 全量无错误编译（arm64）
xcodebuild -project CueKey.xcodeproj -target CueKeyApp -sdk iphoneos CODE_SIGNING_ALLOWED=NO build
```

---

## 隐私与安全边界

- **零第三方 App 注入**：严格遵守 iOS 官方键盘扩展、App Intents 与 ReplayKit 沙盒机制；
- **绝不污染相册**：快捷指令截图与 ReplayKit 抽帧均在端侧内存中离线 OCR，绝不写入系统相册；
- **密钥隔离**：所有 API Key 仅存本机 iOS Keychain，开源仓库零内置密钥，`cuekey-backup.json` 导出时自动剥离密钥。

---

## 开源协议与致谢

本项目基于 [MIT License](LICENSE) 开源。详见 [NOTICE](NOTICE)，特别致谢开源项目 [jev-chat / jev-chat-jarvis](https://github.com/jev-chat/jev-chat-jarvis)（MIT）在键盘交互与 ReplayKit 低内存端侧读屏架构上的启发。
