# CueKey-iOS (分寸键盘 iOS)

[English](README.md) · [简体中文](README.zh-CN.md) · [繁體中文（香港）](README.zh-TW.md)

**Judge-first native iOS AI keyboard** with pluggable Scenario Packs, Apple Vision on-device OCR, Shortcuts + Back Tap silent screenshot reading, optional ReplayKit live screen reading, first-person cross-lingual voice polish, and **100% Android `cuekey-backup.json` compatibility**.

> Built with pure UIKit for the Keyboard Extension (`<50–60 MB` strict memory budget), SwiftUI for the 4-Tab companion app, and a zero-UI Foundation/Vision shared module (`CueKeyCore`).

---

## Key Features

- **Judge-First Two-Stage Pipeline**: Analyzes intent, subtext, `0–9` risk score, pitfalls, and pacing *before* drafting candidates. Includes 5-minute TTL caching (isolated by date & time-of-day) and automatic primary → fallback model failover on HTTP 429/5xx.
- **7 De-AI Rules & Anti-Fabrication Guard**: Zero parroting, single-beat replies, informal Chinese trailing period (`。`) auto-stripping, 3-slot heterogeneous dating candidates, and strict Self-Profile fact boundaries.
- **6 Built-In Scenario Packs**: `dating` (恋爱社交), `workplace` (职场沟通), `friends` (日常朋友), `nutritionist` (营养师咨询), `lawyer` (律师合规), and `ai_prompt` (AI 提问助手) — plus JSON import/export.
- **Cross-Lingual Safety Invariant**: Always renders situational judgment and light-gray back-translations in your native UI language (`zh-Hans` / `zh-HK` / `en`), while tapping a candidate **strictly inserts only the target-language text**.
- **Apple Vision On-Device OCR + Layout Parser**: Splits left (`[对方]`) vs right (`[我]`) bubbles, strips WeChat top-left unread badges (e.g. `268`), auto-matches top-bar contact names to local profiles, preserves centered timestamps `[时间: ...]`, and auto-crops CueKey's own keyboard if captured.
- **Two Screen-Reading Workflows**:
  1. **Shortcuts + Back Tap / Action Button (Recommended)**: Uses `AnalyzeScreenshotIntent` (`AppIntent`) to OCR screenshots in memory without ever saving them to Photos.
  2. **Optional ReplayKit Live Broadcast Mode (`CueKeyLiveBroadcast`)**: Samples 1 frame every 2s at 720px grayscale inside `autoreleasepool`, enforces a **two-sided conversation gate** (both OTHER and SELF bubbles present), keeps the last 6 deduplicated incoming messages, and makes **zero network requests** inside the extension.
- **Voice Relay with 20ms PCM VAD**: Jump from the keyboard via `cuekey://voice?mode=direct|polish`, filter out silence locally before spending any tokens, choose SiliconFlow Cloud ASR (`/v1/audio/transcriptions`) or Apple `SFSpeechRecognizer` offline ASR, and return to auto-insert.
- **100% Android Backup Compatibility**: Export/import `cuekey-backup.json` seamlessly between CueKey Android and CueKey-iOS (API keys are strictly excluded and isolated in iOS Keychain).

---

## Project Architecture

```text
CueKey-iOS/
├── Package.swift                 # SwiftPM entry for macOS/iOS `swift test`
├── project.yml                   # XcodeGen multi-target project definition
├── Config/CueKey.xcconfig        # 1-file Team & Bundle ID prefix customization
├── Shared/CueKeyCore/            # Pure Foundation + Vision + Security shared module
├── Tests/CueKeyCoreTests/        # Unit tests (Android backup, OCR parser, VAD, De-AI, pipeline)
├── CueKeyKeyboard/               # Pure UIKit Custom Keyboard Extension (<50MB memory cap)
├── CueKeyApp/                    # SwiftUI 4-Tab Main App + AppIntents + Voice Relay
└── CueKeyLiveBroadcast/          # ReplayKit Broadcast Upload Extension (offline OCR only)
```

---

## Install on Your iPhone with a Personal Apple ID (3 Steps)

No paid Apple Developer account required — a free personal Apple ID works for sideloading via Xcode:

1. **Open the Xcode Project**:
   - Open `CueKey.xcodeproj` in Xcode (or regenerate it with `xcodegen generate`).
   - *(Optional)* If Xcode reports a Bundle ID conflict, edit `CUEKEY_BUNDLE_PREFIX` in [`Config/CueKey.xcconfig`](Config/CueKey.xcconfig) (e.g. `com.yourname.cuekey.ios`) and re-run `xcodegen generate`.
2. **Select Your Personal Team for All 3 Targets**:
   - In Xcode → Project **CueKey** → **Signing & Capabilities**, select your Apple ID under **Team** for:
     - `CueKeyApp`
     - `CueKeyKeyboard`
     - `CueKeyLiveBroadcast`
   - **Free Personal Team Ready**: Default entitlements use **Keychain Sharing** (`keychain-access-groups`) across all 3 targets and omit `com.apple.security.application-groups`, so free Personal Teams sign with zero App Groups capability errors while still sharing settings, OCR caches, live snapshots, and voice relay via `CueKeySharedStore`'s automatic Keychain fallback. (Paid Apple Developer accounts can optionally add the **App Groups** capability `group.<your-prefix>` in Xcode, which `CueKeySharedStore` detects automatically.)
3. **Build, Run (`Cmd+R`), and Enable the Keyboard**:
   - Connect your iPhone, select it as the Run destination, and press **`Cmd+R`**.
   - On your iPhone: **Settings → General → VPN & Device Management** → Trust your developer certificate.
   - Enable the keyboard: **Settings → General → Keyboard → Keyboards → Add New Keyboard → CueKey**, then tap **CueKey** and toggle **Allow Full Access** ON.
   - Open **CueKey**, go to **Models & Voice**, tap the SiliconFlow 1-tap preset, enter your API Key (stored strictly in iOS Keychain), and test right inside the Home tab Sandbox!

---

## Shortcuts + Back Tap Setup (Silent Screenshot Reading)

1. Open Apple **Shortcuts** → tap **+** to create a new shortcut.
2. Add action **Take Screenshot**.
3. Add action **CueKey 分析截图 (Analyze Screenshot)** and pass the **Screenshot** output from step 2 as its input.
4. Go to **Settings → Accessibility → Touch → Back Tap → Double Tap** (or **Action Button** on iPhone 15 Pro+) and assign this shortcut.
5. In any chat app (WeChat, WhatsApp, iMessage, etc.), double-tap the back of your iPhone, then tap **Shortcut / Shot** inside CueKey Keyboard.

---

## Optional ReplayKit Live Screen Reading

1. Open **CueKey** → **Home** tab → **Optional: ReplayKit Live Screen Mode**.
2. Tap the broadcast circle button and start broadcasting with **CueKey 直播读屏**.
3. Switch to your chat app. Whenever both sides' chat bubbles are on screen, CueKey silently extracts the conversation offline and shows a **"Live Screen"** quick-analyze card right inside the keyboard's idle state.

---

## Build & Test from Terminal

```bash
# 1. Run full CueKeyCore unit test suite
swift test

# 2. Regenerate CueKey.xcodeproj after changing project.yml or xcconfig
xcodegen generate

# 3. Verify all 3 iOS targets compile for arm64 (unsigned CI check)
xcodebuild -project CueKey.xcodeproj -target CueKeyApp -sdk iphoneos CODE_SIGNING_ALLOWED=NO build
```

---

## Privacy & Security

- **Zero Third-Party App Injection**: Uses only official iOS Keyboard Extension, App Intents (Shortcuts), and optional user-initiated ReplayKit APIs.
- **No Photos Library Pollution**: Shortcuts screenshots and ReplayKit frames are processed in memory via Apple Vision and never saved to your Photos library.
- **Keychain-Only Secrets**: All API keys are encrypted in iOS Keychain and strictly stripped from `cuekey-backup.json` exports.

---

## License & Acknowledgements

Licensed under the [MIT License](LICENSE). See [NOTICE](NOTICE) for attributions, including inspiration from [jev-chat / jev-chat-jarvis](https://github.com/jev-chat/jev-chat-jarvis) (MIT).
