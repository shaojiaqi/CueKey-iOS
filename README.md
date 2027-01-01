<div align="center">

# CueKey-iOS · 分寸键盘

**Read the context first, then draft concise, natural replies — a native SwiftUI + UIKit iOS AI keyboard with Apple Vision offline OCR, Shortcuts + Back Tap capture, hold-to-talk voice polish, and BYOK privacy.**

[![TestFlight Public Beta](https://img.shields.io/badge/TestFlight-Public%20Beta%2C%20up%20to%20200%20testers-0a84ff?style=flat-square&logo=apple&logoColor=white)](https://testflight.apple.com/join/AKhtmvSK)
[![Release](https://img.shields.io/github/v/release/shaojiaqi/CueKey-iOS?style=flat-square&color=4f6f44)](https://github.com/shaojiaqi/CueKey-iOS/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-iOS%2017.0%2B%20(SwiftUI%20%2B%20UIKit)-0a84ff?style=flat-square&logo=apple&logoColor=white)](#quick-start--installation)
[![QA Gate](https://img.shields.io/badge/QA%20Gate-44%20Core%20%2B%20210%20UI%20States%20%2B%2015%20OCR%20%2B%20CI%20%2B%20Maestro-brightgreen?style=flat-square)](#engineering-quality-gate)
[![Android Companion](https://img.shields.io/badge/Android%20Version-shaojiaqi%2FCueKey-3ddc84?style=flat-square&logo=android&logoColor=white)](https://github.com/shaojiaqi/CueKey)

**English** | [简体中文](README.zh-CN.md) | [繁體中文（香港）](README.zh-TW.md)

**[🚀 Join TestFlight Public Beta (up to 200 testers)](https://testflight.apple.com/join/AKhtmvSK)** · [5-Min Guide (iOS)](https://jiaqi.chat/en/cuekey/guide/#ios) · [Product Page](https://jiaqi.chat/cuekey/) · [Chinese Tech Handbook](https://confluence.jiaqi.chat/pages/viewpage.action?pageId=161153045)

[Releases (v1.3.1)](https://github.com/shaojiaqi/CueKey-iOS/releases/latest) · [Android Edition](https://github.com/shaojiaqi/CueKey) · [Capabilities](#capabilities) · [Screenshots](#simulator-screenshots) · [Architecture](#architecture) · [Quick Start](#quick-start--installation) · [Privacy Pledge](#privacy--security-pledge)

</div>

---

## What CueKey-iOS Is — and What It Is NOT

**What it is:** CueKey-iOS is a standard iOS Custom Keyboard Extension (`UIInputViewController`) built to **read conversation context first, assess intent and risk, and propose short, human-sounding replies**. It works inside WeChat, WhatsApp, iMessage, Telegram, Slack, or any iOS text field using standard `textDocumentProxy.insertText()` — zero third-party app injection, and it never auto-sends.

**What it is NOT:** CueKey is **not** a 26-key QWERTY replacement for Apple's system keyboard when typing long paragraphs manually. It is a focused sidekick keyboard for context judgment, cross-lingual voice polishing, collapsible `@`/punctuation/number micro-editing, and in-place "Ask AI" queries. Tap the Globe key whenever you want to switch back to your system keyboard.

> **Memory & Compliance First:** `CueKeyKeyboard.appex` is written in **pure UIKit** with Vision OCR physically decoupled into `CueKeyVision`, keeping live `.appex` footprint at **~33 MB** (well under iOS's `<50–60 MB` keyboard Jetsam ceiling). The 4-Tab companion app is SwiftUI, and all core logic lives in `CueKeyCore`.

---

## What's New in v1.3.1 (Build 20)

- **Cross-Process Shortcut Cache Bridge Hardening (`CUEKEY-7`)**: Resolved 5 App Group / Keychain cross-process root causes where Shortcuts completed screen reading yet the keyboard extension reported no cached screenshot — fixing Info.plist `CueKeyKeychainAccessGroup` team-prefix validation across all 3 targets, adding triple-channel App Group / UserDefaults / Keychain split-brain recovery, dynamic late-mount App Group re-probing, clear Full Access guidance when `hasFullAccess` is off, and cleaner 3-key copy.
- **Auto-Dismiss Keyboard on Save & Light-Mode API Key Row Fix (`CUEKEY-6`)**: Automatically dismisses the keyboard after saving API keys, provider configs, or profiles in the companion app, and fixes the light-mode blank API key row rendering issue.
- **4 Independent Blind-Review Boundary Hardenings**: Eliminated focus-toggle races when saving/revealing keys, added clear tombstones to prevent stale screenshot resurrection across split-brain/late-mount transitions, enforced a Keychain mirror size cap, and hardened stopped ReplayKit live snapshots against resurrection.
- **Built on v1.3.0**: Retains the 3-key first-screen declutter, collapsible secondary tools drawer, and GitHub Actions `ios-ci` quality gate (now 44 core + golden differential + property tests).

---

## Capabilities

### 1. Judge-First Pipeline & Cross-Lingual Safety
- **Two-Stage Judge → Draft Flow**: Evaluates intent, subtext, `0–9` risk score, pitfalls, and pacing *before* drafting candidates. Supports 5-minute TTL caching (isolated by date and time-of-day) and automatic primary → fallback model failover on HTTP `429` / `5xx` / timeout.
- **BYOK Multi-Provider + Optional Track B**: Works out of the box with SiliconFlow 1-tap preset (`DeepSeek-V4.1-Flash`, `Qwen3-30B-A3B-Instruct`, `Qwen3-VL-30B-A3B-Instruct`, `SenseVoiceSmall`) or any OpenAI-compatible `/v1/chat/completions` endpoint, plus optional Track B (`/v1/systemone`) probabilistic judging with automatic Track A fallback.
- **6 Built-In Scenario Packs + JSON Import/Export**: `日常朋友·通用` (default), `恋爱社交`, `职场沟通`, `营养师咨询`, `律师合规`, and `AI 提问助手` — fully compatible with CueKey Android's `schemaVersion = 1` ScenarioPack format.
- **Anti-Fabrication, Time Anchor & Self-Last Perspective Lock**:
  - `SelfProfile` (with optional `displayName`) enforces strict factual boundaries so the model never invents trips, pets, or plans you don't have.
  - Injects real device date/time anchors for accurate cross-day time reasoning ("tonight" vs "yesterday").
  - Detects when the latest bubble in a chat is from *yourself* (`isLastMessageFromSelf`) and locks drafting to natural first-person follow-up instead of misattributing your own words to the other person.
- **De-AI Rules & Punctuation Discipline**: Zero parroting, single-beat natural phrasing, proper Chinese intra-sentence punctuation (`，` / `？` instead of space-separated clauses), informal trailing period (`。`) stripping, and 3-slot heterogeneous dating options.
- **On-Device Pre-Send Draft Pulse (`<0.1ms`, Zero Network)**: Live `textDidChange` detection catches PII numbers (CN/HK/US), chasing/interrogation tone, workplace over-promises, and late-night essays right inside the keyboard tile before you send.
- **Restrained "No-Reply" Close Pill & Above-the-Fold Auto-Memory**: Surfaces a one-tap `[Dismiss Keyboard]` sage capsule when a polite closing doesn't need a reply, plus a one-tap above-the-fold `[Save Profile]` pill whenever OCR spots a new contact preference.
- **Cross-Lingual Verification (8-Language OCR + Auto-Follow)**: Apple Vision OCR supports 8 languages (`zh-Hans`, `zh-Hant`, `en`, `ja`, `ko`, `fr`, `es`, `de`) with automatic language detection; situational analysis and light-gray back-translations always render in your UI language while tapping any candidate **strictly inserts only the target-language text**.

### 2. Dual-Channel Privacy Screen Reading
- **Shortcuts + Back Tap / Action Button (Recommended)**: Bundled with an Apple-signed `.shortcut` (`CueKeyAnalyzeScreenshot.shortcut`) for one-tap import. Triggers `AnalyzeScreenshotIntent` (`AppIntent`) to run **Apple Vision on-device offline OCR** strictly in memory — **0 Photos library writes**.
- **Dual-Signal Layout Parser**: Combines bubble background chroma sampling (WeChat light/dark green, blue, light/dark gray) with left/right avatar-rail edge detection. Filters WeChat top-left unread badges, pinned group announcements, attached quote boxes (folded into the parent bubble), screenshot-in-screenshot micro-text, giant sticker captions, and OCR noise fragments; auto-matches top-bar contact names to local profiles and preserves centered timestamps.
- **Optional ReplayKit Live Screen Reading (`CueKeyLiveBroadcast`)**: Samples 1 grayscale frame every 2 seconds inside `autoreleasepool`, makes **zero network requests** inside the broadcast extension, keeps a rolling queue of 6 deduplicated messages, and tears down live banners synchronously when broadcasting stops.
- **Zero-Prompt Clipboard Paste**: Uses iOS 16+ `UIPasteControl` so pasting copied chat text never triggers repeated system paste permission alerts.

### 3. Hold-to-Talk Voice & Local 20ms VAD
- **Hold-to-Talk · Release-to-Send · Slide-Up-to-Cancel**: Switch between **`Direct`** (transcribe straight into the chat box, undoable) and **`Polish`** (speak in your native language → draft idiomatic target-language candidates with native back-translation).
- **No-Jump Auto-Release Channel**: Never touches the microphone on app launch. Once activated, supports seamless in-keyboard hold-to-talk with a **default 60-second absolute idle timeout** (configurable `30s / 60s / 3m`) and an explicit one-tap mic-off button; falls back cleanly to `cuekey://voice` relay when inactive.
- **20ms PCM VAD + Hotwords + Dual ASR**: Local voice activity detection blocks silence and accidental taps before spending any tokens; supports deterministic custom hotword/replacement rules and either SiliconFlow Cloud ASR or Apple `SFSpeechRecognizer` offline dictation.

### 4. Keyboard Micro-Editing, Anti-Leakage & System Compliance
- **Collapsible `@符` & `123` Quick Bar (`QuickSymbolCatalog`)**: Expand common punctuation (with `@` highlighted for group mentions) or numeric keys in a compact 34pt row without crowding the bottom toolbar or overwriting your candidate undo buffer.
- **4-Layer Cross-Conversation Anti-Leakage (iOS 16+ `documentIdentifier`)**: Switching chat threads immediately clears stale `.result` candidates, Ask AI context, in-flight requests, and auto-bound personas; blocks reusing a screenshot already consumed in a previous thread or older than 60 seconds; reads atomic IPC files directly from disk with zero stale memory cache.
- **App Store Guideline 4.4.1 Compliance**: Automatically hides AI actions on password/OTP fields, adapts bottom toolbar layout for both home-button devices (iPhone SE 3 375pt) and full-screen iPhones (iPhone 16 Pro Max 440pt), and supports trilingual UI switching (`简体中文` / `繁體中文（香港）` / `English`) independent of iOS system language.

### 5. 100% Cross-Platform Backup Compatibility with CueKey Android
- Export and import `cuekey-backup.json` directly between **CueKey-iOS `v1.3.1`** and **[CueKey Android `v2.4.1+`](https://github.com/shaojiaqi/CueKey)** (configs, `SelfProfile`, contact personas, and ScenarioPacks). All API keys are strictly stripped on export and isolated in iOS Keychain.
- Cross-platform parity is guarded by a shared golden differential corpus (`Tests/CueKeyCoreTests/Fixtures/shared_golden_corpus.json`) plus 2×100 deterministic property tests.

---

## Simulator Screenshots

All screenshots below were captured on **iPhone 16 Pro Max (440×956pt @3x)** and **iPhone SE 3 (375×667pt @2x)** Simulators using synthetic, desensitized test data (zero real conversations, zero API keys, stripped EXIF metadata):

| Home Tab (iPhone 16 Pro Max · Light) | Standalone `CueKeyKeyboard.appex` Idle (16 Pro Max · Light) |
| :---: | :---: |
| <img src="docs/screenshots/01_home_light_promax.png" alt="Home Tab Light" width="280" /> | <img src="docs/screenshots/02_keyboard_idle_promax_light.png" alt="Keyboard Idle Light" width="280" /> |

| Dark Mode + ReplayKit Live Banner + `@符 / 123` Bar (440pt) | Judge-First Risk Card + Cross-Lingual Candidates & Back-Translation |
| :---: | :---: |
| <img src="docs/screenshots/03_keyboard_symbols_promax_dark.png" alt="Dark Mode Quick Bar" width="320" /> | <img src="docs/screenshots/04_keyboard_result_crosslingual.png" alt="Cross-Lingual Result Card" width="320" /> |

| iPhone SE 3 Compact 375pt Zero-Clipping (Globe + Send Key) | Models & Voice Settings (Keychain-Isolated Empty Key Field) |
| :---: | :---: |
| <img src="docs/screenshots/05_keyboard_se_compact.png" alt="iPhone SE Compact" width="300" /> | <img src="docs/screenshots/06_models_voice_settings.png" alt="Models & Voice Settings" width="280" /> |

---

## Architecture

```text
[Conversation Guard] textDocumentProxy.documentIdentifier -> clear stale results / unbind persona / block cross-chat cache
          │
[Multi-Source Inputs, Hold-to-Talk Voice & Quick Symbol Bar]
  ├── Shortcuts + Back Tap -> AnalyzeScreenshotIntent -> Apple Vision Offline OCR (in-memory, 0 Photos writes)
  ├── Optional ReplayKit (CueKeyLiveBroadcast) -> 2s grayscale frame -> Offline OCR (0 network requests)
  ├── iOS 16+ UIPasteControl (zero-prompt clipboard) | Draft Check | Icebreaker
  ├── Hold-to-Talk Voice -> 16kHz PCM -> 20ms Local VAD -> Cloud ASR / Apple SFSpeechRecognizer
  │     └── [Direct] insertText (undoable) | [Polish] native voice -> target-language candidates + back-translation
  ├── Collapsible @符 / 123 QuickSymbolCatalog bar (preserves undo buffer)
  └── In-Keyboard "Ask AI" multi-turn panel (output stays local until manually inserted/copied)
          │
          ▼  (Atomic App Group File + Darwin Notifications, with Free Personal Team Keychain fallback)
[Stage 1 · Judge Layer] (Native UI language + 5-min TTL cache + Primary/Fallback 429/5xx failover)
  ├── Track A (default): OpenAI-compatible strict JSON situational judgment
  └── Track B (optional): Jev /v1/systemone probabilistic judgment (auto-fallback to Track A)
          │
          ▼
[Stage 2 · Draft Layer]
  Target language lock + ScenarioPack (guardrails + local FAQ) + SelfProfile (no fabrication)
  + PersonaProfile + Real-time clock anchor + Self-Last first-person lock + 7 De-AI rules
          │
          ▼
[Safe Commit] textDocumentProxy.insertText(candidate.text) only (never inserts back-translation, never auto-sends)
```

---

## Quick Start & Installation

> Prefer an illustrated step-by-step walkthrough? Read the **[5-Min Guide (iOS)](https://jiaqi.chat/en/cuekey/guide/#ios)** on [jiaqi.chat](https://jiaqi.chat/cuekey/), or check the [Chinese Tech Handbook](https://confluence.jiaqi.chat/pages/viewpage.action?pageId=161153045) for full technical details.

### Option 1: Join TestFlight Public Beta (Recommended, No Build Required)

The fastest way to install CueKey-iOS on your iPhone — zero Xcode setup needed (Public Beta, up to 200 testers):

1. **Join TestFlight Public Beta**: Install Apple's **TestFlight** app from the App Store, open **[https://testflight.apple.com/join/AKhtmvSK](https://testflight.apple.com/join/AKhtmvSK)** on your iPhone (iOS 17.0+), and tap **Accept → Install**.
2. **Enable the Keyboard & Allow Full Access**: Go to **Settings → General → Keyboard → Keyboards → Add New Keyboard → CueKey**, then tap **CueKey** and turn on **Allow Full Access**.
3. **Configure Your API Key (BYOK)**: Open **CueKey** → **Models & Voice**, tap the SiliconFlow preset (or enter any OpenAI-compatible Base URL & API Key), and test right inside the Home tab Sandbox.
4. **Set Up Back Tap Screenshot Reading (1 Tap)**: On the Home tab, tap **One-Tap Import Shortcut** to add the pre-wired Apple-signed shortcut, then bind it under **Settings → Accessibility → Touch → Back Tap → Double Tap** (or **Action Button** on iPhone 15 Pro+).

### Option 2: Build from Source with Xcode (For Developers)

Works with **either a free Personal Apple ID** or a **paid Apple Developer Account (including TestFlight)**:

1. **Clone & Configure Bundle Prefix (`Config/CueKey.xcconfig`)**:
   - Open `CueKey.xcodeproj` in Xcode 16+ (Swift 5.9+ / iOS 17.0+ deployment target).
   - Edit [`Config/CueKey.xcconfig`](Config/CueKey.xcconfig) if you need a unique reverse-DNS `CUEKEY_BUNDLE_PREFIX` (for example `com.yourname.cuekey.ios`) and set `DEVELOPMENT_TEAM` (or pick your Team in Xcode).
2. **Select Signing Team for All 3 Targets**:
   - In Xcode → **CueKey** project → **Signing & Capabilities**, select your Team for `CueKeyApp`, `CueKeyKeyboard`, and `CueKeyLiveBroadcast`.
   - **Free Personal Apple ID note**: Paid accounts & TestFlight use App Groups (`group.<prefix>`) + Keychain Sharing across all 3 targets. If signing with a free Personal Team, simply remove the `com.apple.security.application-groups` capability — `CueKeySharedStore` automatically falls back to shared Keychain synchronization.
3. **Run (`Cmd+R`) & Trust Developer Certificate**:
   - Connect your iPhone and press **`Cmd+R`**.
   - On iPhone: **Settings → General → VPN & Device Management** → Trust your developer certificate.
4. **Complete Setup**: Follow Steps 2–4 in **Option 1** above to enable the keyboard, configure your BYOK API key, and import the Back Tap shortcut.

---

## Engineering Quality Gate

CueKey-iOS ships with a repeatable 8-step local QA pipeline ([`scripts/sim_qa.sh`](scripts/sim_qa.sh)) and an incident-mapped code review standard ([`REVIEW.md`](REVIEW.md)):

```bash
# 1. Fast macOS SwiftPM core unit + golden differential + 2x100 property tests (44 tests; enforced by GitHub Actions ios-ci)
swift test

# 2. Full 8-step iOS Simulator QA gate:
#    - 44 CueKeyCore tests + 21 CueKeySimulatorTests
#    - 210-state Combinatorial Layout Matrix (375pt SE 3 & 440pt 16 Pro Max, Light/Dark, 0 clipping/overlap)
#    - 200-step deterministic FSM random walk (seed = 20261230)
#    - 8-scenario real Apple Vision OCR adversarial corpus
#    - Real standalone CueKeyKeyboard.appex + Safari launch/switch survival check (0 .ips crashes)
#    - Zero-secret, Apple-signed AEA1 shortcut structure, and AppIntents trademark audit
#    - Maestro 2.14.0 declarative E2E flows (.maestro/)
./scripts/sim_qa.sh

# 3. Run Maestro E2E flows standalone against a booted Simulator
./scripts/maestro_qa.sh
```

> Optional live API testing: if you place a local key outside the repository at `~/.config/cuekey-sim/siliconflow.key` (`chmod 600`), `scripts/sim_qa.sh` automatically runs live Judge/Draft/Voice-Polish/AskAI/ASR checks; without that file, the full offline/mock gate runs cleanly.

---

## Privacy & Security Pledge

- **Zero Relay Servers**: All LLM and cloud ASR calls go directly from your iPhone to the endpoint you configure. CueKey operates no proxy backend and collects zero analytics or telemetry.
- **Keychain-Only Secrets**: API keys are stored exclusively in iOS Keychain and stripped automatically from `cuekey-backup.json` exports.
- **Zero Photos Library Pollution**: Both Shortcuts screenshots and ReplayKit frames are OCR'd strictly in memory via Apple Vision and discarded immediately.
- **Strict Sandbox Boundaries**: Uses only official iOS Keyboard Extension, App Intents, `UIPasteControl`, and user-initiated ReplayKit APIs — never reads other apps' memory, never injects code, and never auto-sends messages.

---

## Open-Core & Sustainability

CueKey-iOS's entire native Swift client, UIKit keyboard extension, Judge-First pipeline, Apple Vision layout parser, local VAD engine, and `ScenarioPack` JSON format are **100% open source under the MIT License** and remain fully usable with your own API key (BYOK).

If optional hosted relays, curated vertical ScenarioPack packs, or encrypted multi-device sync are ever offered in the future, they will remain strictly opt-in add-ons and never paywall local BYOK functionality.

---

## License, Acknowledgments & Disclaimer

- Licensed under the [MIT License](LICENSE) — Copyright © 2026 Jiaqi Shao.
- See [NOTICE](NOTICE) for full attributions, including inspiration from [jev-chat/jev-chat-jarvis](https://github.com/jev-chat/jev-chat-jarvis) and `jev-chat-jarvis-ios` (MIT License) for privacy-first custom keyboard interaction and low-memory ReplayKit offline OCR design.
- **Disclaimer**: AI-generated situational judgments, reply candidates, and domain ScenarioPacks (including Nutritionist and Legal/Compliance packs) are drafting aids only and do not constitute professional medical, legal, or financial advice. Always review every message before pressing Send.

---

## Contact & Support

If you have feedback, bug reports, or would like to support ongoing open-source maintenance of CueKey (iOS & Android), feel free to reach out on WeChat or buy the author a coffee:

| WeChat Contact (Feedback & Ideas) | WeChat Sponsor (Support Open Source) |
| :---: | :---: |
| <img src="docs/assets/wechat_contact_qr.jpg" alt="WeChat Contact QR" width="220" /> | <img src="docs/assets/wechat_sponsor_qr.jpg" alt="WeChat Sponsor QR" width="220" /> |
| Scan via WeChat to connect with the author | Scan via WeChat to buy the author a coffee |
