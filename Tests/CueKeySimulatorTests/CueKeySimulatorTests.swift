import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
import AppIntents
import AVFoundation
@testable import CueKeyCore
@testable import CueKeyApp

/// Comprehensive iOS Simulator runtime & visual regression test suite:
/// 1. Renders and validates ALL 8 `KeyboardViewController` states at real 375pt iPhone SE width
///    in BOTH Light and Dark appearance, asserting zero text overlap, zero horizontal/vertical clipping,
///    100% opaque Toast contrast, permanent SE globe key, dynamic Return/Send key, Guideline 4.4.1
///    password protection, no-full-access degradation, and target-language-only candidate insertion.
/// 2. Saves rendered PNG screenshots for every state into the QA output directory for visual review.
/// 3. Exercises real iOS Simulator runtime frameworks: App Group atomic IPC + Darwin Notification,
///    real `Vision.framework` OCR + `AnalyzeScreenshotIntent` (PNG & HEIC + fileURL fallback),
///    `BackgroundVoiceBridge` / `VoiceRelayManager` zero-mic-leak lifecycle, 20ms PCM VAD,
///    and backward-compatible `LocalBackupCodec`.
@MainActor
final class CueKeySimulatorTests: XCTestCase {

    private var screenshotOutputDir: URL {
        let envPath = ProcessInfo.processInfo.environment["CUEKEY_QA_OUTPUT_DIR"]
            ?? "/tmp/cuekey-sim-qa"
        let url = URL(fileURLWithPath: envPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Mock UITextDocumentProxy

    private final class MockTextDocumentProxy: NSObject, UITextDocumentProxy {
        var buffer: String = ""
        var insertedTexts: [String] = []
        var deleteBackwardCount: Int = 0

        var documentContextBeforeInput: String? { buffer }
        var documentContextAfterInput: String? { nil }
        var selectedText: String? { nil }
        var documentInputMode: UITextInputMode? { nil }
        var documentIdentifier: UUID = UUID()
        var hasText: Bool { !buffer.isEmpty }

        var isSecureTextEntry: Bool = false
        var returnKeyType: UIReturnKeyType = .default
        var textContentType: UITextContentType? = nil
        var keyboardType: UIKeyboardType = .default
        var keyboardAppearance: UIKeyboardAppearance = .default
        var autocapitalizationType: UITextAutocapitalizationType = .sentences
        var autocorrectionType: UITextAutocorrectionType = .default
        var spellCheckingType: UITextSpellCheckingType = .default
        var smartQuotesType: UITextSmartQuotesType = .default
        var smartDashesType: UITextSmartDashesType = .default
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .default
        var enablesReturnKeyAutomatically: Bool = false

        func adjustTextPosition(byCharacterOffset offset: Int) {}
        func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
        func unmarkText() {}

        func insertText(_ text: String) {
            insertedTexts.append(text)
            buffer.append(text)
        }

        func deleteBackward() {
            deleteBackwardCount += 1
            if !buffer.isEmpty {
                buffer.removeLast()
            }
        }
    }

    // MARK: - Window Hosting & Snapshot Helper

    private func makeHostedKeyboard(
        width: CGFloat = 375,
        screenHeight: CGFloat = 667,
        style: UIUserInterfaceStyle = .light,
        hasFullAccess: Bool = true,
        needsSwitchKey: Bool = true,
        proxy: MockTextDocumentProxy = MockTextDocumentProxy()
    ) -> (UIWindow, KeyboardViewController, MockTextDocumentProxy) {
        let store = CueKeySharedStore()
        var cfg = AiConfig()
        cfg.appLanguage = .zhCN
        cfg.themeMode = (style == .dark) ? .dark : .light
        cfg.keyboardHeightPercent = AiConfig.defaultKeyboardHeightPercent
        cfg.enableBackgroundVoiceKeepAlive = true
        cfg.voiceIdleTimeoutSeconds = 60
        store.saveConfig(cfg)
        store.saveBackgroundVoiceHeartbeat(BackgroundVoiceHeartbeat(isActive: false))
        store.saveActivePersonaId(PersonaProfile.genericId)
        store.saveActiveScenarioPackId(BuiltInScenarioPacks.idFriends)

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: screenHeight))
        window.overrideUserInterfaceStyle = style
        window.backgroundColor = (style == .dark) ? .black : .systemGroupedBackground

        let hostVC = UIViewController()
        hostVC.view.backgroundColor = (style == .dark) ? .black : .systemGroupedBackground
        window.rootViewController = hostVC

        let kb = KeyboardViewController()
        kb.debugHasFullAccessOverride = hasFullAccess
        kb.debugNeedsInputModeSwitchKeyOverride = needsSwitchKey
        kb.debugTextDocumentProxyOverride = proxy

        hostVC.addChild(kb)
        kb.view.translatesAutoresizingMaskIntoConstraints = false
        hostVC.view.addSubview(kb.view)
        NSLayoutConstraint.activate([
            kb.view.leadingAnchor.constraint(equalTo: hostVC.view.leadingAnchor),
            kb.view.widthAnchor.constraint(equalToConstant: width),
            kb.view.bottomAnchor.constraint(equalTo: hostVC.view.bottomAnchor)
        ])
        kb.didMove(toParent: hostVC)

        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        kb.debugRefreshAll()
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.layoutIfNeeded()

        return (window, kb, proxy)
    }

    @discardableResult
    private func captureKeyboardPNG(_ kb: KeyboardViewController, name: String) -> URL {
        kb.view.setNeedsLayout()
        kb.view.layoutIfNeeded()
        let bounds = kb.view.bounds
        XCTAssertGreaterThan(bounds.width, 300, "\(name): keyboard width must be > 300pt")
        XCTAssertGreaterThanOrEqual(bounds.height, 290, "\(name): keyboard height must be >= 290pt")

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let image = renderer.image { _ in
            kb.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        let fileURL = screenshotOutputDir.appendingPathComponent("\(name).png")
        if let png = image.pngData() {
            try? png.write(to: fileURL)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return fileURL
    }

    private func visibleFrame(of view: UIView, in container: UIView) -> CGRect {
        var rect = view.convert(view.bounds, to: container)
        var ancestor = view.superview
        while let current = ancestor, current !== container {
            if current.clipsToBounds {
                let clipRect = current.convert(current.bounds, to: container)
                rect = rect.intersection(clipRect)
            }
            ancestor = current.superview
        }
        return rect
    }

    private func assertNoLabelOverlap(in container: UIView, ignoring ignoredSubtree: UIView? = nil, context: String) {
        var labels: [UILabel] = []
        func collect(_ v: UIView) {
            if let ignoredSubtree, v === ignoredSubtree { return }
            guard !v.isHidden && v.alpha > 0.01 else { return }
            if let lbl = v as? UILabel, let txt = lbl.text, !txt.isEmpty {
                labels.append(lbl)
            }
            for sub in v.subviews {
                collect(sub)
            }
        }
        collect(container)

        for i in 0..<labels.count {
            let f1 = visibleFrame(of: labels[i], in: container)
            guard !f1.isNull && f1.width > 1 && f1.height > 1 else { continue }
            for j in (i + 1)..<labels.count {
                let f2 = visibleFrame(of: labels[j], in: container)
                guard !f2.isNull && f2.width > 1 && f2.height > 1 else { continue }
                let inter = f1.intersection(f2)
                if !inter.isNull && inter.width > 2 && inter.height > 2 {
                    XCTFail("\(context): UILabel overlap detected between '\(labels[i].text ?? "")' (\(f1)) and '\(labels[j].text ?? "")' (\(f2)), intersection=\(inter)")
                }
            }
        }
    }

    private func makeSampleResultResponse() -> PipelineResponse {
        let judge = JudgeResult(
            intent: "认真分享",
            confidence: 0.92,
            subtext: "对方在分享看展想法，带一点轻松试探你有没有兴趣同行",
            risk: 2,
            riskReason: "别过度追问行程，顺着聊氛围即可",
            pacing: "顺势升温",
            recommendedTones: ["自然接话", "温和推进"],
            track: JudgeTrack.trackALLM.label,
            fromCache: false,
            riskLabel: "分寸风险",
            cautionBanner: nil,
            optionalNoReplyHint: nil,
            extractedFacts: [],
            detectedOtherLanguage: "EN",
            originalGistInUiLang: "对方说周四晚上想顺路喝杯咖啡"
        )
        let candidates = [
            ReplyCandidate(
                text: "Sounds great, Thursday evening works well for me, any spot in mind?",
                fitScore: 95,
                angle: "自然口语，分句清楚且给对方留选择空间",
                segments: ["Sounds great, Thursday evening works well for me", "Any spot in mind?"],
                backTranslation: "听起来不错，我周四晚上有空，你有想去的店吗？"
            ),
            ReplyCandidate(
                text: "周四晚上正好有空，顺路喝一杯挺舒服的，你偏好手冲还是拿铁？",
                fitScore: 92,
                angle: "松弛自然，顺手抛出低压力二选一",
                segments: [],
                backTranslation: ""
            ),
            ReplyCandidate(
                text: "可以呀，我下班过去大概七点，看你那边方便几点",
                fitScore: 89,
                angle: "稳妥接话，交代节奏不显得急促",
                segments: [],
                backTranslation: ""
            )
        ]
        return PipelineResponse(
            mode: .screenshotReply,
            contextSummary: "对方：Hey, wanna grab coffee Thursday evening?",
            judge: judge,
            activeTone: "自然接话",
            candidates: candidates,
            scenarioPackId: BuiltInScenarioPacks.idFriends
        )
    }

    // MARK: - 1. Keyboard 8-State Visual & Interaction Regression (375pt iPhone SE, Light & Dark)

    func testKeyboardAll8StatesLightAndDarkAt375pt() {
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let suffix = (style == .dark) ? "dark" : "light"
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            let (_, kb, _) = makeHostedKeyboard(
                width: 375,
                screenHeight: 667,
                style: style,
                hasFullAccess: true,
                needsSwitchKey: true,
                proxy: proxy
            )

            // --- State 1: Idle ---
            kb.debugSetIdle()
            let pill = kb.debugContextPillTitle
            XCTAssertEqual(pill, "日常朋友 · 通用", "Context pill must NEVER duplicate 通用 (got '\(pill)')")
            XCTAssertFalse(pill.contains("通用 · 通用"), "Context pill duplicated 通用: \(pill)")
            XCTAssertFalse(kb.debugNextKeyboardButton.isHidden, "iPhone SE must ALWAYS show globe switch button in Idle")
            XCTAssertEqual(kb.debugReturnButtonTitle, "发送", ".send returnKeyType must show 发送")
            assertNoLabelOverlap(in: kb.view, context: "Idle-\(suffix)")

            // Verify 2x2 grid & Voice panel are NOT clipped off the bottom of the scroll area
            let scrollBottom = kb.debugContentScrollView.frame.maxY
            let bottomBarTop = kb.debugBottomBarView.frame.minY
            XCTAssertLessThanOrEqual(scrollBottom, bottomBarTop + 1, "Content scroll view must not overlap bottom bar")
            let idleContentHeight = kb.debugContentStackView.frame.height
            XCTAssertLessThanOrEqual(idleContentHeight, kb.debugContentScrollView.frame.height + 2,
                                     "Idle 2x2 grid + Voice panel (\(idleContentHeight)pt) must fit without clipping in SE scroll area (\(kb.debugContentScrollView.frame.height)pt)")
            captureKeyboardPNG(kb, name: "keyboard_01_idle_\(suffix)")

            // --- State 2: Floating Toast (Error Red-on-White & Success Dark-on-White) ---
            let contentFrameBeforeToast = kb.debugContentStackView.frame
            kb.debugTriggerToast("暂未读取到截图或直播屏缓存，请先轻点背面截屏、开启直播，或点右上角「工具」里的读剪贴板。", isError: true)
            XCTAssertFalse(kb.debugToastContainerView.isHidden)
            XCTAssertEqual(kb.debugToastContainerView.alpha, 1.0, accuracy: 0.01)
            let errorBgAlpha = kb.debugToastContainerView.backgroundColor?.cgColor.alpha ?? 0
            XCTAssertEqual(errorBgAlpha, 1.0, accuracy: 0.01, "Error toast background MUST be 100% opaque")
            XCTAssertEqual(kb.debugToastTextLabel.textColor, UIColor.white, "Error toast text MUST be pure white")
            XCTAssertEqual(kb.debugContentStackView.frame, contentFrameBeforeToast,
                           "Floating Toast MUST NOT push down 2x2 grid or Voice panel!")
            captureKeyboardPNG(kb, name: "keyboard_02_toast_error_\(suffix)")

            kb.debugTriggerToast("已立即释放麦克风，顶部橙色条将自动消失", isError: false)
            let okBgAlpha = kb.debugToastContainerView.backgroundColor?.cgColor.alpha ?? 0
            XCTAssertEqual(okBgAlpha, 1.0, accuracy: 0.01, "Success toast background MUST be 100% opaque")
            XCTAssertEqual(kb.debugToastTextLabel.textColor, UIColor.white, "Success toast text MUST be pure white")
            captureKeyboardPNG(kb, name: "keyboard_02b_toast_notice_\(suffix)")

            // --- State 3: Loading ---
            let sample = makeSampleResultResponse()
            kb.debugSetLoading(status: "正在生成自然回复候选…", stagedJudge: sample.judge)
            assertNoLabelOverlap(in: kb.view, context: "Loading-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_03_loading_\(suffix)")

            // --- State 4: Result (Judge + Tone Switcher + Multi-line Candidate + BackTranslation + Refine) ---
            kb.debugSetResult(sample)
            XCTAssertFalse(kb.debugNextKeyboardButton.isHidden,
                           "iPhone SE MUST keep globe switch button visible in Result state!")
            assertNoLabelOverlap(in: kb.debugContentStackView, context: "Result-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_04_result_\(suffix)")

            // Tap Candidate 0 -> MUST insert ONLY English text, NEVER Chinese backTranslation!
            kb.debugTapCandidate(at: 0)
            XCTAssertEqual(proxy.insertedTexts.last, sample.candidates[0].text)
            XCTAssertFalse(proxy.buffer.contains("听起来不错"), "backTranslation MUST NEVER be inserted!")

            // Verify Undo, Backspace, Return, Clear
            kb.debugTapUndo()
            XCTAssertEqual(proxy.buffer, "", "Undo must remove the entire inserted candidate")
            kb.debugTapCandidate(at: 1)
            XCTAssertEqual(proxy.buffer, sample.candidates[1].text)
            kb.debugTapBackspace()
            XCTAssertEqual(proxy.buffer.count, sample.candidates[1].text.count - 1)
            kb.debugTapReturnKey()
            XCTAssertTrue(proxy.buffer.hasSuffix("\n"), "Return/Send key must insert newline")
            kb.debugTapClearInput()
            XCTAssertEqual(proxy.buffer, "", "Clear input must erase all text before cursor")

            // --- State 5: Ask AI ---
            kb.debugSetAskAi(turns: [
                (AskAiSession.roleUser, "对方说周四晚上想喝咖啡，怎么回显得自然不刻意？"),
                (AskAiSession.roleAssistant, "直接给个轻松时间点加低压力二选一就行，比如「周四晚上正好有空，你偏手冲还是拿铁？」")
            ])
            assertNoLabelOverlap(in: kb.debugContentStackView, context: "AskAI-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_05_ask_ai_\(suffix)")

            // --- State 6: Password Protection (isSecureTextEntry == true, Guideline 4.4.1) ---
            proxy.isSecureTextEntry = true
            kb.textDidChange(nil)
            kb.debugRefreshAll()
            XCTAssertFalse(kb.debugTopBarView.isUserInteractionEnabled, "Top bar must be disabled in password field")
            assertNoLabelOverlap(in: kb.view, context: "Password-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_06_password_guard_\(suffix)")
            proxy.isSecureTextEntry = false
            kb.textDidChange(nil)

            // --- State 7: No Full Access (hasFullAccess == false) ---
            kb.debugHasFullAccessOverride = false
            kb.debugSetIdle()
            XCTAssertFalse(kb.debugNextKeyboardButton.isHidden, "Globe must stay visible when Full Access is off")
            assertNoLabelOverlap(in: kb.view, context: "NoFullAccess-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_07_no_full_access_\(suffix)")
            kb.debugHasFullAccessOverride = true

            // --- State 8: Multiple returnKeyType Values ---
            kb.debugSetIdle()
            let expectedReturnMap: [(UIReturnKeyType, String)] = [
                (.send, "发送"),
                (.search, "搜索"),
                (.go, "前往"),
                (.default, "换行")
            ]
            for (keyType, expectedTitle) in expectedReturnMap {
                proxy.returnKeyType = keyType
                kb.textDidChange(nil)
                kb.debugRefreshAll()
                XCTAssertEqual(kb.debugReturnButtonTitle, expectedTitle,
                               "returnKeyType \(keyType.rawValue) should display \(expectedTitle)")
            }
            captureKeyboardPNG(kb, name: "keyboard_08_return_default_\(suffix)")
        }
    }

    func testKeyboardFullScreenDeviceHidesGlobeKey() {
        let proxy = MockTextDocumentProxy()
        let (_, kb, _) = makeHostedKeyboard(
            width: 402,
            screenHeight: 874,
            style: .light,
            hasFullAccess: true,
            needsSwitchKey: false,
            proxy: proxy
        )
        kb.debugSetIdle()
        XCTAssertTrue(kb.debugNextKeyboardButton.isHidden, "Dynamic Island / Face ID devices must hide in-keyboard globe key")
        captureKeyboardPNG(kb, name: "keyboard_09_fullscreen_402pt_light")
    }

    func testKeyboardHoldToTalk5VisualStatesAndGestureDecisionsAt375pt() {
        let store = CueKeySharedStore()
        defer {
            store.saveBackgroundVoiceState(BackgroundVoiceState(status: .idle, mode: .polish, consumed: true), notify: false)
        }
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let suffix = (style == .dark) ? "dark" : "light"
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            let (_, kb, _) = makeHostedKeyboard(
                width: 375,
                screenHeight: 667,
                style: style,
                hasFullAccess: true,
                needsSwitchKey: true,
                proxy: proxy
            )

            // 1. Channel Offline Activate Prompt State
            kb.debugSetVoiceChannelState(online: false, keepAliveEnabled: true, idleTimeoutSeconds: 60)
            XCTAssertTrue(kb.debugVoicePrimaryText.contains("激活"))
            assertNoLabelOverlap(in: kb.view, context: "VoiceOffline-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_v116_01_channel_offline_\(suffix)")

            // 2. Channel Online Ready Hold-to-Talk State (with 60s auto mic-off + one-tap 关麦 button)
            kb.debugSetVoiceChannelState(online: true, keepAliveEnabled: true, idleTimeoutSeconds: 60)
            XCTAssertTrue(kb.debugVoicePrimaryText.contains("按住说话"))
            XCTAssertTrue(kb.debugVoiceSubText.contains("60秒"))
            assertNoLabelOverlap(in: kb.view, context: "VoiceReady-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_v116_02_channel_ready_\(suffix)")

            // 3. Active Holding & Recording State
            kb.debugSimulateVoiceTouchDown()
            XCTAssertTrue(kb.debugVoicePrimaryText.contains("松开结束"))
            assertNoLabelOverlap(in: kb.view, context: "VoiceRecording-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_v116_03_holding_recording_\(suffix)")

            // 4. Slide-Up >= 60pt Red Cancel Zone State
            kb.debugSimulateVoiceDragUp(points: 72)
            XCTAssertTrue(kb.debugVoicePrimaryText.contains("取消录音"))
            assertNoLabelOverlap(in: kb.view, context: "VoiceCancelZone-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_v116_04_slide_up_cancel_\(suffix)")

            // Slide back down < 60pt restores recording state
            kb.debugSimulateVoiceDragUp(points: 20)
            XCTAssertTrue(kb.debugVoicePrimaryText.contains("松开结束"))

            // Slide up again and release -> emits .slideUpCancel (zero ASR/LLM tokens!)
            let cancelExp = expectation(description: "voiceRequestCancel posted-\(suffix)")
            let cancelToken = CueKeyDarwinNotifier.shared.observe(.voiceRequestCancel) {
                cancelExp.fulfill()
            }
            kb.debugSimulateVoiceDragUp(points: 80)
            let slideOutcome = kb.debugSimulateVoiceRelease(elapsedSeconds: 1.2)
            XCTAssertEqual(slideOutcome, .slideUpCancel)
            wait(for: [cancelExp], timeout: 2.0)
            cancelToken.invalidate()

            // Anti-accidental-tap < 350ms -> emits .tooShortCancel + Toast
            kb.debugSimulateVoiceTouchDown()
            let shortOutcome = kb.debugSimulateVoiceRelease(elapsedSeconds: 0.18)
            XCTAssertEqual(shortOutcome, .tooShortCancel)
            XCTAssertFalse(kb.debugToastContainerView.isHidden)
            XCTAssertTrue(kb.debugToastTextLabel.text?.contains("太短") == true)

            // Normal hold >= 350ms -> emits .commitStop and enters Processing Spinner state!
            let stopExp = expectation(description: "voiceRequestStop posted-\(suffix)")
            let stopToken = CueKeyDarwinNotifier.shared.observe(.voiceRequestStop) {
                stopExp.fulfill()
            }
            kb.debugSimulateVoiceTouchDown()
            let commitOutcome = kb.debugSimulateVoiceRelease(elapsedSeconds: 1.4)
            XCTAssertEqual(commitOutcome, .commitStop)
            XCTAssertTrue(kb.debugVoiceSpinnerAnimating, "Processing state MUST animate spinner")
            wait(for: [stopExp], timeout: 2.0)
            stopToken.invalidate()

            // 5. Processing State visual screenshot
            kb.debugSetVoiceProcessing(mode: .polish)
            XCTAssertTrue(kb.debugVoiceSpinnerAnimating)
            assertNoLabelOverlap(in: kb.view, context: "VoiceProcessing-\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_v116_05_processing_\(suffix)")

            // System .touchCancel fault tolerance: >= 500ms commits, < 500ms cancels
            kb.debugSetVoiceChannelState(online: true, keepAliveEnabled: true, idleTimeoutSeconds: 60)
            kb.debugSimulateVoiceTouchDown()
            XCTAssertEqual(kb.debugSimulateVoiceRelease(elapsedSeconds: 0.7, wasSystemCancelled: true), .commitStop)
            kb.debugSetVoiceChannelState(online: true, keepAliveEnabled: true, idleTimeoutSeconds: 60)
            kb.debugSimulateVoiceTouchDown()
            XCTAssertEqual(kb.debugSimulateVoiceRelease(elapsedSeconds: 0.25, wasSystemCancelled: true), .systemCancel)
        }
    }

    // MARK: - 2. Real iOS Simulator Runtime: App Group Atomic IPC + Darwin Notification

    func testSimulatorAppGroupAtomicIPCAndDarwinNotifications() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKeySimIPC-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = "chat.jiaqi.cuekey.sim.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CueKeySharedStore(userDefaults: defaults, keychainFallback: nil, ipcDirectory: tempDir)

        // Concurrent atomic writes/reads
        let group = DispatchGroup()
        let q = DispatchQueue.global(qos: .userInitiated)
        for i in 0..<50 {
            group.enter()
            q.async {
                let cache = SharedScreenshotCache(transcript: "[对方] 并发消息 \(i)", detectedContactName: "林晚", totalCharCount: 8)
                store.saveScreenshotCache(cache, notify: false)
                _ = store.loadScreenshotCache()
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 5.0), .success)
        XCTAssertNotNil(store.loadScreenshotCache())

        // Darwin notification end-to-end delivery on iOS Simulator
        for event in [CueKeyDarwinEvent.screenshotUpdated, .liveSnapshotUpdated, .voiceStateChanged, .voiceRequestCancel, .voiceRequestShutdown] {
            let exp = expectation(description: "Darwin \(event.rawValue)")
            let token = CueKeyDarwinNotifier.shared.observe(event) { exp.fulfill() }
            CueKeyDarwinNotifier.shared.post(event)
            wait(for: [exp], timeout: 2.0)
            token.invalidate()
        }
    }

    // MARK: - 3. Real iOS Simulator Vision OCR + AnalyzeScreenshotIntent (PNG & HEIC + Single-Side Chat)

    private func renderSyntheticChatScreenshot(formatUTI: CFString) -> Data {
        let size = CGSize(width: 750, height: 1334)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            UIColor(white: 0.94, alpha: 1.0).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            // Top bar centered contact name
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 34),
                .foregroundColor: UIColor.black
            ]
            "林晚".draw(at: CGPoint(x: 340, y: 80), withAttributes: titleAttrs)

            // Left OTHER white chat bubble 1
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 90, y: 260, width: 460, height: 96), cornerRadius: 18).fill()
            let msgAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 32, weight: .medium),
                .foregroundColor: UIColor.black
            ]
            "周四晚上想去看展".draw(at: CGPoint(x: 118, y: 288), withAttributes: msgAttrs)

            // Left OTHER white chat bubble 2 (single-side text; right side could be an image with no text)
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 90, y: 390, width: 490, height: 96), cornerRadius: 18).fill()
            "你那边方便一起去吗".draw(at: CGPoint(x: 118, y: 418), withAttributes: msgAttrs)

            // Bottom input bar hint
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 120, y: 1210, width: 500, height: 76), cornerRadius: 14).fill()
            "按住 说话".draw(at: CGPoint(x: 295, y: 1228), withAttributes: [
                .font: UIFont.systemFont(ofSize: 28),
                .foregroundColor: UIColor.darkGray
            ])
        }

        let mutableData = NSMutableData()
        if let cgImage = image.cgImage,
           let dest = CGImageDestinationCreateWithData(mutableData, formatUTI, 1, nil) {
            CGImageDestinationAddImage(dest, cgImage, nil)
            if CGImageDestinationFinalize(dest), mutableData.length > 0 {
                return mutableData as Data
            }
        }
        return image.pngData() ?? Data()
    }

    func testSimulatorVisionOcrAndAnalyzeScreenshotIntentPngAndHeic() async throws {
        // 1. Test real Vision.framework OCR on synthesized PNG + single-side live chat gate
        let pngData = renderSyntheticChatScreenshot(formatUTI: UTType.png.identifier as CFString)
        XCTAssertFalse(pngData.isEmpty)

        let ocrLines = try VisionChatOcrEngine.recognizeLines(imageData: pngData)
        XCTAssertGreaterThanOrEqual(ocrLines.count, 2, "iOS Simulator Vision OCR must recognize chat lines")
        let parsed = ChatScreenshotLayoutParser.parse(ocrLines)
        XCTAssertTrue(parsed.hasLiveChatContent, "Single-sided chat screenshot MUST pass relaxed hasLiveChatContent gate")
        XCTAssertFalse(parsed.formattedTranscript.isEmpty)

        // 2. Test AnalyzeScreenshotIntent with IntentFile(data:) (PNG)
        let store = CueKeySharedStore()
        store.clearScreenshotCache()
        var intentPng = AnalyzeScreenshotIntent()
        intentPng.screenshot = IntentFile(data: pngData, filename: "chat.png", type: .png)
        _ = try await intentPng.perform()
        let savedFromPng = store.loadScreenshotCache()
        XCTAssertNotNil(savedFromPng, "AnalyzeScreenshotIntent must write SharedScreenshotCache from PNG IntentFile")
        XCTAssertGreaterThan(savedFromPng?.totalCharCount ?? 0, 4)

        // 3. Test AnalyzeScreenshotIntent with fileURL fallback (HEIC / PNG file on disk)
        let heicData = renderSyntheticChatScreenshot(formatUTI: UTType.heic.identifier as CFString)
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("cuekey-sim-shot-\(UUID().uuidString).heic")
        try heicData.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        store.clearScreenshotCache()
        var intentFileURL = AnalyzeScreenshotIntent()
        intentFileURL.screenshot = IntentFile(fileURL: fileURL)
        _ = try await intentFileURL.perform()
        let savedFromURL = store.loadScreenshotCache()
        XCTAssertNotNil(savedFromURL, "AnalyzeScreenshotIntent must decode IntentFile(fileURL:) fallback")
        XCTAssertGreaterThan(savedFromURL?.totalCharCount ?? 0, 4)
    }

    // MARK: - 4. Real iOS Simulator BackgroundVoiceBridge, VoiceRelayManager & 20ms VAD

    func testSimulatorVoiceZeroKeepAliveDefaultImmediateReleaseAndVad() {
        let store = CueKeySharedStore()
        let cfg = AiConfig()
        XCTAssertTrue(cfg.enableBackgroundVoiceKeepAlive, "v1.1.6 enableBackgroundVoiceKeepAlive MUST default to true")
        XCTAssertEqual(cfg.voiceIdleTimeoutSeconds, 60, "v1.1.6 default idle timeout MUST be 60s")
        store.saveConfig(cfg)

        // Iron Law 1: Initializing BackgroundVoiceBridge & VoiceRelayManager must NOT touch audio hardware or activate channel
        let bridge = BackgroundVoiceBridge(sharedStore: store)
        XCTAssertFalse(bridge.isChannelActive)
        XCTAssertEqual(bridge.activeSessionStatus, .idle)

        // Verify voiceRequestCancel Darwin IPC discards buffer cleanly with ZERO ASR/LLM calls
        let prevCancels = bridge.cancelledSessionCount
        bridge.handleDarwinCancelRequest()
        XCTAssertEqual(bridge.cancelledSessionCount, prevCancels + 1)
        XCTAssertFalse(bridge.isChannelActive)

        // When keep-alive is explicitly disabled, activateChannel MUST stay inactive!
        var disabledCfg = cfg
        disabledCfg.enableBackgroundVoiceKeepAlive = false
        store.saveConfig(disabledCfg)
        bridge.activateChannel(preferredMode: .polish)
        XCTAssertFalse(bridge.isChannelActive, "activateChannel must refuse to stay active when keep-alive is disabled")

        // Deactivate & VoiceRelayManager cancel must be safe, idempotent, and leave session inactive
        bridge.deactivateChannel(reason: "QA 释放校验")
        XCTAssertFalse(bridge.isChannelActive)
        XCTAssertEqual(bridge.idleRemainingSeconds, 0)

        let relay = VoiceRelayManager()
        XCTAssertEqual(relay.stage, .idle)
        relay.cancel()
        XCTAssertEqual(relay.stage, .idle)

        // Verify 20ms PCM VAD silence gate on iOS runtime
        let silencePcm = Data(count: 16_000)
        XCTAssertFalse(VoiceActivityDetector.analyzePcmSpeechEnergy(pcmBytes: silencePcm).hasEffectiveSpeech)

        // Iron Law 2 & 3: Absolute 60s deadline never extended by heartbeat + keyboard hide 10s shutdown
        let t0 = Date(timeIntervalSince1970: 1_767_200_000)
        var machine = BackgroundVoiceLifecycleMachine()
        machine.activate(now: t0, keepAliveEnabled: true, idleTimeoutSeconds: 60)
        let deadline = machine.idleDeadline
        XCTAssertEqual(machine.evaluateTick(now: t0.addingTimeInterval(35)), .keepAlive(remainingSeconds: 25))
        XCTAssertEqual(machine.idleDeadline, deadline)
        if case .shutdown = machine.evaluateTick(now: t0.addingTimeInterval(60)) {
            // Expected
        } else {
            XCTFail("60s absolute deadline must trigger .shutdown")
        }

        // Verify legacy backup JSON without enableBackgroundVoiceKeepAlive / voiceIdleTimeoutSeconds decodes cleanly as true / 60s
        let legacyJson = #"{"schemaVersion":1,"apiKeysExcluded":true,"config":{"baseUrl":"https://api.siliconflow.cn/v1","appLanguage":"ZH_CN"},"selfProfile":{},"personas":[{"id":"p1","name":"朋友","relationshipStage":"熟人","preferencesAndTaboos":"","myPositioning":"自然"}],"activePersonaId":"__generic__","scenarioPacks":[{"id":"friends","name":"日常朋友"}],"activeScenarioPackId":"friends"}"#
        let parsedBackup = try? LocalBackupCodec.parseFromJson(legacyJson).get()
        XCTAssertNotNil(parsedBackup)
        XCTAssertEqual(parsedBackup?.config.enableBackgroundVoiceKeepAlive, true)
        XCTAssertEqual(parsedBackup?.config.voiceIdleTimeoutSeconds, 60)
    }

    // MARK: - 5. Live SiliconFlow End-to-End Integration (Only runs if local key file exists)

    private func loadLocalSimulatorSiliconFlowKey() -> String? {
        if let envKey = ProcessInfo.processInfo.environment["CUEKEY_SIM_SILICONFLOW_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            return envKey
        }
        let path: String
        if let envPath = ProcessInfo.processInfo.environment["CUEKEY_SIM_SILICONFLOW_KEY_FILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            path = envPath
        } else if let hostHome = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !hostHome.isEmpty {
            path = URL(fileURLWithPath: hostHome).appendingPathComponent(".config/cuekey-sim/siliconflow.key").path
        } else {
            path = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/cuekey-sim/siliconflow.key").path
        }
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func testSimulatorLiveSiliconFlowEndToEndPipeline() async throws {
        guard let apiKey = loadLocalSimulatorSiliconFlowKey() else {
            throw XCTSkip("Local simulator SiliconFlow key not present; skipping live API E2E test.")
        }

        let client = AiApiClient()
        let pipeline = JudgeDraftPipeline(gateway: client)
        var config = AiConfig()
        config.baseUrl = AiConfig.defaultSiliconFlowBaseUrl
        // Use fast Qwen3-30B-A3B-Instruct-2507 (with DeepSeek fallback) for reliable low-latency Simulator E2E
        config.textModel = AiConfig.defaultFallbackTextModel
        config.fallbackTextModel = AiConfig.defaultTextModel
        config.disableThinking = true
        config.appLanguage = .zhCN
        config.replyLanguage = .auto

        // 1. Live Connectivity Check
        let conn = await client.testConnection(config: config, apiKey: apiKey)
        XCTAssertTrue(conn.success, "Live SiliconFlow connectivity check failed: \(conn.message)")

        // 2. Real Screenshot PNG -> Vision OCR -> Live SiliconFlow Judge + Draft -> Real 375pt Keyboard Render
        let pngData = renderSyntheticChatScreenshot(formatUTI: UTType.png.identifier as CFString)
        let ocrLines = try VisionChatOcrEngine.recognizeLines(imageData: pngData)
        let parsed = ChatScreenshotLayoutParser.parse(ocrLines)
        XCTAssertFalse(parsed.formattedTranscript.isEmpty)

        var judgeCallbackFired = false
        let liveResponse = try await pipeline.execute(
            mode: .screenshotReply,
            contextText: parsed.formattedTranscript,
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            config: config,
            apiKey: apiKey,
            selfProfile: SelfProfile(facts: "在上海工作，平时喜欢咖啡和看展", styleAndTaboos: "简短自然口语", strictNoFabrication: true),
            scenarioPack: BuiltInScenarioPacks.friends,
            onJudgeReady: { _ in judgeCallbackFired = true }
        )
        XCTAssertTrue(judgeCallbackFired)
        XCTAssertFalse(liveResponse.judge.intent.isEmpty)
        XCTAssertGreaterThanOrEqual(liveResponse.candidates.count, 1)
        for cand in liveResponse.candidates {
            XCTAssertFalse(cand.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            // De-AI check: informal friends scenario strips trailing Chinese full stop '。'
            XCTAssertFalse(cand.text.hasSuffix("。"), "Friends candidate should not end with stiff Chinese period: \(cand.text)")
        }

        // Render REAL live SiliconFlow response inside 375pt KeyboardViewController and verify zero overlap!
        let proxy = MockTextDocumentProxy()
        proxy.returnKeyType = .send
        let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)
        kb.debugSetResult(liveResponse)
        assertNoLabelOverlap(in: kb.debugContentStackView, context: "LiveSiliconFlowResult")
        captureKeyboardPNG(kb, name: "keyboard_10_live_siliconflow_result_light")

        kb.debugTapCandidate(at: 0)
        XCTAssertEqual(proxy.buffer, liveResponse.candidates[0].text)

        // 3. Live SiliconFlow Cloud ASR (if synthesized speech WAV exists) + First-Person Voice Polish
        let speechWavURL = screenshotOutputDir.appendingPathComponent("test_speech.wav")
        var spokenTextForPolish = "跟他说我明天下午三点以后都有空，看他方便几点喝杯咖啡"
        if let speechWav = try? Data(contentsOf: speechWavURL), speechWav.count > WavEncoder.headerSizeBytes {
            let pcmOnly = WavEncoder.extractPcm16FromWav(speechWav)
            let vad = VoiceActivityDetector.analyzePcmSpeechEnergy(pcmBytes: pcmOnly)
            XCTAssertTrue(vad.hasEffectiveSpeech, "Synthesized speech sample must pass 20ms PCM VAD")
            let asrResult = await client.transcribeAudio(wavBytes: speechWav, config: config, apiKey: apiKey)
            let transcript = try asrResult.get()
            XCTAssertFalse(transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Live SiliconFlow ASR returned empty transcript")
            spokenTextForPolish = transcript
        }

        let polishResp = try await pipeline.executeVoicePolish(
            spokenNativeThought: spokenTextForPolish,
            chatContext: parsed.formattedTranscript,
            existingJudge: liveResponse.judge,
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            activeToneName: nil,
            config: config,
            apiKey: apiKey,
            selfProfile: SelfProfile(),
            scenarioPack: BuiltInScenarioPacks.friends
        )
        XCTAssertGreaterThanOrEqual(polishResp.candidates.count, 1)
        XCTAssertFalse(polishResp.candidates[0].text.isEmpty)

        // 4. Live SiliconFlow Ask AI Multi-turn
        let askSession = AskAiSession()
        askSession.addUserTurn("帮我想一句简短自然的看展约人开场白，不超过20字", sourceTag: "输入框")
        let messages = askSession.buildRequestMessages(selfProfile: SelfProfile(), replyLanguage: .zh)
        let answer = try await client.chatCompletionMessages(
            config: config,
            apiKey: apiKey,
            messages: messages,
            temperature: 0.4,
            maxTokens: 200
        )
        XCTAssertFalse(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        askSession.addAssistantTurn(answer)
        kb.debugSetAskAi(turns: askSession.history().map { ($0.role, $0.content) })
        assertNoLabelOverlap(in: kb.debugContentStackView, context: "LiveSiliconFlowAskAI")
        captureKeyboardPNG(kb, name: "keyboard_11_live_siliconflow_ask_ai_light")
    }

    func testBundledShortcutExistsAndIsAppleSignedAEA() throws {
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "CueKeyAnalyzeScreenshot", withExtension: "shortcut"),
            "CueKeyAnalyzeScreenshot.shortcut must be bundled in CueKeyApp"
        )
        let data = try Data(contentsOf: url)
        XCTAssertGreaterThan(data.count, 10_000, "Signed shortcut should be >10KB")
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "AEA1", "Bundled shortcut must be Apple-signed AEA1")
    }

    func testKeyboardScreenshotCacheFeedbackAndToastVisual() {
        let store = CueKeySharedStore()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let transcript = "[对方] 周末要不要去美术馆看新展\n[我] 可以啊，周六下午有空"
        let cache = SharedScreenshotCache(
            transcript: transcript,
            detectedContactName: "林溪",
            timestamps: ["23:30"],
            totalCharCount: transcript.count,
            looksLikeImageHeavy: false,
            isGroupChat: false,
            capturedAtEpochMs: nowMs,
            sourceLabel: "Shortcuts"
        )
        store.saveScreenshotCache(cache, notify: false)

        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let suffix = style == .dark ? "dark" : "light"
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: style, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)
            // First capture idle tile with dynamic fresh cache subtitle (no toast overlay)
            captureKeyboardPNG(kb, name: "keyboard_12a_screenshot_tile_\(suffix)")
            kb.debugSimulateScreenshotDarwinArrival(animated: false)
            kb.view.layoutIfNeeded()
            assertNoLabelOverlap(in: kb.debugContentStackView, context: "ScreenshotToast_\(suffix)")

            var allTexts: [String] = []
            func walkLabels(_ v: UIView) {
                guard !v.isHidden, v.alpha > 0.01 else { return }
                if let lbl = v as? UILabel, let t = lbl.text, !t.isEmpty {
                    allTexts.append(t)
                }
                for sub in v.subviews { walkLabels(sub) }
            }
            walkLabels(kb.view)
            XCTAssertTrue(
                allTexts.contains(where: { $0.contains("已静默读屏") && $0.contains("点击读截图即可研判") }),
                "Expected fresh screenshot toast in \(suffix); got \(allTexts)"
            )
            XCTAssertTrue(
                allTexts.contains(where: { $0.contains("字(") && ($0.contains("林溪") || $0.contains("点击研判")) }),
                "Expected dynamic screenshot cache tile subtitle in \(suffix); got \(allTexts)"
            )
            captureKeyboardPNG(kb, name: "keyboard_12b_screenshot_toast_\(suffix)")
        }
    }

    // MARK: - 11. Cross-Conversation Anti-Leakage (documentIdentifier Switch + Consumed / >60s Screenshot Guard)

    func testKeyboardDocumentSwitchClearsResultAndBlocksCrossChatOrExpiredScreenshot() {
        let store = CueKeySharedStore()
        store.clearScreenshotCache()
        store.clearScreenshotConsumption()

        // Ensure a persona matching Chat A contact ("林溪") exists so we can verify auto-unbind on switch
        let personaA = PersonaProfile(
            id: "persona_linxi",
            name: "林溪",
            relationshipStage: "好友",
            preferencesAndTaboos: "轻松随意",
            myPositioning: "自然真诚",
            scenarioId: BuiltInScenarioPacks.idFriends
        )
        store.savePersonas([personaA])
        store.saveActivePersonaId(PersonaProfile.genericId)

        let docA = UUID()
        let docB = UUID()
        let proxy = MockTextDocumentProxy()
        proxy.documentIdentifier = docA
        proxy.returnKeyType = .send

        let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)

        // 1. Chat A: screenshot captured & consumed in docA, result rendered, persona auto-bound to 林溪
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let chatACache = SharedScreenshotCache(
            transcript: "[对方] 昨晚加班到这么晚，辛苦啦",
            detectedContactName: "林溪",
            totalCharCount: 14,
            capturedAtEpochMs: nowMs
        )
        store.saveScreenshotCache(chatACache, notify: false)
        kb.debugMarkScreenshotConsumedInCurrentDocument(contactName: "林溪")
        kb.debugApplyContactAutoBinding(detectedName: "林溪")
        XCTAssertEqual(kb.debugActivePersonaId, personaA.id)

        let chatAResponse = makeSampleResultResponse()
        kb.debugSetResult(chatAResponse)
        XCTAssertFalse(kb.debugIsPanelIdle)

        // 2. Switch WeChat dialog to Chat B (产品评审群): documentIdentifier changes!
        proxy.documentIdentifier = docB
        kb.textDidChange(nil)
        kb.view.layoutIfNeeded()

        // Panel MUST reset cleanly to .idle, old Chat A candidates GONE, auto-bound persona reverted to generic!
        XCTAssertTrue(kb.debugIsPanelIdle, "Switching documentIdentifier must immediately clear old .result back to .idle")
        XCTAssertEqual(kb.debugActivePersonaId, PersonaProfile.genericId, "Auto-bound persona from Chat A must unbind back to generic in Chat B")

        // 3. Tapping "读截图 / 直播屏" in Chat B must NOT reuse Chat A's consumed screenshot!
        kb.debugTriggerReadShortcutOrLive()
        XCTAssertTrue(kb.debugIsPanelIdle, "Must stay idle and refuse to run pipeline on Chat A's already-consumed screenshot")
        XCTAssertEqual(kb.debugCurrentToastText, "缓存为上一对话的旧截图，请轻点背面重新截取当前屏幕")

        // 4. Stale (>60s) screenshot cache must be blocked with explicit expiry toast
        let staleCache = SharedScreenshotCache(
            transcript: "[对方] 很久以前的旧消息",
            detectedContactName: "旧群聊",
            totalCharCount: 10,
            capturedAtEpochMs: nowMs - 95_000
        )
        store.saveScreenshotCache(staleCache, notify: false)
        kb.debugTriggerReadShortcutOrLive()
        XCTAssertTrue(kb.debugIsPanelIdle)
        XCTAssertEqual(kb.debugCurrentToastText, "上次截图已超过 1 分钟，请先轻点背面重新截屏当前对话")

        // 5. Brand-new screenshot taken in Chat B ("产品评审群") arrives while viewing an old result ->
        //    clears old result, shows green toast naming 产品评审群, and unlocks Chat B!
        kb.debugSetResult(chatAResponse)
        let chatBCache = SharedScreenshotCache(
            transcript: "[对方] 方案看完了 说说想法",
            detectedContactName: "产品评审群",
            totalCharCount: 10,
            capturedAtEpochMs: nowMs + 2_000
        )
        store.saveScreenshotCache(chatBCache, notify: false)
        kb.debugSimulateScreenshotDarwinArrival(animated: false)
        XCTAssertTrue(kb.debugIsPanelIdle, "Brand-new screenshot arrival must clear any stale .result")
        XCTAssertTrue(kb.debugCurrentToastText?.contains("产品评审群") == true, "Expected green arrival toast naming new contact; got \(kb.debugCurrentToastText ?? "nil")")
        captureKeyboardPNG(kb, name: "keyboard_13_chat_b_fresh_toast_light")

        // Clean up test persona/cache
        store.savePersonas(PersonaProfile.defaults())
        store.saveActivePersonaId(PersonaProfile.genericId)
        store.clearScreenshotCache()
        store.clearScreenshotConsumption()
    }

    // MARK: - 10. Real Vision OCR Dual-Signal Bubble Color + Avatar Column (iPhone SE 375x667 WeChat Light/Dark/Grayscale)

    /// Synthesizes a 1:1 iPhone SE 3 (375x667 @2x = 750x1334) WeChat chat screenshot with desensitized text,
    /// exact WeChat Light/Dark colors, avatars on left/right rails, and wide multi-line SELF green bubbles
    /// reaching left ≈ 0.185..0.80 plus a 2-character left-aligned wrapped tail line ("看看").
    private func renderSyntheticWeChat375ptScreenshot(darkMode: Bool) -> Data {
        let size = CGSize(width: 375, height: 667)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvasColor = darkMode
            ? UIColor(red: 0x11 / 255.0, green: 0x11 / 255.0, blue: 0x11 / 255.0, alpha: 1)
            : UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let selfBubbleColor = darkMode
            ? UIColor(red: 0x3E / 255.0, green: 0xB5 / 255.0, blue: 0x75 / 255.0, alpha: 1)
            : UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let otherBubbleColor = darkMode
            ? UIColor(red: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2C / 255.0, alpha: 1)
            : UIColor.white
        let selfTextColor = darkMode ? UIColor(white: 0.06, alpha: 1) : UIColor(white: 0.08, alpha: 1)
        let otherTextColor = darkMode ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.08, alpha: 1)
        let headerTextColor = darkMode ? UIColor.white : UIColor.black

        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            canvasColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Top nav bar header (y: 36..58)
            let headerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
                .foregroundColor: headerTextColor
            ]
            NSString(string: "林溪").draw(at: CGPoint(x: 170, y: 40), withAttributes: headerAttrs)

            // Centered timestamp (y: 88..104)
            let tsAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12),
                .foregroundColor: UIColor.gray
            ]
            NSString(string: "下午 7:20").draw(at: CGPoint(x: 158, y: 88), withAttributes: tsAttrs)

            let bodyFont = UIFont.systemFont(ofSize: 16, weight: .regular)
            let selfAttrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: selfTextColor]
            let otherAttrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: otherTextColor]

            // 1. Wide multi-line SELF green bubble on right:
            //    Bubble rect x: 58..312 (0.155..0.832), text starts at x=70 (leftRatio ≈ 0.186) to x=300 (rightRatio ≈ 0.80)
            //    Right avatar square at x: 325..363 (0.867..0.968)
            let selfAvatarColor = UIColor(red: 0.25, green: 0.45, blue: 0.72, alpha: 1)
            let otherAvatarColor = UIColor(red: 0.78, green: 0.42, blue: 0.36, alpha: 1)

            let b1Rect = CGRect(x: 58, y: 128, width: 254, height: 68)
            selfBubbleColor.setFill()
            UIBezierPath(roundedRect: b1Rect, cornerRadius: 8).fill()
            selfAvatarColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 325, y: 128, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "今天还在港岛办公室赶项目 抽空").draw(at: CGPoint(x: 70, y: 138), withAttributes: selfAttrs)
            NSString(string: "看看").draw(at: CGPoint(x: 70, y: 164), withAttributes: selfAttrs)

            // 2. Wide OTHER white/dark-gray bubble on left:
            //    Bubble rect x: 60..308 (0.160..0.821), left avatar square at x: 12..50 (0.032..0.133)
            let b2Rect = CGRect(x: 60, y: 224, width: 248, height: 44)
            otherBubbleColor.setFill()
            UIBezierPath(roundedRect: b2Rect, cornerRadius: 8).fill()
            otherAvatarColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 224, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "太厉害啦，一个人当好几个人用").draw(at: CGPoint(x: 72, y: 235), withAttributes: otherAttrs)

            // 3. Second wide multi-line SELF green bubble on right:
            let b3Rect = CGRect(x: 58, y: 296, width: 254, height: 68)
            selfBubbleColor.setFill()
            UIBezierPath(roundedRect: b3Rect, cornerRadius: 8).fill()
            selfAvatarColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 325, y: 296, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "哈哈 一个人当几个人用 累也是真").draw(at: CGPoint(x: 70, y: 306), withAttributes: selfAttrs)
            NSString(string: "的").draw(at: CGPoint(x: 70, y: 332), withAttributes: selfAttrs)

            // Bottom input bar chrome
            let barColor = darkMode ? UIColor(white: 0.14, alpha: 1) : UIColor(white: 0.96, alpha: 1)
            barColor.setFill()
            cg.fill(CGRect(x: 0, y: 615, width: 375, height: 52))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 155, y: 632), withAttributes: tsAttrs)
        }
        return image.pngData() ?? Data()
    }

    func testWeChat375ptWideMultiLineSelfBubblePixelSamplingLightDarkAndGrayscale() async throws {
        // 1. Light mode (#EDEDED canvas, #95EC69 self green, #FFFFFF other white)
        let lightPng = renderSyntheticWeChat375ptScreenshot(darkMode: false)
        try? lightPng.write(to: screenshotOutputDir.appendingPathComponent("ocr_wechat_375pt_light.png"))

        let lightLines = try VisionChatOcrEngine.recognizeLines(imageData: lightPng, grayscale: false)
        let lightParsed = ChatScreenshotLayoutParser.parse(lightLines)

        let lightSelfLine = lightLines.first(where: { $0.text.contains("办公室") })
        let lightTailLine = lightLines.first(where: { $0.text == "看看" })
        let lightOtherLine = lightLines.first(where: { $0.text.contains("太厉害") })
        XCTAssertEqual(lightSelfLine?.pixelToneHint, .selfTint, "Light mode wide green line must be sampled as .selfTint")
        XCTAssertEqual(lightTailLine?.pixelToneHint, .selfTint, "Light mode 2-char wrapped tail inside green bubble must be .selfTint")
        XCTAssertEqual(lightOtherLine?.pixelToneHint, .otherTint, "Light mode white bubble must be sampled as .otherTint")

        let lightSelfMsgs = lightParsed.messages.filter { $0.speaker == .selfSpeaker }
        let lightOtherMsgs = lightParsed.messages.filter { $0.speaker == .other }
        XCTAssertTrue(
            lightSelfMsgs.contains(where: { $0.text.contains("港岛办公室") && $0.text.contains("看看") }),
            "Light mode SELF wide bubble + tail must merge into [我]; got \(lightParsed.formattedTranscript)"
        )
        XCTAssertTrue(
            lightSelfMsgs.contains(where: { $0.text.contains("累也是真的") || ($0.text.contains("一个人当几个人用") && $0.text.contains("累")) }),
            "Light mode second SELF wide bubble must belong to [我]; got \(lightParsed.formattedTranscript)"
        )
        XCTAssertFalse(
            lightOtherMsgs.contains(where: { $0.text.contains("办公室") || $0.text.contains("看看") }),
            "SELF office message must NEVER be inverted into [对方]!"
        )
        XCTAssertTrue(
            lightOtherMsgs.contains(where: { $0.text.contains("太厉害") }),
            "OTHER white bubble must remain [对方]; got \(lightParsed.formattedTranscript)"
        )

        // 2. Dark mode (#111111 canvas, #3EB575 self green, #2C2C2C other dark gray)
        let darkPng = renderSyntheticWeChat375ptScreenshot(darkMode: true)
        try? darkPng.write(to: screenshotOutputDir.appendingPathComponent("ocr_wechat_375pt_dark.png"))

        let darkLines = try VisionChatOcrEngine.recognizeLines(imageData: darkPng, grayscale: false)
        let darkParsed = ChatScreenshotLayoutParser.parse(darkLines)
        XCTAssertEqual(darkLines.first(where: { $0.text.contains("办公室") })?.pixelToneHint, .selfTint)
        XCTAssertEqual(darkLines.first(where: { $0.text.contains("太厉害") })?.pixelToneHint, .otherTint)
        XCTAssertTrue(
            darkParsed.messages.contains(where: { $0.speaker == .selfSpeaker && $0.text.contains("办公室") && $0.text.contains("看看") }),
            "Dark mode SELF wide bubble + tail must belong to [我]; got \(darkParsed.formattedTranscript)"
        )
        XCTAssertTrue(
            darkParsed.messages.contains(where: { $0.speaker == .other && $0.text.contains("太厉害") }),
            "Dark mode OTHER bubble must belong to [对方]; got \(darkParsed.formattedTranscript)"
        )

        // 3. Grayscale fallback mode (Signal B avatar column + bubble continuation)
        let grayLines = try VisionChatOcrEngine.recognizeLines(imageData: lightPng, grayscale: true)
        let grayParsed = ChatScreenshotLayoutParser.parse(grayLines)
        XCTAssertEqual(grayLines.first(where: { $0.text.contains("办公室") })?.pixelToneHint, .selfTint, "Grayscale Signal B right avatar column must detect .selfTint")
        XCTAssertEqual(grayLines.first(where: { $0.text.contains("太厉害") })?.pixelToneHint, .otherTint, "Grayscale Signal B left avatar column must detect .otherTint")
        XCTAssertTrue(
            grayParsed.messages.contains(where: { $0.speaker == .selfSpeaker && $0.text.contains("办公室") && $0.text.contains("看看") }),
            "Grayscale fallback must still attribute wide SELF bubble + tail to [我]; got \(grayParsed.formattedTranscript)"
        )

        // 4. Optional live SiliconFlow Judge verification (when simulator key is present):
        //    Confirm real Judge model reads [我] vs [对方] accurately and does NOT claim the other person is in the office.
        guard let apiKey = ProcessInfo.processInfo.environment["CUEKEY_SIM_SILICONFLOW_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            return
        }
        let client = AiApiClient()
        let pipeline = JudgeDraftPipeline(gateway: client)
        var config = AiConfig()
        config.baseUrl = AiConfig.defaultSiliconFlowBaseUrl
        config.textModel = AiConfig.defaultTextModel
        config.fallbackTextModel = AiConfig.defaultFallbackTextModel
        config.disableThinking = true

        let liveResp = try await pipeline.execute(
            mode: .screenshotReply,
            contextText: lightParsed.formattedTranscript,
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            config: config,
            apiKey: apiKey,
            selfProfile: SelfProfile(facts: "在港岛办公室工作", styleAndTaboos: "自然口语", strictNoFabrication: true),
            scenarioPack: BuiltInScenarioPacks.friends
        )
        let judgeJoined = "\(liveResp.judge.intent) \(liveResp.judge.subtext) \(liveResp.judge.riskReason)"
        XCTAssertFalse(
            judgeJoined.contains("她在港岛办公室") || judgeJoined.contains("他在港岛办公室") || judgeJoined.contains("对方在港岛办公室"),
            "Live Judge inverted speaker attribution: \(judgeJoined)"
        )
    }

    // MARK: - 12. Real iOS Extension Nil ObjC documentIdentifier Crash Regression

    /// Mimics real iOS `UIInputViewController` keyboard extension runtime where ObjC
    /// `UITextDocumentProxy.documentIdentifier` returns `nil` despite UIKit's `nonnull` header annotation.
    private final class NilDocumentIdProxy: NSObject, UITextDocumentProxy {
        private static let installNilImp: Void = {
            let sel = NSSelectorFromString("documentIdentifier")
            let block: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
            let imp = imp_implementationWithBlock(block)
            class_replaceMethod(NilDocumentIdProxy.self, sel, imp, "@@:")
        }()

        override init() {
            _ = Self.installNilImp
            super.init()
        }

        var documentContextBeforeInput: String? { nil }
        var documentContextAfterInput: String? { nil }
        var selectedText: String? { nil }
        var documentInputMode: UITextInputMode? { nil }
        var documentIdentifier: UUID = UUID()
        var hasText: Bool { false }
        var isSecureTextEntry: Bool = false
        var returnKeyType: UIReturnKeyType = .default
        var textContentType: UITextContentType? = nil
        var keyboardType: UIKeyboardType = .default
        func adjustTextPosition(byCharacterOffset offset: Int) {}
        func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
        func unmarkText() {}
        func insertText(_ text: String) {}
        func deleteBackward() {}
    }

    func testKeyboardSurvivesNilObjCDocumentIdentifierAcrossFullLifecycle() {
        let proxy = NilDocumentIdProxy()
        let kb = KeyboardViewController()
        kb.debugHasFullAccessOverride = true
        kb.debugNeedsInputModeSwitchKeyOverride = true
        kb.debugTextDocumentProxyOverride = proxy

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = kb
        window.makeKeyAndVisible()
        kb.view.layoutIfNeeded()

        // Must NEVER trap in UUID._unconditionallyBridgeFromObjectiveC(nil) across any lifecycle hook!
        kb.viewWillAppear(false)
        kb.textWillChange(nil)
        kb.textDidChange(nil)
        kb.debugTriggerReadShortcutOrLive()
        kb.debugSimulateScreenshotDarwinArrival(animated: false)
        XCTAssertTrue(kb.debugIsPanelIdle)
    }

    // MARK: - 13. v1.1.10 WeChat Group Pinned Banner + Wide SELF Quote Box + Self-Last Perspective + Punctuation

    /// Synthesizes a desensitized 1:1 iPhone SE 3 (375x667 @2x) WeChat group-chat screenshot:
    /// top pinned group announcement banner ending in "...", wide right green SELF bubble,
    /// and WeChat light-gray attached reply quote box directly beneath the SELF bubble.
    private func renderSyntheticWeChatGroupSelfOnlyScreenshot() -> Data {
        let size = CGSize(width: 375, height: 667)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvasColor = UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let selfBubbleColor = UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let quoteBoxColor = UIColor(red: 0xE2 / 255.0, green: 0xE2 / 255.0, blue: 0xE2 / 255.0, alpha: 1)
        let bannerColor = UIColor.white
        let darkText = UIColor(white: 0.08, alpha: 1)
        let quoteText = UIColor(white: 0.36, alpha: 1)

        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            canvasColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Top nav bar header (y: 38..60)
            let headerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: UIColor.black
            ]
            NSString(string: "Slow Productivity Lab (19)").draw(at: CGPoint(x: 82, y: 40), withAttributes: headerAttrs)

            // Pinned group announcement banner directly below nav bar (y: 74..112)
            bannerColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 10, y: 74, width: 355, height: 38), cornerRadius: 8).fill()
            let bannerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13.5, weight: .regular),
                .foregroundColor: UIColor(white: 0.22, alpha: 1)
            ]
            NSString(string: "Alex: hello 各位小伙伴～！ 我想了想，还是需...").draw(at: CGPoint(x: 24, y: 84), withAttributes: bannerAttrs)

            // Wide right green SELF bubble (x: 58..312, y: 152..246) + right avatar (x: 325..363)
            selfBubbleColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 58, y: 152, width: 254, height: 94), cornerRadius: 8).fill()
            UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 325, y: 152, width: 38, height: 38), cornerRadius: 6).fill()

            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16, weight: .regular),
                .foregroundColor: darkText
            ]
            NSString(string: "昨天睡着了，不知道在打什么了").draw(at: CGPoint(x: 70, y: 162), withAttributes: bodyAttrs)
            NSString(string: "开发者账号没有认证被封了").draw(at: CGPoint(x: 70, y: 188), withAttributes: bodyAttrs)
            NSString(string: "要重新注册一个").draw(at: CGPoint(x: 70, y: 214), withAttributes: bodyAttrs)

            // Attached light-gray quote box directly below SELF green bubble (x: 58..312, y: 252..294)
            quoteBoxColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 58, y: 252, width: 254, height: 42), cornerRadius: 6).fill()
            let quoteAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: quoteText
            ]
            NSString(string: "Alex：另外还有应用商店账号被限制的问题").draw(at: CGPoint(x: 68, y: 264), withAttributes: quoteAttrs)

            // Bottom input bar
            UIColor(white: 0.96, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 615, width: 375, height: 52))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 155, y: 632), withAttributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: UIColor.gray
            ])
        }
        return image.pngData() ?? Data()
    }

    func testWeChatGroupPinnedBannerQuoteBoxSelfOnlyAndLivePunctuation() async throws {
        let png = renderSyntheticWeChatGroupSelfOnlyScreenshot()
        try? png.write(to: screenshotOutputDir.appendingPathComponent("ocr_wechat_group_self_only_quote.png"))

        let lines = try VisionChatOcrEngine.recognizeLines(imageData: png, grayscale: false)
        let parsed = ChatScreenshotLayoutParser.parse(lines)

        XCTAssertTrue(parsed.isGroupChat, "Expected group chat detection; got \(parsed.formattedTranscript)")
        XCTAssertFalse(
            parsed.formattedTranscript.contains("各位小伙伴"),
            "Pinned group announcement banner must NOT leak into transcript; got \(parsed.formattedTranscript)"
        )
        XCTAssertTrue(
            parsed.messages.filter { $0.speaker == .other }.isEmpty,
            "Attached gray quote box under SELF bubble must NOT become an [对方] message; got \(parsed.formattedTranscript)"
        )
        XCTAssertEqual(parsed.messages.last?.speaker, .selfSpeaker)
        XCTAssertTrue(
            parsed.messages.last?.text.contains("（引用：") == true,
            "Attached gray quote box must merge into [我] with （引用：...）; got \(parsed.formattedTranscript)"
        )
        XCTAssertEqual(
            PromptBuilder.analyzeLastSpeakerState(contextText: parsed.formattedTranscript, mode: .screenshotReply),
            .selfOnly
        )

        // Render keyboard Judge card with isLastMessageFromSelf == true and verify zero layout overlap
        let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true)
        let selfLastResp = PipelineResponse(
            mode: .screenshotReply,
            contextSummary: "截图研判：[我] 昨天睡着了…",
            judge: JudgeResult(
                intent: "日常吐槽",
                confidence: 0.92,
                subtext: "你刚在群里同步完账号被封的事，目前群友还没接话",
                risk: 1,
                riskReason: "避免连续刷屏，给个轻松收尾或留白即可",
                pacing: "适度留白",
                recommendedTones: ["自然接话", "轻松幽默"],
                isLastMessageFromSelf: true
            ),
            activeTone: "自然接话",
            candidates: [
                ReplyCandidate(text: "先吐槽到这，有踩过同款坑的朋友欢迎支招", fitScore: 95, angle: "抛个轻话口"),
                ReplyCandidate(text: "算了，当积累经验，重新折腾一遍吧", fitScore: 90, angle: "轻自嘲收尾"),
                ReplyCandidate(text: "顺便问下，大家最近新号认证顺不顺利？", fitScore: 86, angle: "顺手问一句")
            ],
            scenarioPackId: BuiltInScenarioPacks.idFriends
        )
        kb.debugSetResult(selfLastResp)
        kb.view.layoutIfNeeded()
        assertNoLabelOverlap(in: kb.view, context: "self_last_judge_light")
        captureKeyboardPNG(kb, name: "keyboard_14_self_last_judge_light")

        // Live SiliconFlow E2E checks (when local simulator key is injected by scripts/sim_qa.sh)
        guard let apiKey = ProcessInfo.processInfo.environment["CUEKEY_SIM_SILICONFLOW_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            return
        }
        let client = AiApiClient()
        let pipeline = JudgeDraftPipeline(gateway: client)
        var config = AiConfig()
        config.baseUrl = AiConfig.defaultSiliconFlowBaseUrl
        config.textModel = AiConfig.defaultTextModel
        config.fallbackTextModel = AiConfig.defaultFallbackTextModel
        config.disableThinking = true

        // A. Live Self-Only perspective check: must stay first-person "me", NEVER bystander consolation!
        let selfProfile = SelfProfile(
            facts: "独立开发者",
            styleAndTaboos: "自然口语",
            strictNoFabrication: true,
            displayName: "Alex"
        )
        let liveSelfResp = try await pipeline.execute(
            mode: .screenshotReply,
            contextText: parsed.formattedTranscript,
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            config: config,
            apiKey: apiKey,
            selfProfile: selfProfile,
            scenarioPack: BuiltInScenarioPacks.friends
        )
        XCTAssertTrue(liveSelfResp.judge.isLastMessageFromSelf)
        let forbiddenBystanderPhrases = [
            "这也太糟心了", "账号还找得回来吗", "你账号", "你的账号", "辛苦了", "抱抱", "别太难过", "太难了", "安慰"
        ]
        for candidate in liveSelfResp.candidates {
            for bad in forbiddenBystanderPhrases {
                XCTAssertFalse(
                    candidate.text.contains(bad),
                    "Live Self-Only candidate broke first-person perspective with bystander phrase '\(bad)': \(candidate.text)"
                )
            }
        }

        // B. Live Multi-Clause Chinese Voice Polish punctuation check: must include real Chinese commas/punctuation!
        let voiceResp = try await pipeline.executeVoicePolish(
            spokenNativeThought: "昨天睡着了不知道在打什么了开发者账号没有认证被封了要重新注册一个",
            chatContext: "",
            existingJudge: nil,
            persona: .generic,
            tones: BuiltInScenarioPacks.friends.tones,
            activeToneName: "自然接话",
            config: config,
            apiKey: apiKey,
            selfProfile: selfProfile,
            scenarioPack: BuiltInScenarioPacks.friends
        )
        let topPolished = voiceResp.candidates.first?.text ?? ""
        XCTAssertTrue(
            topPolished.contains("，") || topPolished.contains("。") || topPolished.contains("？") || topPolished.contains("！"),
            "Voice polish on multi-clause Chinese speech must include natural Chinese punctuation; got: \(topPolished)"
        )
        let spaceChunks = topPolished.components(separatedBy: " ").filter { !$0.isEmpty }
        XCTAssertLessThan(
            spaceChunks.count,
            3,
            "Voice polish must NOT replace Chinese commas with spaces across 3+ clauses; got: \(topPolished)"
        )
    }

    // MARK: - 14. v1.1.11 Collapsible Quick Symbol & Numeric Bar (375pt Light/Dark + 402pt + Undo Preservation)

    private func assertBottomBarLayoutClean(kb: KeyboardViewController, expectedWidth: CGFloat, expectGlobeVisible: Bool, context: String) {
        kb.view.setNeedsLayout()
        kb.view.layoutIfNeeded()
        let bar = kb.debugBottomBarView
        let barFrame = bar.convert(bar.bounds, to: kb.view)
        XCTAssertGreaterThanOrEqual(barFrame.minX, 0, "\(context): bottom bar minX < 0")
        XCTAssertLessThanOrEqual(barFrame.maxX, expectedWidth + 0.5, "\(context): bottom bar overflows width \(expectedWidth)")

        var visibleButtons: [UIButton] = []
        func collectButtons(_ v: UIView) {
            if let btn = v as? UIButton, !btn.isHidden {
                visibleButtons.append(btn)
                return
            }
            for sub in v.subviews { collectButtons(sub) }
        }
        collectButtons(bar)

        let expectedCount = expectGlobeVisible ? 7 : 6
        XCTAssertEqual(visibleButtons.count, expectedCount, "\(context): expected \(expectedCount) visible bottom bar keys")
        XCTAssertEqual(kb.debugNextKeyboardButton.isHidden, !expectGlobeVisible, "\(context): globe visibility mismatch")

        let frames = visibleButtons.map { $0.convert($0.bounds, to: kb.view) }
        for (idx, f) in frames.enumerated() {
            XCTAssertGreaterThanOrEqual(f.width, 34, "\(context): bottom button[\(idx)] too narrow (\(f.width)pt)")
            XCTAssertGreaterThanOrEqual(f.height, 34, "\(context): bottom button[\(idx)] too short (\(f.height)pt)")
            XCTAssertGreaterThanOrEqual(f.minX, 0, "\(context): bottom button[\(idx)] clipped left")
            XCTAssertLessThanOrEqual(f.maxX, expectedWidth + 0.5, "\(context): bottom button[\(idx)] clipped right")
        }
        for i in 0..<frames.count {
            for j in (i + 1)..<frames.count {
                let inter = frames[i].intersection(frames[j])
                XCTAssertTrue(
                    inter.isNull || inter.width <= 0.5 || inter.height <= 0.5,
                    "\(context): bottom bar buttons \(i) and \(j) overlap: \(frames[i]) vs \(frames[j])"
                )
            }
        }
    }

    func testQuickSymbolBarExpandCollapseNumericUndoPreservationAndZeroOverlapAt375ptAnd402pt() {
        // 1. iPhone SE 3 (375x667) Light Mode — Idle + Result + Ask AI + Undo Preservation
        let (_, kbLight, proxyLight) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true)
        XCTAssertFalse(kbLight.debugIsQuickSymbolBarExpanded, "Quick symbol bar must be collapsed by default")
        XCTAssertTrue(kbLight.debugQuickSymbolBarContainer.isHidden)
        let collapsedHeight = kbLight.view.bounds.height
        assertBottomBarLayoutClean(kb: kbLight, expectedWidth: 375, expectGlobeVisible: true, context: "se_light_collapsed")

        // Expand @符 symbol bar in Idle state
        kbLight.debugTapQuickSymbolToggle()
        XCTAssertTrue(kbLight.debugIsQuickSymbolBarExpanded)
        XCTAssertFalse(kbLight.debugQuickSymbolBarContainer.isHidden)
        XCTAssertEqual(kbLight.debugQuickSymbolMode, .symbols)
        XCTAssertGreaterThan(kbLight.view.bounds.height, collapsedHeight + 30, "Expanding quick symbol bar must grow keyboard height cleanly")
        XCTAssertEqual(kbLight.debugQuickSymbolButtons.count, QuickSymbolCatalog.items.count)
        for btn in kbLight.debugQuickSymbolButtons {
            XCTAssertGreaterThanOrEqual(btn.bounds.width, 35.5, "Quick symbol key \(btn.accessibilityIdentifier ?? "") width too small")
            XCTAssertGreaterThanOrEqual(btn.bounds.height, 29, "Quick symbol key height too small")
        }
        assertBottomBarLayoutClean(kb: kbLight, expectedWidth: 375, expectGlobeVisible: true, context: "se_light_symbols_idle")
        assertNoLabelOverlap(in: kbLight.view, context: "se_light_symbols_idle")
        captureKeyboardPNG(kbLight, name: "keyboard_15a_quick_symbols_idle_light")

        // Test Result state + Candidate insert + Quick Symbol commit preserving undo buffer + Numeric 123 mode
        kbLight.debugSetResult(makeSampleResultResponse())
        kbLight.debugTapCandidate(at: 0)
        XCTAssertEqual(kbLight.debugUndoStackDepth, 1, "Candidate insert must push onto undo stack")

        kbLight.debugTapQuickSymbol(id: "at")
        kbLight.debugTapQuickSymbol(id: "comma_zh")
        XCTAssertEqual(proxyLight.insertedTexts.suffix(2), ["@", "，"])
        XCTAssertEqual(kbLight.debugUndoStackDepth, 1, "Quick symbol taps must preserve existing candidate undo stack")

        // Toggle to 123 numeric mode in Result state
        kbLight.debugTapQuickSymbolMode()
        XCTAssertEqual(kbLight.debugQuickSymbolMode, .numeric)
        XCTAssertEqual(kbLight.debugQuickSymbolButtons.count, QuickSymbolCatalog.numericItems.count)
        kbLight.debugTapQuickSymbol(id: "num_1")
        kbLight.debugTapQuickSymbol(id: "num_space")
        XCTAssertEqual(proxyLight.insertedTexts.suffix(2), ["1", " "])
        XCTAssertEqual(kbLight.debugUndoStackDepth, 1, "Numeric quick symbol taps must preserve candidate undo stack")
        assertBottomBarLayoutClean(kb: kbLight, expectedWidth: 375, expectGlobeVisible: true, context: "se_light_numeric_result")
        assertNoLabelOverlap(in: kbLight.view, context: "se_light_numeric_result")
        captureKeyboardPNG(kbLight, name: "keyboard_15c_quick_numeric_result_light")

        // Verify Ask AI state with expanded bar has zero overlap
        kbLight.debugSetAskAi(turns: [
            (role: AskAiSession.roleUser, text: "怎么写一段礼貌的婉拒"),
            (role: AskAiSession.roleAssistant, text: "这周安排满了，改天再约。")
        ])
        assertNoLabelOverlap(in: kbLight.view, context: "se_light_symbols_ask_ai")

        // Collapse back -> height returns to collapsed height
        kbLight.debugTapQuickSymbolToggle()
        XCTAssertFalse(kbLight.debugIsQuickSymbolBarExpanded)
        XCTAssertTrue(kbLight.debugQuickSymbolBarContainer.isHidden)
        XCTAssertEqual(kbLight.view.bounds.height, collapsedHeight, accuracy: 1.0)

        // 2. iPhone SE 3 (375x667) Dark Mode — Expanded @符 bar
        let (_, kbDark, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .dark, hasFullAccess: true, needsSwitchKey: true)
        kbDark.debugTapQuickSymbolToggle()
        assertBottomBarLayoutClean(kb: kbDark, expectedWidth: 375, expectGlobeVisible: true, context: "se_dark_symbols_idle")
        assertNoLabelOverlap(in: kbDark.view, context: "se_dark_symbols_idle")
        captureKeyboardPNG(kbDark, name: "keyboard_15b_quick_symbols_idle_dark")

        // 3. Full-Screen iPhone 17 Pro (402pt width, needsInputModeSwitchKey == false) — Globe hidden, 6 bottom keys stretch cleanly
        let (_, kb402, _) = makeHostedKeyboard(width: 402, screenHeight: 874, style: .light, hasFullAccess: true, needsSwitchKey: false)
        kb402.debugTapQuickSymbolToggle()
        assertBottomBarLayoutClean(kb: kb402, expectedWidth: 402, expectGlobeVisible: false, context: "pro_402pt_symbols_idle")
        assertNoLabelOverlap(in: kb402.view, context: "pro_402pt_symbols_idle")
        captureKeyboardPNG(kb402, name: "keyboard_15d_quick_symbols_402pt_light")

        // 4. Works locally with hasFullAccess == false AND in isSecureTextEntry password field (zero network)
        let proxyNoAccess = MockTextDocumentProxy()
        let (_, kbNoAccess, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: false, needsSwitchKey: true, proxy: proxyNoAccess)
        kbNoAccess.debugTapQuickSymbolToggle()
        kbNoAccess.debugTapQuickSymbol(id: "at")
        XCTAssertEqual(proxyNoAccess.insertedTexts, ["@"], "Quick symbol bar must work locally when Full Access is OFF")

        proxyNoAccess.isSecureTextEntry = true
        kbNoAccess.textDidChange(nil)
        kbNoAccess.debugTapQuickSymbol(id: "question_zh")
        XCTAssertEqual(proxyNoAccess.insertedTexts, ["@", "？"], "Quick symbol bar must work safely for local input in password fields")
    }

    // MARK: - 15. v1.1.12 Industry 4-Layer Anti-Regression Gate
    //   Layer 1: Combinatorial State Matrix + Recursive Geometry Clipping/Overlap Invariant
    //   Layer 2: Deterministic 200-Step Finite State Machine Random Walk (seed = 20261230)
    //   Layer 3: Adversarial OCR Golden Corpus (8 Dirty Real-World Scenarios)

    private struct SplitMix64: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// Recursive geometry & clipping invariant verifier across the entire keyboard view hierarchy.
    /// Fails immediately if ANY critical interactive element, live banner, voice panel, quick symbol bar,
    /// or bottom bar key is clipped by even 1pt, overlaps a sibling, or falls below minimum tap height.
    private func assertNoClippingOrOverlap(
        in kb: KeyboardViewController,
        requireFullVerticalFit: Bool,
        context: String
    ) {
        kb.view.setNeedsLayout()
        kb.view.layoutIfNeeded()
        let rootBounds = kb.view.bounds
        XCTAssertGreaterThan(rootBounds.width, 300, "\(context): invalid keyboard width \(rootBounds.width)")
        XCTAssertGreaterThanOrEqual(rootBounds.height, 290, "\(context): invalid keyboard height \(rootBounds.height)")

        // 1. Fixed chrome bars must stay 100% inside rootBounds
        let topFrame = kb.debugTopBarView.convert(kb.debugTopBarView.bounds, to: kb.view)
        let bottomFrame = kb.debugBottomBarView.convert(kb.debugBottomBarView.bounds, to: kb.view)
        XCTAssertGreaterThanOrEqual(topFrame.minY, -0.5, "\(context): topBar clipped top")
        XCTAssertLessThanOrEqual(bottomFrame.maxY, rootBounds.height + 0.5, "\(context): bottomBar clipped bottom (\(bottomFrame.maxY) > \(rootBounds.height))")
        XCTAssertLessThanOrEqual(bottomFrame.maxX, rootBounds.width + 0.5, "\(context): bottomBar clipped right")

        if kb.debugIsQuickSymbolBarExpanded {
            let symFrame = kb.debugQuickSymbolBarContainer.convert(kb.debugQuickSymbolBarContainer.bounds, to: kb.view)
            XCTAssertFalse(kb.debugQuickSymbolBarContainer.isHidden, "\(context): expanded quickSymbolBar must not be hidden")
            XCTAssertGreaterThanOrEqual(symFrame.minX, -0.5, "\(context): quickSymbolBar clipped left")
            XCTAssertLessThanOrEqual(symFrame.maxX, rootBounds.width + 0.5, "\(context): quickSymbolBar clipped right")
            XCTAssertLessThanOrEqual(symFrame.maxY, bottomFrame.minY + 0.5, "\(context): quickSymbolBar overlaps bottomBar")
        }

        // 2. When visible, live banner must stay compact (<= 54pt) and 100% inside rootBounds
        if let liveBanner = kb.debugCurrentLiveBannerView, liveBanner.superview != nil, !liveBanner.isHidden {
            let lf = liveBanner.convert(liveBanner.bounds, to: kb.view)
            XCTAssertLessThanOrEqual(lf.height, 54.0, "\(context): liveBanner too tall (\(lf.height)pt > 54pt)")
            XCTAssertGreaterThanOrEqual(lf.minX, -0.5, "\(context): liveBanner clipped left")
            XCTAssertLessThanOrEqual(lf.maxX, rootBounds.width + 0.5, "\(context): liveBanner clipped right")
            XCTAssertGreaterThanOrEqual(lf.minY, topFrame.maxY - 0.5, "\(context): liveBanner overlaps topBar")
            XCTAssertLessThanOrEqual(lf.maxY, bottomFrame.minY + 0.5, "\(context): liveBanner clipped bottom")
        }

        // 3. In full-fit modes (Idle / Loading / PasswordShield), the entire contentScrollView
        //    including the bottom Voice Hero panel MUST fit vertically with ZERO clipping (Bug 2 guard!)
        if requireFullVerticalFit {
            let scroll = kb.debugContentScrollView
            XCTAssertLessThanOrEqual(
                scroll.contentSize.height,
                scroll.bounds.height + 1.5,
                "\(context): contentScrollView overflows vertically (content=\(scroll.contentSize.height)pt > viewport=\(scroll.bounds.height)pt)"
            )
            if let voicePanel = kb.debugCurrentVoicePanelView, voicePanel.superview != nil, !voicePanel.isHidden {
                let vf = voicePanel.convert(voicePanel.bounds, to: kb.view)
                XCTAssertGreaterThanOrEqual(vf.minY, topFrame.maxY - 0.5, "\(context): voicePanel clipped top")
                XCTAssertLessThanOrEqual(
                    vf.maxY,
                    rootBounds.height + 0.5,
                    "\(context): voicePanel clipped off bottom (\(vf.maxY) > \(rootBounds.height))"
                )
                let upperChromeBottom = kb.debugIsQuickSymbolBarExpanded
                    ? kb.debugQuickSymbolBarContainer.convert(kb.debugQuickSymbolBarContainer.bounds, to: kb.view).minY
                    : bottomFrame.minY
                XCTAssertLessThanOrEqual(
                    vf.maxY,
                    upperChromeBottom + 1.0,
                    "\(context): voicePanel overlaps lower bar (\(vf.maxY) > \(upperChromeBottom))"
                )
                XCTAssertGreaterThanOrEqual(vf.height, 42.0, "\(context): voicePanel compressed too small (\(vf.height)pt)")
            }
        }

        // 4. Recursive check across all visible containers: sibling interactive controls never overlap,
        //    and horizontal bounds stay strictly inside rootBounds (skipping horizontally scrollable UIScrollViews).
        func inspectTree(_ parent: UIView, insideHorizontalScroll: Bool) {
            guard !parent.isHidden && parent.alpha > 0.01 else { return }
            let isHScroll = insideHorizontalScroll || (parent is UIScrollView && parent !== kb.debugContentScrollView)

            var directControls: [(UIView, CGRect)] = []
            for sub in parent.subviews {
                guard !sub.isHidden && sub.alpha > 0.01 else { continue }
                if sub === kb.debugToastContainerView { continue } // intentional floating overlay
                let f = sub.convert(sub.bounds, to: kb.view)
                if f.width <= 0.5 || f.height <= 0.5 { continue }

                if let ctrl = sub as? UIControl, !(ctrl is UIPasteControl) {
                    directControls.append((ctrl, f))
                    if !isHScroll {
                        XCTAssertGreaterThanOrEqual(f.minX, -0.5, "\(context): control clipped left (\(f))")
                        XCTAssertLessThanOrEqual(f.maxX, rootBounds.width + 0.5, "\(context): control clipped right (\(f))")
                        if requireFullVerticalFit {
                            XCTAssertGreaterThanOrEqual(f.minY, -0.5, "\(context): control clipped top (\(f))")
                            XCTAssertLessThanOrEqual(f.maxY, rootBounds.height + 0.5, "\(context): control clipped bottom (\(f))")
                        }
                    }
                }
                inspectTree(sub, insideHorizontalScroll: isHScroll)
            }

            for i in 0..<directControls.count {
                for j in (i + 1)..<directControls.count {
                    let inter = directControls[i].1.intersection(directControls[j].1)
                    XCTAssertTrue(
                        inter.isNull || inter.width <= 1.0 || inter.height <= 1.0,
                        "\(context): sibling interactive controls overlap: \(directControls[i].1) vs \(directControls[j].1)"
                    )
                }
            }
        }
        inspectTree(kb.view, insideHorizontalScroll: false)

        // 5. Verify zero visible UILabel overlap across entire keyboard (excluding intentional opaque floating Toast)
        assertNoLabelOverlap(in: kb.view, ignoring: kb.debugToastContainerView, context: context)
    }

    func testLayer1CombinatorialStateMatrixNoClippingOrOverlap() {
        enum LiveMatrixMode: String, CaseIterable { case liveOff, liveActive, liveStoppedStale }
        enum SymbolMatrixMode: String, CaseIterable { case collapsed, symbolsExpanded, numericExpanded }
        enum PanelMatrixMode: String, CaseIterable { case idle, loading, result, askAi, passwordShield }

        let store = CueKeySharedStore()
        defer { store.saveLiveScreenSnapshot(LiveScreenSnapshot(isBroadcasting: false, heartbeatAtEpochMs: 0), notify: false) }

        let deviceConfigs: [(width: CGFloat, height: CGFloat, style: UIUserInterfaceStyle, needsSwitch: Bool, compact: Bool, tag: String)] = [
            (375, 667, .light, true, true, "se375_light"),
            (375, 667, .dark, true, true, "se375_dark"),
            (402, 874, .light, false, false, "pro402_light"),
            (440, 956, .light, false, false, "promax440_light"),
            (440, 956, .dark, false, false, "promax440_dark")
        ]

        var verifiedStates = 0
        let sampleResp = makeSampleResultResponse()

        for dev in deviceConfigs {
            for fullAccess in [true, false] {
                let proxy = MockTextDocumentProxy()
                proxy.returnKeyType = .send
                let (_, kb, _) = makeHostedKeyboard(
                    width: dev.width,
                    screenHeight: dev.height,
                    style: dev.style,
                    hasFullAccess: fullAccess,
                    needsSwitchKey: dev.needsSwitch,
                    proxy: proxy
                )
                kb.debugCompactScreenOverride = dev.compact

                // Part A: Full 3x3 Idle Matrix (LiveMode x SymbolMode) — every combo MUST fit 100% vertically!
                for liveMode in LiveMatrixMode.allCases {
                    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                    switch liveMode {
                    case .liveOff:
                        store.saveLiveScreenSnapshot(LiveScreenSnapshot(isBroadcasting: false, heartbeatAtEpochMs: 0, recentOtherMessages: []), notify: false)
                    case .liveActive:
                        store.saveLiveScreenSnapshot(LiveScreenSnapshot(
                            isBroadcasting: true,
                            heartbeatAtEpochMs: nowMs,
                            updatedAtEpochMs: nowMs + 1000,
                            detectedContactName: "林溪",
                            formattedTranscript: "[对方] 嗯嗯，那我睡了，你也早点休息",
                            recentOtherMessages: ["今天忙不忙", "嗯嗯，那我睡了，你也早点休息"]
                        ), notify: false)
                    case .liveStoppedStale:
                        // Stopped broadcast with leftover messages — Bug 1 MUST keep liveBanner 100% hidden!
                        store.saveLiveScreenSnapshot(LiveScreenSnapshot(
                            isBroadcasting: false,
                            heartbeatAtEpochMs: nowMs - 60_000,
                            updatedAtEpochMs: nowMs - 60_000,
                            detectedContactName: "旧群聊",
                            formattedTranscript: "[对方] 旧消息",
                            recentOtherMessages: ["旧消息1", "旧消息2", "旧消息3"]
                        ), notify: false)
                    }
                    kb.debugResetSuppressedLiveBanner()

                    for symMode in SymbolMatrixMode.allCases {
                        // Sync quick symbol bar to target mode
                        let wantExpanded = (symMode != .collapsed)
                        if kb.debugIsQuickSymbolBarExpanded != wantExpanded {
                            kb.debugTapQuickSymbolToggle()
                        }
                        if symMode == .symbolsExpanded && kb.debugQuickSymbolMode != .symbols {
                            kb.debugTapQuickSymbolMode()
                        } else if symMode == .numericExpanded && kb.debugQuickSymbolMode != .numeric {
                            kb.debugTapQuickSymbolMode()
                        }

                        proxy.isSecureTextEntry = false
                        kb.debugSetIdle(hideToast: true)
                        let ctx = "\(dev.tag)_fa\(fullAccess)_\(liveMode.rawValue)_\(symMode.rawValue)_idle"

                        // Bug 1 invariant: liveBanner shown ONLY for liveActive!
                        XCTAssertEqual(
                            kb.debugIsLiveBannerVisible,
                            liveMode == .liveActive,
                            "\(ctx): liveBanner visibility mismatch (expected \(liveMode == .liveActive))"
                        )

                        // Bug 2 invariant: ZERO vertical or horizontal clipping across entire stack!
                        assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: ctx)
                        assertBottomBarLayoutClean(kb: kb, expectedWidth: dev.width, expectGlobeVisible: dev.needsSwitch, context: ctx)
                        verifiedStates += 1

                        // Capture visual regression screenshots for critical stacked SE 375pt & Pro Max 440pt states
                        if dev.tag == "se375_light" && fullAccess && liveMode == .liveActive && symMode == .symbolsExpanded {
                            captureKeyboardPNG(kb, name: "matrix_01_se375_live_active_symbols_light")
                        } else if dev.tag == "se375_light" && !fullAccess && liveMode == .liveActive && symMode == .symbolsExpanded {
                            captureKeyboardPNG(kb, name: "matrix_02_se375_live_active_no_access_symbols_light")
                        } else if dev.tag == "se375_light" && fullAccess && liveMode == .liveStoppedStale && symMode == .collapsed {
                            captureKeyboardPNG(kb, name: "matrix_03_se375_live_stopped_stale_hidden_light")
                        } else if dev.tag == "se375_dark" && fullAccess && liveMode == .liveActive && symMode == .numericExpanded {
                            captureKeyboardPNG(kb, name: "matrix_04_se375_live_active_numeric_dark")
                        } else if dev.tag == "promax440_light" && fullAccess && liveMode == .liveOff && symMode == .collapsed {
                            captureKeyboardPNG(kb, name: "promax440_01_idle_light")
                        } else if dev.tag == "promax440_dark" && fullAccess && liveMode == .liveOff && symMode == .collapsed {
                            captureKeyboardPNG(kb, name: "promax440_02_idle_dark")
                        } else if dev.tag == "promax440_light" && fullAccess && liveMode == .liveActive && symMode == .symbolsExpanded {
                            captureKeyboardPNG(kb, name: "promax440_03_live_symbols_light")
                        } else if dev.tag == "promax440_dark" && fullAccess && liveMode == .liveActive && symMode == .numericExpanded {
                            captureKeyboardPNG(kb, name: "promax440_04_live_numeric_dark")
                        }
                    }
                }

                // Part B: Loading / Result / AskAI / PasswordShield x SymbolMode
                store.saveLiveScreenSnapshot(LiveScreenSnapshot(isBroadcasting: false, heartbeatAtEpochMs: 0), notify: false)
                for symMode in SymbolMatrixMode.allCases {
                    let wantExpanded = (symMode != .collapsed)
                    if kb.debugIsQuickSymbolBarExpanded != wantExpanded {
                        kb.debugTapQuickSymbolToggle()
                    }
                    if symMode == .symbolsExpanded && kb.debugQuickSymbolMode != .symbols {
                        kb.debugTapQuickSymbolMode()
                    } else if symMode == .numericExpanded && kb.debugQuickSymbolMode != .numeric {
                        kb.debugTapQuickSymbolMode()
                    }

                    for panelMode in [PanelMatrixMode.loading, .result, .askAi, .passwordShield] {
                        let ctx = "\(dev.tag)_fa\(fullAccess)_\(symMode.rawValue)_\(panelMode.rawValue)"
                        switch panelMode {
                        case .loading:
                            proxy.isSecureTextEntry = false
                            kb.debugSetLoading(status: "正在研判局势与风险…")
                            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: ctx)
                        case .result:
                            proxy.isSecureTextEntry = false
                            kb.debugSetResult(sampleResp)
                            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: false, context: ctx)
                            if dev.tag == "promax440_light" && fullAccess && symMode == .collapsed {
                                captureKeyboardPNG(kb, name: "promax440_05_result_light")
                            }
                        case .askAi:
                            proxy.isSecureTextEntry = false
                            kb.debugSetAskAi(turns: [
                                (role: AskAiSession.roleUser, text: "帮我润色一句委婉拒绝"),
                                (role: AskAiSession.roleAssistant, text: "这周安排有点满，咱们下周再约。")
                            ])
                            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: false, context: ctx)
                        case .passwordShield:
                            proxy.isSecureTextEntry = true
                            kb.textDidChange(nil)
                            kb.debugRefreshAll()
                            XCTAssertFalse(kb.debugIsLiveBannerVisible, "\(ctx): liveBanner must NEVER show in password shield")
                            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: ctx)
                        case .idle:
                            break
                        }
                        assertBottomBarLayoutClean(kb: kb, expectedWidth: dev.width, expectGlobeVisible: dev.needsSwitch, context: ctx)
                        verifiedStates += 1
                    }
                }
            }
        }

        XCTAssertGreaterThanOrEqual(verifiedStates, 200, "Combinatorial matrix must verify >= 200 combined states including 440pt Pro Max; got \(verifiedStates)")
    }

    func testLayer2Deterministic200StepFsmRandomWalk() {
        let store = CueKeySharedStore()
        defer {
            store.saveLiveScreenSnapshot(LiveScreenSnapshot(isBroadcasting: false, heartbeatAtEpochMs: 0), notify: false)
            store.clearScreenshotCache()
            store.clearScreenshotConsumption()
        }

        let proxy = MockTextDocumentProxy()
        proxy.returnKeyType = .send
        let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)
        kb.debugCompactScreenOverride = true

        var rng = SplitMix64(seed: 20261230)
        var currentPanelIsFullFit = true
        var lastDocSwitchMs: Int64 = 0
        var lastSnapshotWasActive = false
        var lastSnapshotUpdatedMs: Int64 = 0
        var sampleResp = makeSampleResultResponse()

        for step in 1...200 {
            let op = Int(rng.next() % 13)
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000) + Int64(step) * 500
            let stepTag = "fsm_step_\(step)_op\(op)"

            switch op {
            case 0:
                // Switch conversation/app via new documentIdentifier (plus periodic ObjC nil documentIdentifier transition)
                if step % 10 == 0 {
                    let nilProxy = NilDocumentIdProxy()
                    kb.debugTextDocumentProxyOverride = nilProxy
                    kb.textWillChange(nil)
                    kb.textDidChange(nil)
                    kb.debugTextDocumentProxyOverride = proxy
                }
                proxy.documentIdentifier = UUID()
                kb.textDidChange(nil)
                kb.view.layoutIfNeeded()
                lastDocSwitchMs = max(lastDocSwitchMs, nowMs)
                currentPanelIsFullFit = true
                // Invariant 4: switching documentIdentifier MUST clear stale result & live banner immediately!
                XCTAssertTrue(kb.debugIsPanelIdle, "\(stepTag): document switch must reset panel to .idle")
                XCTAssertFalse(kb.debugIsLiveBannerVisible, "\(stepTag): document switch must hide previous dialog's liveBanner")

            case 1:
                // Start / push fresh ReplayKit live broadcast frame
                let validMsg = "第\(step)步对方发来的新消息"
                let updated = max(nowMs, lastDocSwitchMs + 2000)
                store.saveLiveScreenSnapshot(LiveScreenSnapshot(
                    isBroadcasting: true,
                    heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
                    updatedAtEpochMs: updated,
                    detectedContactName: "林溪",
                    formattedTranscript: "[对方] \(validMsg)",
                    recentOtherMessages: [validMsg]
                ), notify: false)
                lastSnapshotWasActive = true
                lastSnapshotUpdatedMs = updated
                kb.debugTriggerLiveSnapshotDarwinArrival()

            case 2:
                // Stop ReplayKit broadcast cleanly (broadcastFinished)
                store.saveLiveScreenSnapshot(LiveScreenSnapshot(
                    isBroadcasting: false,
                    heartbeatAtEpochMs: 0,
                    updatedAtEpochMs: 0,
                    recentOtherMessages: []
                ), notify: false)
                lastSnapshotWasActive = false
                lastSnapshotUpdatedMs = 0
                kb.debugTriggerLiveSnapshotDarwinArrival()

            case 3:
                // Heartbeat expired (> 15s stale) while isBroadcasting flag was left true
                store.saveLiveScreenSnapshot(LiveScreenSnapshot(
                    isBroadcasting: true,
                    heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000) - 30_000,
                    updatedAtEpochMs: nowMs,
                    recentOtherMessages: ["过期消息"]
                ), notify: false)
                lastSnapshotWasActive = false
                kb.debugTriggerLiveSnapshotDarwinArrival()

            case 4:
                // Push noisy OCR shard ("小）") — MUST be filtered out so liveBanner never displays garbage
                let updated = max(nowMs, lastDocSwitchMs + 2000)
                store.saveLiveScreenSnapshot(LiveScreenSnapshot(
                    isBroadcasting: true,
                    heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
                    updatedAtEpochMs: updated,
                    recentOtherMessages: ["小）", "ZZZ"]
                ), notify: false)
                lastSnapshotWasActive = false
                kb.debugTriggerLiveSnapshotDarwinArrival()

            case 5:
                // Toggle collapsible quick symbol bar
                kb.debugTapQuickSymbolToggle()

            case 6:
                // Toggle 123 / @符 mode & commit a symbol preserving undo stack
                let depthBefore = kb.debugUndoStackDepth
                kb.debugTapQuickSymbolMode()
                if kb.debugQuickSymbolMode == .symbols {
                    kb.debugTapQuickSymbol(id: "at")
                } else {
                    kb.debugTapQuickSymbol(id: "num_1")
                }
                XCTAssertEqual(kb.debugUndoStackDepth, depthBefore, "\(stepTag): quick symbol must preserve undo depth")

            case 7:
                // Enter Result state (toast must auto-hide!)
                proxy.isSecureTextEntry = false
                sampleResp.judge.isLastMessageFromSelf = (step % 2 == 0)
                kb.debugSetResult(sampleResp)
                currentPanelIsFullFit = false

            case 8:
                // Enter Loading state (toast must auto-hide!)
                proxy.isSecureTextEntry = false
                kb.debugSetLoading(status: "正在研判局势与风险…")
                currentPanelIsFullFit = true

            case 9:
                // Enter Ask AI state (toast must auto-hide!)
                proxy.isSecureTextEntry = false
                kb.debugSetAskAi(turns: [(role: AskAiSession.roleUser, text: "测试提问\(step)")])
                currentPanelIsFullFit = false

            case 10:
                // Trigger floating Toast in Idle
                proxy.isSecureTextEntry = false
                kb.debugTriggerToast("第\(step)步提示信息", isError: step % 2 == 0)
                currentPanelIsFullFit = true

            case 11:
                // Toggle Password Shield (Guideline 4.4.1)
                proxy.isSecureTextEntry.toggle()
                kb.textDidChange(nil)
                kb.debugRefreshAll()
                if proxy.isSecureTextEntry {
                    currentPanelIsFullFit = true
                }

            default:
                // Deliver fresh shortcut screenshot + return to Idle
                proxy.isSecureTextEntry = false
                store.saveScreenshotCache(SharedScreenshotCache(
                    transcript: "[对方] 第\(step)步新截屏消息",
                    detectedContactName: "好友\(step % 5)",
                    totalCharCount: 12,
                    capturedAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000)
                ), notify: false)
                kb.debugSimulateScreenshotDarwinArrival(animated: false)
                currentPanelIsFullFit = true
            }

            // Global Invariants checked on EVERY SINGLE STEP of the 200-step random walk:
            let snap = store.loadLiveScreenSnapshot()
            let shouldAllowLiveBanner = !proxy.isSecureTextEntry &&
                kb.debugIsPanelIdle &&
                (snap?.isBroadcasting == true) &&
                (snap?.isHeartbeatAlive() == true) &&
                (snap?.latestOtherMessage != nil) &&
                lastSnapshotWasActive &&
                lastSnapshotUpdatedMs > lastDocSwitchMs

            if !shouldAllowLiveBanner {
                XCTAssertFalse(
                    kb.debugIsLiveBannerVisible,
                    "\(stepTag): Invariant 1 violated — stale/inactive/switched liveBanner remained visible!"
                )
            }

            if proxy.isSecureTextEntry || !kb.debugIsPanelIdle {
                XCTAssertNil(
                    kb.debugCurrentToastText,
                    "\(stepTag): Invariant 2 violated — floating toast leaked into non-idle or password shield state!"
                )
            }

            assertNoClippingOrOverlap(
                in: kb,
                requireFullVerticalFit: currentPanelIsFullFit || proxy.isSecureTextEntry,
                context: stepTag
            )
        }
    }

    /// Synthesizes Scenario 1 of the Adversarial Golden Corpus (Bug 3 real-world reproduction):
    /// OTHER bubble + sleep sticker ("晚安" + "ZZZ") + SELF image bubble containing a miniature
    /// dense mobile screenshot with tiny text ("小）", "Orca Mobile") + SELF green text bubble.
    private func renderAdversarialScreenshotInScreenshotPNG() -> Data {
        let size = CGSize(width: 375, height: 667)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvas = UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let green = UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let darkText = UIColor(white: 0.08, alpha: 1)

        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            canvas.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Nav bar
            NSString(string: "林溪").draw(at: CGPoint(x: 170, y: 40), withAttributes: [
                .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
                .foregroundColor: UIColor.black
            ])

            // 1. OTHER white bubble
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 60, y: 96, width: 240, height: 42), cornerRadius: 8).fill()
            UIColor(red: 0.78, green: 0.42, blue: 0.36, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 96, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "嗯嗯，那我睡了，你也早点休息").draw(at: CGPoint(x: 72, y: 108), withAttributes: [
                .font: UIFont.systemFont(ofSize: 15.5),
                .foregroundColor: darkText
            ])

            // 2. Sticker bubble with giant art text "晚安" + "ZZZ"
            UIColor(red: 0.99, green: 0.91, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 60, y: 150, width: 112, height: 96), cornerRadius: 12).fill()
            NSString(string: "晚安").draw(at: CGPoint(x: 72, y: 172), withAttributes: [
                .font: UIFont.systemFont(ofSize: 44, weight: .heavy),
                .foregroundColor: UIColor(red: 0.52, green: 0.28, blue: 0.14, alpha: 1)
            ])
            NSString(string: "ZZZ").draw(at: CGPoint(x: 138, y: 156), withAttributes: [
                .font: UIFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: UIColor.darkGray
            ])

            // 3. SELF sent a mobile screenshot image bubble (dense 7pt micro-text including "小）")
            UIColor(white: 0.98, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 196, y: 262, width: 116, height: 176), cornerRadius: 8).fill()
            UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 325, y: 262, width: 38, height: 38), cornerRadius: 6).fill()
            let microAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 7.0),
                .foregroundColor: UIColor(white: 0.18, alpha: 1)
            ]
            let microLines = [
                "Orca Mobile Workspace",
                "Worker Build 14 Status",
                "All 26 Tests Passed",
                "Deployment Pipeline OK",
                "小）",
                "Sync Completed 07:15",
                "Ready For Next Task"
            ]
            for (idx, line) in microLines.enumerated() {
                NSString(string: line).draw(at: CGPoint(x: 204, y: 272 + idx * 15), withAttributes: microAttrs)
            }

            // 4. SELF green bubble below screenshot image
            green.setFill()
            UIBezierPath(roundedRect: CGRect(x: 78, y: 456, width: 234, height: 42), cornerRadius: 8).fill()
            UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 325, y: 456, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "早上好，你的设备是什么型号的？").draw(at: CGPoint(x: 90, y: 468), withAttributes: [
                .font: UIFont.systemFont(ofSize: 15.5),
                .foregroundColor: darkText
            ])

            // Bottom input chrome
            UIColor(white: 0.96, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 615, width: 375, height: 52))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 155, y: 632), withAttributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: UIColor.gray
            ])
        }
        return img.pngData() ?? Data()
    }

    /// Synthesizes a clean generic 375x667 @2x WeChat chat PNG for adversarial corpus scenarios.
    private func renderSyntheticChatPNG(
        header: String,
        timestamps: [(y: CGFloat, text: String)] = [],
        bubbles: [(isSelf: Bool, y: CGFloat, lines: [String])]
    ) -> Data {
        let size = CGSize(width: 375, height: 667)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvas = UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let green = UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let darkText = UIColor(white: 0.08, alpha: 1)

        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            canvas.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            NSString(string: header).draw(at: CGPoint(x: 145, y: 40), withAttributes: [
                .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
                .foregroundColor: UIColor.black
            ])

            for ts in timestamps {
                NSString(string: ts.text).draw(at: CGPoint(x: 148, y: ts.y), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 12),
                    .foregroundColor: UIColor.gray
                ])
            }

            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16),
                .foregroundColor: darkText
            ]
            for b in bubbles {
                let h = CGFloat(b.lines.count) * 24 + 18
                let x: CGFloat = b.isSelf ? 72 : 60
                let w: CGFloat = 240
                (b.isSelf ? green : UIColor.white).setFill()
                UIBezierPath(roundedRect: CGRect(x: x, y: b.y, width: w, height: h), cornerRadius: 8).fill()
                (b.isSelf ? UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1) : UIColor(red: 0.78, green: 0.42, blue: 0.36, alpha: 1)).setFill()
                let avatarX: CGFloat = b.isSelf ? 325 : 12
                UIBezierPath(roundedRect: CGRect(x: avatarX, y: b.y, width: 38, height: 38), cornerRadius: 6).fill()
                for (i, line) in b.lines.enumerated() {
                    NSString(string: line).draw(at: CGPoint(x: x + 12, y: b.y + 9 + CGFloat(i) * 24), withAttributes: bodyAttrs)
                }
            }

            UIColor(white: 0.96, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 615, width: 375, height: 52))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 155, y: 632), withAttributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: UIColor.gray
            ])
        }
        return img.pngData() ?? Data()
    }

    func testLayer3AdversarialOcrGoldenCorpus8Scenarios() throws {
        // Scenario 1: Screenshot-in-screenshot micro-text + sleep sticker ("晚安"/"ZZZ") + "小）"
        let s1Png = renderAdversarialScreenshotInScreenshotPNG()
        try? s1Png.write(to: screenshotOutputDir.appendingPathComponent("corpus_01_screenshot_in_screenshot.png"))
        let s1 = try VisionChatOcrEngine.recognizeAndParse(imageData: s1Png, grayscale: false)
        XCTAssertTrue(
            s1.latestOtherMessages.contains(where: { $0.contains("早点休息") || $0.contains("我睡了") }),
            "Scenario 1 must extract clean OTHER text; got \(s1.formattedTranscript)"
        )
        XCTAssertFalse(s1.formattedTranscript.contains("小）"), "Scenario 1 leaked micro-text shard '小）': \(s1.formattedTranscript)")
        XCTAssertFalse(s1.formattedTranscript.contains("ZZZ"), "Scenario 1 leaked sticker 'ZZZ': \(s1.formattedTranscript)")
        XCTAssertFalse(s1.formattedTranscript.contains("产品评审群"), "Scenario 1 leaked embedded screenshot micro-text: \(s1.formattedTranscript)")
        XCTAssertTrue(s1.messages.contains { $0.speaker == .selfSpeaker && $0.text.contains("早上好") })

        // Scenario 2: Wide green SELF bubble + 2-char wrapped tail (Light & Dark)
        for dark in [false, true] {
            let png = renderSyntheticWeChat375ptScreenshot(darkMode: dark)
            let parsed = try VisionChatOcrEngine.recognizeAndParse(imageData: png, grayscale: false)
            XCTAssertTrue(parsed.messages.contains { $0.speaker == .selfSpeaker && $0.text.contains("办公室") && $0.text.contains("看看") })
            XCTAssertTrue(parsed.messages.contains { $0.speaker == .other && $0.text.contains("太厉害") })
        }

        // Scenario 3: Group pinned announcement + wide green SELF bubble + attached light-gray quote box
        let s3Png = renderSyntheticWeChatGroupSelfOnlyScreenshot()
        let s3 = try VisionChatOcrEngine.recognizeAndParse(imageData: s3Png, grayscale: false)
        XCTAssertTrue(s3.isGroupChat)
        XCTAssertFalse(s3.formattedTranscript.contains("各位小伙伴"))
        XCTAssertTrue(s3.messages.filter { $0.speaker == .other }.isEmpty)
        XCTAssertTrue(s3.messages.last?.text.contains("（引用：") == true)

        // Scenario 4: Self-only chat (no OTHER reply)
        let s4Png = renderSyntheticChatPNG(header: "周明", bubbles: [
            (isSelf: true, y: 140, lines: ["刚到机场准备登机了", "落地后发消息给你"])
        ])
        let s4 = try VisionChatOcrEngine.recognizeAndParse(imageData: s4Png, grayscale: false)
        XCTAssertTrue(s4.messages.allSatisfy { $0.speaker == .selfSpeaker })
        XCTAssertEqual(PromptBuilder.analyzeLastSpeakerState(contextText: s4.formattedTranscript, mode: .screenshotReply), .selfOnly)

        // Scenario 5: Single-side OTHER text + embedded image mixed chat -> hasLiveChatContent == true
        let s5Png = renderSyntheticChatPNG(header: "陈默", bubbles: [
            (isSelf: false, y: 140, lines: ["这个方案我刚看完，晚上一起聊聊？"])
        ])
        let s5 = try VisionChatOcrEngine.recognizeAndParse(imageData: s5Png, grayscale: false)
        XCTAssertTrue(s5.hasLiveChatContent, "Single-side OTHER text with header + bottom input bar must pass live chat gate")

        // Scenario 6: Pure iOS System Settings page -> hasLiveChatContent == false
        let settingsSize = CGSize(width: 375, height: 667)
        let settingsFmt = UIGraphicsImageRendererFormat()
        settingsFmt.scale = 2.0
        settingsFmt.opaque = true
        let settingsPng = UIGraphicsImageRenderer(size: settingsSize, format: settingsFmt).image { ctx in
            UIColor.systemGroupedBackground.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: settingsSize))
            NSString(string: "设置").draw(at: CGPoint(x: 168, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 18, weight: .bold)])
            for (idx, row) in ["飞行模式", "无线局域网", "蓝牙", "蜂窝网络", "通用"].enumerated() {
                NSString(string: row).draw(at: CGPoint(x: 32, y: 110 + idx * 46), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }.pngData() ?? Data()
        let s6 = try VisionChatOcrEngine.recognizeAndParse(imageData: settingsPng, grayscale: false)
        XCTAssertFalse(s6.hasLiveChatContent, "iOS Settings screen must NEVER pass ReplayKit live chat gate")

        // Scenario 7: Mixed Chinese/English + numbers & punctuation bubble
        let s7Png = renderSyntheticChatPNG(header: "Alex", bubbles: [
            (isSelf: false, y: 130, lines: ["明天 14:30 review PR 42，记得带 Mac"]),
            (isSelf: true, y: 210, lines: ["收到，我提前 10 分钟到会议室"])
        ])
        let s7 = try VisionChatOcrEngine.recognizeAndParse(imageData: s7Png, grayscale: false)
        XCTAssertTrue(s7.hasTwoSidedConversation)
        XCTAssertTrue(s7.messages.contains { $0.speaker == .other && $0.text.contains("14:30") })
        XCTAssertTrue(s7.messages.contains { $0.speaker == .selfSpeaker && $0.text.contains("会议室") })

        // Scenario 8: Multi-timestamp cross-day chat
        let s8Png = renderSyntheticChatPNG(
            header: "林晚",
            timestamps: [(100, "昨天 23:40"), (240, "今天 09:15")],
            bubbles: [
                (isSelf: false, y: 136, lines: ["明天中午有空一起吃午饭吗？"]),
                (isSelf: true, y: 278, lines: ["今天中午刚好有空，老地方见"])
            ]
        )
        let s8 = try VisionChatOcrEngine.recognizeAndParse(imageData: s8Png, grayscale: false)
        XCTAssertGreaterThanOrEqual(s8.timestamps.count, 2, "Expected both cross-day timestamps; got \(s8.timestamps)")
        XCTAssertTrue(s8.formattedTranscript.contains("[时间: 昨天 23:40]"))
        XCTAssertTrue(s8.formattedTranscript.contains("[时间: 今天 09:15]"))
        XCTAssertTrue(s8.hasTwoSidedConversation)

        // Scenario 9: Left-side colored share card (mini-program / Xiaohongshu) on custom wallpaper -> MUST stay [对方], NEVER invert to [我]!
        let s9Lines = [
            OcrTextLine(text: "林溪", leftRatio: 0.44, topRatio: 0.06, rightRatio: 0.56, bottomRatio: 0.085, pixelToneHint: .unknown),
            OcrTextLine(text: "周末看展推荐：当代艺术双年展", leftRatio: 0.16, topRatio: 0.22, rightRatio: 0.62, bottomRatio: 0.245, pixelToneHint: .selfTint),
            OcrTextLine(text: "这家展不错", leftRatio: 0.16, topRatio: 0.255, rightRatio: 0.42, bottomRatio: 0.28, pixelToneHint: .selfTint)
        ]
        let s9 = ChatScreenshotLayoutParser.parse(s9Lines)
        XCTAssertTrue(
            s9.messages.allSatisfy { $0.speaker == .other },
            "Scenario 9 left-aligned colored share card must NEVER invert to [我]; got \(s9.formattedTranscript)"
        )

        // Scenario 10: Multi-line English bubble wrapping -> MUST preserve spaces between wrapped English words!
        let s10Lines = [
            OcrTextLine(text: "Alex", leftRatio: 0.44, topRatio: 0.06, rightRatio: 0.56, bottomRatio: 0.085, pixelToneHint: .unknown),
            OcrTextLine(text: "Sounds great, Thursday evening", leftRatio: 0.16, topRatio: 0.20, rightRatio: 0.72, bottomRatio: 0.222, pixelToneHint: .otherTint),
            OcrTextLine(text: "works well for me!", leftRatio: 0.16, topRatio: 0.228, rightRatio: 0.55, bottomRatio: 0.250, pixelToneHint: .otherTint)
        ]
        let s10 = ChatScreenshotLayoutParser.parse(s10Lines)
        XCTAssertTrue(
            s10.formattedTranscript.contains("Thursday evening works well"),
            "Scenario 10 multi-line English bubble must preserve space on line wrap; got \(s10.formattedTranscript)"
        )

        // Scenario 11: Structured workplace/dating key-value lines ("时间：明晚7点", "地址：静安寺") -> MUST NOT be swallowed as quotes or deleted as pinned banners!
        let s11Lines = [
            OcrTextLine(text: "产品评审群 (12)", leftRatio: 0.30, topRatio: 0.06, rightRatio: 0.70, bottomRatio: 0.085, pixelToneHint: .unknown),
            OcrTextLine(text: "时间：明晚7点", leftRatio: 0.17, topRatio: 0.15, rightRatio: 0.50, bottomRatio: 0.172, pixelToneHint: .otherTint),
            OcrTextLine(text: "地址：静安寺附近咖啡馆", leftRatio: 0.17, topRatio: 0.178, rightRatio: 0.66, bottomRatio: 0.200, pixelToneHint: .otherTint)
        ]
        let s11 = ChatScreenshotLayoutParser.parse(s11Lines)
        XCTAssertTrue(
            s11.formattedTranscript.contains("时间：明晚7点") && s11.formattedTranscript.contains("地址：静安寺"),
            "Scenario 11 structured key-value lines must NOT be dropped as pinned banners or quote bars; got \(s11.formattedTranscript)"
        )

        // Scenario 12: WhatsApp / Telegram inline bubble timestamp ("See you at 7pm 14:22 ✓✓") stripped cleanly
        let s12Lines = [
            OcrTextLine(text: "Sam", leftRatio: 0.45, topRatio: 0.06, rightRatio: 0.55, bottomRatio: 0.085, pixelToneHint: .unknown),
            OcrTextLine(text: "See you at 7pm 14:22 ✓✓", leftRatio: 0.16, topRatio: 0.22, rightRatio: 0.64, bottomRatio: 0.244, pixelToneHint: .otherTint),
            OcrTextLine(text: "Sounds good 14:23 ✓✓", leftRatio: 0.48, topRatio: 0.29, rightRatio: 0.88, bottomRatio: 0.314, pixelToneHint: .selfTint)
        ]
        let s12 = ChatScreenshotLayoutParser.parse(s12Lines)
        XCTAssertEqual(s12.messages.first?.text, "See you at 7pm")
        XCTAssertEqual(s12.messages.last?.text, "Sounds good")

        // Scenario 13: All-left-aligned workplace IM (Slack / Feishu) using selfDisplayName matching
        let s13Lines = [
            OcrTextLine(text: "项目沟通频道", leftRatio: 0.35, topRatio: 0.06, rightRatio: 0.65, bottomRatio: 0.085, pixelToneHint: .unknown),
            OcrTextLine(text: "Alex", leftRatio: 0.15, topRatio: 0.18, rightRatio: 0.24, bottomRatio: 0.196, pixelToneHint: .unknown),
            OcrTextLine(text: "接口联调文档刚更新完了", leftRatio: 0.15, topRatio: 0.204, rightRatio: 0.66, bottomRatio: 0.228, pixelToneHint: .otherTint),
            OcrTextLine(text: "陈默", leftRatio: 0.15, topRatio: 0.26, rightRatio: 0.24, bottomRatio: 0.276, pixelToneHint: .unknown),
            OcrTextLine(text: "收到，下午三点我来过一遍", leftRatio: 0.15, topRatio: 0.284, rightRatio: 0.70, bottomRatio: 0.308, pixelToneHint: .otherTint)
        ]
        let s13 = ChatScreenshotLayoutParser.parse(s13Lines, selfDisplayName: "Alex")
        XCTAssertTrue(
            s13.messages.contains { $0.speaker == .selfSpeaker && $0.text.contains("联调文档") },
            "Scenario 13 Slack/Feishu left-aligned self message must match selfDisplayName -> [我]; got \(s13.formattedTranscript)"
        )
        XCTAssertTrue(
            s13.messages.contains { $0.speaker == .other && $0.senderName == "陈默" && $0.text.contains("下午三点") },
            "Scenario 13 Slack/Feishu other message must remain [对方·陈默]; got \(s13.formattedTranscript)"
        )
    }

    // MARK: - 16. iPhone 16 Pro Max (440x956 @3x = 1320x2868) OCR Scale, Avatar Rail & Voice Visual Tests

    /// Renders a 1:1 440x956 @3x WeChat screenshot where 40pt avatars sit at narrower screen-width ratios
    /// (`x in [0.027, 0.118]` left, `[0.882, 0.973]` right) and 16pt chat lines span ~0.019..0.022 of 956pt height.
    private func renderProMax440x956WeChatScreenshot(darkMode: Bool) -> Data {
        let size = CGSize(width: 440, height: 956)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvasColor = darkMode
            ? UIColor(red: 0x11 / 255.0, green: 0x11 / 255.0, blue: 0x11 / 255.0, alpha: 1)
            : UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let selfBubbleColor = darkMode
            ? UIColor(red: 0x3E / 255.0, green: 0xB5 / 255.0, blue: 0x75 / 255.0, alpha: 1)
            : UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let otherBubbleColor = darkMode
            ? UIColor(red: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2C / 255.0, alpha: 1)
            : UIColor.white
        let selfTextColor = darkMode ? UIColor(white: 0.06, alpha: 1) : UIColor(white: 0.08, alpha: 1)
        let otherTextColor = darkMode ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.08, alpha: 1)
        let headerTextColor = darkMode ? UIColor.white : UIColor.black

        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            canvasColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Dynamic Island status bar (y: 18) + nav bar header (y: 64)
            NSString(string: "09:41").draw(at: CGPoint(x: 28, y: 18), withAttributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: headerTextColor
            ])
            NSString(string: "林溪").draw(at: CGPoint(x: 202, y: 64), withAttributes: [
                .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
                .foregroundColor: headerTextColor
            ])
            NSString(string: "下午 7:20").draw(at: CGPoint(x: 188, y: 120), withAttributes: [
                .font: UIFont.systemFont(ofSize: 12),
                .foregroundColor: UIColor.gray
            ])

            let bodyFont = UIFont.systemFont(ofSize: 16.5, weight: .regular)
            let selfAttrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: selfTextColor]
            let otherAttrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: otherTextColor]
            let selfAvatarColor = UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1)
            let otherAvatarColor = UIColor(red: 0.78, green: 0.42, blue: 0.36, alpha: 1)

            // 1. Wide multi-line SELF green bubble on 440pt screen (x: 78..374, right 40pt avatar at x: 388..428)
            selfBubbleColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 78, y: 166, width: 296, height: 68), cornerRadius: 8).fill()
            selfAvatarColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 388, y: 166, width: 40, height: 40), cornerRadius: 6).fill()
            NSString(string: "今天还在港岛办公室赶项目，抽空").draw(at: CGPoint(x: 90, y: 176), withAttributes: selfAttrs)
            NSString(string: "看看").draw(at: CGPoint(x: 90, y: 202), withAttributes: selfAttrs)

            // 2. OTHER bubble on left (x: 64..358, left 40pt avatar at x: 12..52)
            otherBubbleColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 64, y: 268, width: 294, height: 44), cornerRadius: 8).fill()
            otherAvatarColor.setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 268, width: 40, height: 40), cornerRadius: 6).fill()
            NSString(string: "太厉害啦，一个人当好几个人用").draw(at: CGPoint(x: 76, y: 279), withAttributes: otherAttrs)

            // Bottom input bar
            let barColor = darkMode ? UIColor(white: 0.14, alpha: 1) : UIColor(white: 0.96, alpha: 1)
            barColor.setFill()
            cg.fill(CGRect(x: 0, y: 882, width: 440, height: 74))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 186, y: 900), withAttributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: UIColor.gray
            ])
        }
        return img.pngData() ?? Data()
    }

    private func renderProMax440x956GroupQuoteScreenshot() -> Data {
        let size = CGSize(width: 440, height: 956)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvas = UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let green = UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let quoteBg = UIColor(red: 0xE2 / 255.0, green: 0xE2 / 255.0, blue: 0xE2 / 255.0, alpha: 1)

        let img = renderer.image { ctx in
            canvas.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))

            NSString(string: "09:41").draw(at: CGPoint(x: 28, y: 18), withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .semibold)])
            NSString(string: "Slow Productivity Lab (19)").draw(at: CGPoint(x: 112, y: 64), withAttributes: [.font: UIFont.systemFont(ofSize: 16.5, weight: .semibold)])

            // Pinned group announcement banner directly under nav bar
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 104, width: 416, height: 40), cornerRadius: 8).fill()
            NSString(string: "Alex: hello 各位小伙伴～！ 我想了想，还是需...").draw(at: CGPoint(x: 26, y: 115), withAttributes: [
                .font: UIFont.systemFont(ofSize: 14),
                .foregroundColor: UIColor(white: 0.22, alpha: 1)
            ])

            // Wide SELF green bubble + right 40pt avatar
            green.setFill()
            UIBezierPath(roundedRect: CGRect(x: 78, y: 190, width: 296, height: 94), cornerRadius: 8).fill()
            UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 388, y: 190, width: 40, height: 40), cornerRadius: 6).fill()
            let bodyAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 16.5), .foregroundColor: UIColor(white: 0.08, alpha: 1)]
            NSString(string: "昨天睡着了，不知道在打什么了").draw(at: CGPoint(x: 90, y: 200), withAttributes: bodyAttrs)
            NSString(string: "开发者账号没有认证被封了").draw(at: CGPoint(x: 90, y: 226), withAttributes: bodyAttrs)
            NSString(string: "要重新注册一个").draw(at: CGPoint(x: 90, y: 252), withAttributes: bodyAttrs)

            // Attached light-gray quote box directly below SELF green bubble
            quoteBg.setFill()
            UIBezierPath(roundedRect: CGRect(x: 78, y: 290, width: 296, height: 42), cornerRadius: 6).fill()
            NSString(string: "Alex：另外还有应用商店账号被限制的问题").draw(at: CGPoint(x: 88, y: 302), withAttributes: [
                .font: UIFont.systemFont(ofSize: 13.5),
                .foregroundColor: UIColor(white: 0.36, alpha: 1)
            ])

            UIColor(white: 0.96, alpha: 1).setFill()
            ctx.cgContext.fill(CGRect(x: 0, y: 882, width: 440, height: 74))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 186, y: 900), withAttributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.gray])
        }
        return img.pngData() ?? Data()
    }

    private func renderProMax440x956MicroTextScreenshot() -> Data {
        let size = CGSize(width: 440, height: 956)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        let canvas = UIColor(red: 0xED / 255.0, green: 0xED / 255.0, blue: 0xED / 255.0, alpha: 1)
        let green = UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1)
        let darkText = UIColor(white: 0.08, alpha: 1)

        let img = renderer.image { ctx in
            canvas.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))

            NSString(string: "09:41").draw(at: CGPoint(x: 28, y: 18), withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .semibold)])
            NSString(string: "林溪").draw(at: CGPoint(x: 202, y: 64), withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)])

            // 1. OTHER white bubble
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 64, y: 136, width: 280, height: 44), cornerRadius: 8).fill()
            UIColor(red: 0.78, green: 0.42, blue: 0.36, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 136, width: 40, height: 40), cornerRadius: 6).fill()
            NSString(string: "嗯嗯，那我睡了，你也早点休息").draw(at: CGPoint(x: 76, y: 148), withAttributes: [.font: UIFont.systemFont(ofSize: 16.5), .foregroundColor: darkText])

            // 2. Sleep sticker ("晚安" giant + "ZZZ")
            UIColor(red: 0.99, green: 0.91, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 64, y: 196, width: 132, height: 112), cornerRadius: 12).fill()
            NSString(string: "晚安").draw(at: CGPoint(x: 76, y: 222), withAttributes: [
                .font: UIFont.systemFont(ofSize: 56, weight: .heavy),
                .foregroundColor: UIColor(red: 0.52, green: 0.28, blue: 0.14, alpha: 1)
            ])
            NSString(string: "ZZZ").draw(at: CGPoint(x: 156, y: 202), withAttributes: [.font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: UIColor.darkGray])

            // 3. Embedded phone screenshot image bubble (dense 7.5pt micro-text including "小）")
            UIColor(white: 0.98, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 236, y: 332, width: 138, height: 210), cornerRadius: 8).fill()
            UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 388, y: 332, width: 40, height: 40), cornerRadius: 6).fill()
            let microAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 7.5), .foregroundColor: UIColor(white: 0.18, alpha: 1)]
            let microLines = ["Orca Mobile Workspace", "Worker Build 16 Status", "All 33 Tests Passed", "小）", "Sync Completed 08:15", "Ready For Next Task"]
            for (idx, line) in microLines.enumerated() {
                NSString(string: line).draw(at: CGPoint(x: 246, y: 344 + idx * 17), withAttributes: microAttrs)
            }

            // 4. SELF green bubble below screenshot image
            green.setFill()
            UIBezierPath(roundedRect: CGRect(x: 102, y: 566, width: 272, height: 44), cornerRadius: 8).fill()
            UIColor(red: 0.24, green: 0.48, blue: 0.76, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 388, y: 566, width: 40, height: 40), cornerRadius: 6).fill()
            NSString(string: "早上好，你的设备是什么型号的？").draw(at: CGPoint(x: 114, y: 578), withAttributes: [.font: UIFont.systemFont(ofSize: 16.5), .foregroundColor: darkText])

            UIColor(white: 0.96, alpha: 1).setFill()
            ctx.cgContext.fill(CGRect(x: 0, y: 882, width: 440, height: 74))
            NSString(string: "按住 说话").draw(at: CGPoint(x: 186, y: 900), withAttributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.gray])
        }
        return img.pngData() ?? Data()
    }

    func testProMax440x956OcrScaleAvatarRailAndVoiceHeroVisuals() throws {
        // 1. 440x956 @3x Light, Dark, and Grayscale avatar-rail + wide SELF green bubble + 2-char tail ("看看")
        let lightPng = renderProMax440x956WeChatScreenshot(darkMode: false)
        try? lightPng.write(to: screenshotOutputDir.appendingPathComponent("ocr_promax440_light.png"))
        let lightLines = try VisionChatOcrEngine.recognizeLines(imageData: lightPng, grayscale: false)
        let lightParsed = ChatScreenshotLayoutParser.parse(lightLines)
        XCTAssertEqual(lightLines.first(where: { $0.text.contains("办公室") })?.pixelToneHint, .selfTint)
        XCTAssertEqual(lightLines.first(where: { $0.text.contains("太厉害") })?.pixelToneHint, .otherTint)
        XCTAssertTrue(
            lightParsed.messages.contains(where: { $0.speaker == .selfSpeaker && $0.text.contains("办公室") && $0.text.contains("看看") }),
            "Pro Max 440x956 Light SELF wide bubble + 2-char tail must merge into [我]; got \(lightParsed.formattedTranscript)"
        )
        XCTAssertTrue(lightParsed.messages.contains(where: { $0.speaker == .other && $0.text.contains("太厉害") }))

        let darkPng = renderProMax440x956WeChatScreenshot(darkMode: true)
        let darkParsed = try VisionChatOcrEngine.recognizeAndParse(imageData: darkPng, grayscale: false)
        XCTAssertTrue(
            darkParsed.messages.contains(where: { $0.speaker == .selfSpeaker && $0.text.contains("办公室") && $0.text.contains("看看") }),
            "Pro Max 440x956 Dark SELF wide bubble + 2-char tail must merge into [我]; got \(darkParsed.formattedTranscript)"
        )
        XCTAssertTrue(darkParsed.messages.contains(where: { $0.speaker == .other && $0.text.contains("太厉害") }))

        // Grayscale Signal B avatar-rail check on 440pt wide screen (40pt avatars occupy narrower x in [0.027, 0.118] / [0.882, 0.973])
        let grayLines = try VisionChatOcrEngine.recognizeLines(imageData: lightPng, grayscale: true)
        let grayParsed = ChatScreenshotLayoutParser.parse(grayLines)
        XCTAssertEqual(
            grayLines.first(where: { $0.text.contains("办公室") })?.pixelToneHint,
            .selfTint,
            "Pro Max 440pt grayscale right avatar column must detect .selfTint"
        )
        XCTAssertEqual(
            grayLines.first(where: { $0.text.contains("太厉害") })?.pixelToneHint,
            .otherTint,
            "Pro Max 440pt grayscale left avatar column must detect .otherTint"
        )
        XCTAssertTrue(
            grayParsed.messages.contains(where: { $0.speaker == .selfSpeaker && $0.text.contains("办公室") && $0.text.contains("看看") }),
            "Pro Max 440pt grayscale fallback must attribute SELF + 2-char tail to [我]; got \(grayParsed.formattedTranscript)"
        )

        // 2. 440x956 @3x Group Pinned Announcement + Attached Light-Gray Quote Box
        let groupPng = renderProMax440x956GroupQuoteScreenshot()
        try? groupPng.write(to: screenshotOutputDir.appendingPathComponent("ocr_promax440_group_quote.png"))
        let groupParsed = try VisionChatOcrEngine.recognizeAndParse(imageData: groupPng, grayscale: false)
        XCTAssertTrue(groupParsed.isGroupChat)
        XCTAssertFalse(groupParsed.formattedTranscript.contains("各位小伙伴"))
        XCTAssertTrue(groupParsed.messages.filter { $0.speaker == .other }.isEmpty, "Pro Max group gray quote box must attach to [我]; got \(groupParsed.formattedTranscript)")
        XCTAssertTrue(groupParsed.messages.last?.text.contains("（引用：") == true, "Pro Max quote box missing （引用：）; got \(groupParsed.formattedTranscript)")

        // 3. 440x956 @3x Screenshot-in-Screenshot Micro-Text + Sticker Noise
        let microPng = renderProMax440x956MicroTextScreenshot()
        try? microPng.write(to: screenshotOutputDir.appendingPathComponent("ocr_promax440_microtext.png"))
        let microParsed = try VisionChatOcrEngine.recognizeAndParse(imageData: microPng, grayscale: false)
        XCTAssertTrue(microParsed.latestOtherMessages.contains(where: { $0.contains("早点休息") || $0.contains("我睡了") }), "Pro Max microtext case lost real OTHER text: \(microParsed.formattedTranscript)")
        XCTAssertFalse(microParsed.formattedTranscript.contains("小）"), "Pro Max leaked '小）': \(microParsed.formattedTranscript)")
        XCTAssertFalse(microParsed.formattedTranscript.contains("ZZZ"), "Pro Max leaked 'ZZZ': \(microParsed.formattedTranscript)")
        XCTAssertFalse(microParsed.formattedTranscript.contains("产品评审群"), "Pro Max leaked embedded micro-text: \(microParsed.formattedTranscript)")
        XCTAssertTrue(microParsed.messages.contains(where: { $0.speaker == .selfSpeaker && $0.text.contains("早上好") }))

        // 4. Pro Max 440pt Voice Hero states (Ready, Holding Recording, Slide-Up Red Cancel, Processing)
        let (_, kbVoice, _) = makeHostedKeyboard(width: 440, screenHeight: 956, style: .light, hasFullAccess: true, needsSwitchKey: false)
        kbVoice.debugCompactScreenOverride = false
        kbVoice.debugSetVoiceChannelState(online: true, keepAliveEnabled: true, idleTimeoutSeconds: 60)
        kbVoice.debugSimulateVoiceTouchDown()
        assertNoClippingOrOverlap(in: kbVoice, requireFullVerticalFit: true, context: "promax440_voice_holding")
        captureKeyboardPNG(kbVoice, name: "promax440_06_voice_holding_light")

        kbVoice.debugSimulateVoiceDragUp(points: 75)
        assertNoClippingOrOverlap(in: kbVoice, requireFullVerticalFit: true, context: "promax440_voice_cancel")
        captureKeyboardPNG(kbVoice, name: "promax440_07_voice_cancel_light")

        _ = kbVoice.debugSimulateVoiceRelease(elapsedSeconds: 1.2, wasSystemCancelled: false)
        kbVoice.debugSetVoiceProcessing(mode: .polish)
        assertNoClippingOrOverlap(in: kbVoice, requireFullVerticalFit: true, context: "promax440_voice_processing")
        captureKeyboardPNG(kbVoice, name: "promax440_08_voice_processing_light")
    }

    func testRound3FlagshipDraftPulseAutoMemoryAndNoReplyVisuals() {
        // 1. Woah Feature #1: On-device Pre-Send Draft Pulse ("发前分寸脉搏") in SE 375pt Light & Dark
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let suffix = style == .dark ? "dark" : "light"
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            proxy.insertText("你明天到底几点有空啊，怎么一直不回我消息")
            let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: style, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "draft_pulse_\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_14_draft_pulse_\(suffix)")

            var foundPulse = false
            func walk(_ v: UIView) {
                if let lbl = v as? UILabel, lbl.text?.contains("语气偏冲") == true { foundPulse = true }
                for sub in v.subviews { walk(sub) }
            }
            walk(kb.view)
            XCTAssertTrue(foundPulse, "Expected Draft Pulse amber tile to surface '语气偏冲' in \(suffix)")
        }

        // 2. Woah Feature #2: Zero-Friction Auto-Memory + Restrained "建议留白 · 收起键盘" Pill
        let store = CueKeySharedStore()
        store.saveActivePersonaId(PersonaProfile.genericId)
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let suffix = style == .dark ? "dark" : "light"
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: style, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)
            let judge = JudgeResult(
                intent: "随口客套",
                confidence: 0.92,
                subtext: "对方在自然收尾，这轮不用强行找话题",
                risk: 1,
                riskReason: "过度追问反而显得紧绷",
                pacing: "留白降温",
                recommendedTones: ["自然接话"],
                optionalNoReplyHint: NoReplyAdvisor.noReplyHintText,
                extractedFacts: ["对海鲜过敏", "周五下班去打羽毛球"]
            )
            let resp = PipelineResponse(
                mode: .screenshotReply,
                contextSummary: "[对方] 好的呀，那你早点休息",
                judge: judge,
                activeTone: "自然接话",
                candidates: [
                    ReplyCandidate(text: "好嘞，你也早点睡", fitScore: 93, angle: "轻快收尾"),
                    ReplyCandidate(text: "嗯嗯晚安，明天见", fitScore: 90, angle: "温和结束")
                ],
                scenarioPackId: BuiltInScenarioPacks.idFriends
            )
            kb.debugSetResultWithAutoMemory(resp, detectedContactName: "林溪", facts: judge.extractedFacts)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: false, context: "auto_memory_noreply_\(suffix)")
            captureKeyboardPNG(kb, name: "keyboard_15_auto_memory_noreply_\(suffix)")

            // Verify Auto-Memory 1-line capsule ("建档记住") is visible ABOVE the fold on SE 375pt (y < contentScrollView.bounds.height)!
            var foundMemoryAboveFold = false
            let scrollVisibleH = kb.debugContentScrollView.bounds.height
            func walkMem(_ v: UIView) {
                if let btn = v as? UIButton,
                   (btn.configuration?.attributedTitle.map { String($0.characters) } ?? btn.currentTitle ?? "").contains("建档记住") {
                    let frameInScroll = btn.convert(btn.bounds, to: kb.debugContentScrollView)
                    if frameInScroll.maxY <= scrollVisibleH + 2 {
                        foundMemoryAboveFold = true
                    }
                }
                for sub in v.subviews { walkMem(sub) }
            }
            walkMem(kb.view)
            XCTAssertTrue(foundMemoryAboveFold, "Auto-Memory '建档记住' pill MUST be visible above the fold on SE 375pt in \(suffix)")
        }

        // 3. Verify Draft Pulse updates LIVE in-place during textDidChange (no renderPanel reload needed!)
        let liveProxy = MockTextDocumentProxy()
        liveProxy.returnKeyType = .send
        let (_, kbLive, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true, proxy: liveProxy)
        liveProxy.insertText("电话发你 138-1234-5678")
        kbLive.textDidChange(nil)
        kbLive.view.layoutIfNeeded()
        var foundLivePii = false
        func walkPii(_ v: UIView) {
            if let lbl = v as? UILabel, lbl.text == "含敏感号码" { foundLivePii = true }
            for sub in v.subviews { walkPii(sub) }
        }
        walkPii(kbLive.view)
        XCTAssertTrue(foundLivePii, "Draft Pulse must update live in-place during textDidChange for hyphenated PII!")

        // 4. Scenario 14 (Japanese Chat OCR) & Scenario 15 (Gradient Photo Wallpaper + Avatarless iMessage 1v1)
        let jaSize = CGSize(width: 375, height: 667)
        let jaFmt = UIGraphicsImageRendererFormat()
        jaFmt.scale = 2.0
        jaFmt.opaque = true
        let jaPng = UIGraphicsImageRenderer(size: jaSize, format: jaFmt).image { ctx in
            UIColor(red: 0.93, green: 0.93, blue: 0.93, alpha: 1).setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: jaSize))
            NSString(string: "佐藤").draw(at: CGPoint(x: 170, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)])
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 60, y: 140, width: 240, height: 48), cornerRadius: 10).fill()
            UIColor(red: 0.72, green: 0.35, blue: 0.35, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 12, y: 140, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "今週の木曜日にコーヒーどう？").draw(at: CGPoint(x: 72, y: 152), withAttributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.black])
            UIColor(red: 0x95 / 255.0, green: 0xEC / 255.0, blue: 0x69 / 255.0, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 130, y: 215, width: 180, height: 44), cornerRadius: 10).fill()
            UIColor(red: 0.25, green: 0.45, blue: 0.72, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 325, y: 215, width: 38, height: 38), cornerRadius: 6).fill()
            NSString(string: "いいよ、何時がいい？").draw(at: CGPoint(x: 142, y: 227), withAttributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.black])
        }.pngData() ?? Data()
        let jaParsed = try! VisionChatOcrEngine.recognizeAndParse(imageData: jaPng, grayscale: false)
        XCTAssertTrue(jaParsed.messages.contains { $0.speaker == .other && ($0.text.contains("コーヒー") || $0.text.contains("木曜")) }, "Japanese OTHER bubble must OCR cleanly; got \(jaParsed.formattedTranscript)")
        XCTAssertTrue(jaParsed.messages.contains { $0.speaker == .selfSpeaker && ($0.text.contains("いいよ") || $0.text.contains("何時")) }, "Japanese SELF bubble must OCR cleanly; got \(jaParsed.formattedTranscript)")

        // Scenario 15: Textured gradient photo wallpaper + avatarless iMessage 1v1 (right iMessage blue vs left light gray)
        let wpPng = UIGraphicsImageRenderer(size: jaSize, format: jaFmt).image { ctx in
            let colors = [UIColor(red: 0.85, green: 0.88, blue: 0.94, alpha: 1).cgColor, UIColor(red: 0.94, green: 0.86, blue: 0.84, alpha: 1).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 375, y: 667), options: [])
            }
            NSString(string: "Alex").draw(at: CGPoint(x: 170, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)])
            UIColor(white: 0.93, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 16, y: 140, width: 225, height: 44), cornerRadius: 16).fill()
            NSString(string: "Are we still on for tonight?").draw(at: CGPoint(x: 28, y: 152), withAttributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.black])
            UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 145, y: 210, width: 214, height: 44), cornerRadius: 16).fill()
            NSString(string: "Yes, see you around 7!").draw(at: CGPoint(x: 158, y: 222), withAttributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.white])
        }.pngData() ?? Data()
        let wpParsed = try! VisionChatOcrEngine.recognizeAndParse(imageData: wpPng, grayscale: false)
        XCTAssertTrue(wpParsed.messages.contains { $0.speaker == .other && $0.text.contains("tonight") }, "Wallpaper avatarless OTHER iMessage must remain [对方]; got \(wpParsed.formattedTranscript)")
        XCTAssertTrue(wpParsed.messages.contains { $0.speaker == .selfSpeaker && $0.text.contains("around 7") }, "Wallpaper avatarless SELF iMessage blue bubble must remain [我]; got \(wpParsed.formattedTranscript)")
    }

    // MARK: - 17. CUEKEY-2 Automotive Center-Console 3-Physical-Key Dashboard & Collapsible Secondary Drawer (375pt)

    func testCueKey2ThreeKeyDashboardAndCollapsibleDrawerAt375pt() {
        let store = CueKeySharedStore()
        store.saveBackgroundVoiceState(BackgroundVoiceState(status: .idle, mode: .polish, consumed: true), notify: false)
        defer {
            var resetCfg = store.loadConfig()
            resetCfg.appLanguage = .zhCN
            resetCfg.screenshotEngineMode = .offlineOcrFirst
            store.saveConfig(resetCfg)
            store.saveBackgroundVoiceState(BackgroundVoiceState(status: .idle, mode: .polish, consumed: true), notify: false)
        }

        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let suffix = style == .dark ? "dark" : "light"
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            let (_, kb, _) = makeHostedKeyboard(
                width: 375,
                screenHeight: 667,
                style: style,
                hasFullAccess: true,
                needsSwitchKey: true,
                proxy: proxy
            )
            kb.debugCompactScreenOverride = true

            // 1. Default Idle: Secondary Tools Drawer MUST be collapsed, Draft Pulse hidden when input empty
            XCTAssertFalse(kb.debugIsToolsDrawerExpanded, "Secondary tools drawer must default to collapsed")
            XCTAssertFalse(kb.debugIsDraftPulseBannerVisible, "Draft Pulse alert must remain hidden when input is empty")
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "cuekey2_idle_collapsed_\(suffix)")
            captureKeyboardPNG(kb, name: "cuekey2_01_idle_3keys_\(suffix)")

            // 2. 1-Tap Expand Secondary Tools Drawer -> fits cleanly at 375pt with ZERO overlap/clipping
            kb.debugTapToolsDrawerToggle()
            XCTAssertTrue(kb.debugIsToolsDrawerExpanded)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "cuekey2_idle_drawer_expanded_\(suffix)")
            captureKeyboardPNG(kb, name: "cuekey2_02_idle_drawer_expanded_\(suffix)")

            // 3. Toggle Voice Mode (Polish <-> Direct) & VL Engine (OCR <-> Cloud VL) inside drawer
            XCTAssertEqual(kb.debugSelectedVoiceMode, .polish)
            kb.debugToggleVoiceModeInDrawer()
            XCTAssertEqual(kb.debugSelectedVoiceMode, .direct)

            XCTAssertEqual(kb.debugScreenshotEngineMode, .offlineOcrFirst)
            kb.debugToggleVlEngineInDrawer()
            XCTAssertEqual(kb.debugScreenshotEngineMode, .alwaysCloudVL)
            XCTAssertEqual(store.loadConfig().screenshotEngineMode, .alwaysCloudVL, "VL toggle in drawer must persist to SharedStore")

            // Restore defaults for next checks
            kb.debugToggleVoiceModeInDrawer()
            kb.debugToggleVlEngineInDrawer()

            // 4. Result state: Collapsed drawer gives 100% width to Candidate cards; Expanded reveals Tone & Refine/提要求改
            kb.debugTapToolsDrawerToggle()
            XCTAssertFalse(kb.debugIsToolsDrawerExpanded)
            let sample = makeSampleResultResponse()
            kb.debugSetResult(sample)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: false, context: "cuekey2_result_collapsed_\(suffix)")
            captureKeyboardPNG(kb, name: "cuekey2_03_result_collapsed_\(suffix)")

            kb.debugTapToolsDrawerToggle()
            XCTAssertTrue(kb.debugIsToolsDrawerExpanded)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: false, context: "cuekey2_result_drawer_expanded_\(suffix)")
            captureKeyboardPNG(kb, name: "cuekey2_04_result_drawer_expanded_\(suffix)")

            // 4b. Expanding per-card refine in Result and collapsing Secondary Drawer MUST clear expandedRefineIndex
            kb.debugExpandRefine(at: 0)
            XCTAssertEqual(kb.debugExpandedRefineIndex, 0)
            kb.debugTapToolsDrawerToggle()
            XCTAssertFalse(kb.debugIsToolsDrawerExpanded)
            XCTAssertNil(kb.debugExpandedRefineIndex, "Collapsing secondary drawer must clear per-card refine expansion")
            kb.debugTapToolsDrawerToggle()
            XCTAssertTrue(kb.debugIsToolsDrawerExpanded)

            // 5. Document switch MUST auto-collapse expanded drawer & clear stale result
            proxy.documentIdentifier = UUID()
            kb.textDidChange(nil)
            kb.view.layoutIfNeeded()
            XCTAssertTrue(kb.debugIsPanelIdle)
            XCTAssertFalse(kb.debugIsToolsDrawerExpanded, "Conversation switch must auto-collapse secondary drawer")

            // 5b. Live Draft Pulse appearance & disappearance on 375pt SE MUST NOT clip vertically!
            proxy.insertText("电话发你 138-1234-5678")
            kb.textDidChange(nil)
            kb.view.layoutIfNeeded()
            XCTAssertTrue(kb.debugIsDraftPulseBannerVisible)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "cuekey2_live_draft_pulse_appear_\(suffix)")
            kb.debugTapClearInput()
            kb.textDidChange(nil)
            kb.view.layoutIfNeeded()
            XCTAssertFalse(kb.debugIsDraftPulseBannerVisible)
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "cuekey2_live_draft_pulse_clear_\(suffix)")

            // 5c. Voice mode toggle in drawer MUST be blocked while voice channel is processing
            kb.debugSetVoiceProcessing(mode: .polish)
            kb.debugToggleVoiceModeInDrawer()
            XCTAssertEqual(kb.debugSelectedVoiceMode, .polish, "Voice mode must not mutate while processing")
            store.saveBackgroundVoiceState(BackgroundVoiceState(status: .idle, mode: .polish, consumed: true), notify: false)
        }

        // 6. Trilingual 375pt visual & overlap check (zh-HK & en, expanded drawer)
        for lang in [AppLanguage.zhHK, AppLanguage.en] {
            var cfg = store.loadConfig()
            cfg.appLanguage = lang
            store.saveConfig(cfg)
            let proxy = MockTextDocumentProxy()
            proxy.returnKeyType = .send
            let (_, kb, _) = makeHostedKeyboard(width: 375, screenHeight: 667, style: .light, hasFullAccess: true, needsSwitchKey: true, proxy: proxy)
            kb.debugCompactScreenOverride = true
            var updatedCfg = store.loadConfig()
            updatedCfg.appLanguage = lang
            store.saveConfig(updatedCfg)
            kb.debugRefreshAll()
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "cuekey2_idle_\(lang.rawValue)")
            kb.debugTapToolsDrawerToggle()
            assertNoClippingOrOverlap(in: kb, requireFullVerticalFit: true, context: "cuekey2_drawer_\(lang.rawValue)")
            captureKeyboardPNG(kb, name: "cuekey2_05_drawer_\(lang.rawValue.lowercased())")
        }
    }

    // MARK: - CUEKEY-7: No Full Access Read-Screen Guidance & 3-Key Layout Missing-Cache Copy

    func testCueKey7NoFullAccessReadScreenShowsClearGuidanceInsteadOfMissingCache() {
        let store = CueKeySharedStore()
        defer { store.clearScreenshotCache() }
        store.clearScreenshotCache()

        let proxy = MockTextDocumentProxy()
        let (_, kb, _) = makeHostedKeyboard(
            width: 375,
            screenHeight: 667,
            style: .light,
            hasFullAccess: false,
            needsSwitchKey: true,
            proxy: proxy
        )

        // When hasFullAccess == false, tapping Read Screen MUST guide user to enable Allow Full Access
        // and NEVER misreport as "暂未读取到截图或直播屏缓存"!
        kb.debugTriggerReadShortcutOrLive()
        XCTAssertFalse(kb.debugToastContainerView.isHidden)
        let noAccessToast = kb.debugCurrentToastText ?? ""
        XCTAssertTrue(noAccessToast.contains("允许完全访问"), "Expected Full Access guidance toast, got: \(noAccessToast)")
        XCTAssertFalse(noAccessToast.contains("暂未读取到截图"), "Must never misreport No Full Access as missing screenshot cache")

        // When hasFullAccess == true and cache is genuinely missing, toast must reference top-right Tools drawer, never "右侧剪贴板"
        kb.debugHasFullAccessOverride = true
        kb.debugSetIdle(hideToast: true)
        kb.debugTriggerReadShortcutOrLive()
        let missingToast = kb.debugCurrentToastText ?? ""
        XCTAssertTrue(missingToast.contains("右上角「工具」"), "Expected top-right Tools clipboard hint, got: \(missingToast)")
        XCTAssertFalse(missingToast.contains("右侧剪贴板"), "Obsolete '右侧剪贴板' copy must be removed")
    }
}
