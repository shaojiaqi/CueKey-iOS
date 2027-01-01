import UIKit
import UniformTypeIdentifiers
import CueKeyCore

/// Pure UIKit custom keyboard extension adhering strictly to iOS's <50MB memory ceiling
/// and App Store Guideline 4.4.1 compliance:
/// - Height constraint priority = 999 (never 1000) to avoid first-frame 0-height conflicts.
/// - Dynamic `needsInputModeSwitchKey` globe-key visibility.
/// - Strict `isSecureTextEntry` password-field guard (zero network / zero clipboard).
/// - iOS 16+ native `UIPasteControl` for zero-banner clipboard reading.
/// - Darwin Notification + App Group atomic JSON IPC for zero-jump background voice loop.
/// - Unified 8pt native iOS design grid with 100% SF Symbols (zero emojis as icons).
public final class KeyboardViewController: UIInputViewController {

    private enum KeyboardTab {
        case reply
        case askAi
    }

    private enum PanelState {
        case idle
        case loading(status: String, stagedJudge: JudgeResult?)
        case result(PipelineResponse)
        case error(String)
    }

    // MARK: - Lightweight Dependencies (Lazily allocated to keep .appex Jetsam footprint minimal)

    private let sharedStore = CueKeySharedStore()
    private let secretStore = KeychainSecretStore()
    private var _apiClient: AiApiClient?
    private var apiClient: AiApiClient {
        if let existing = _apiClient { return existing }
        let client = AiApiClient()
        _apiClient = client
        return client
    }
    private var _pipeline: JudgeDraftPipeline?
    private var pipeline: JudgeDraftPipeline {
        if let existing = _pipeline { return existing }
        let p = JudgeDraftPipeline(gateway: apiClient)
        _pipeline = p
        return p
    }
    private let askAiSession = AskAiSession()

    private var _lightHaptic: UIImpactFeedbackGenerator?
    private var _mediumHaptic: UIImpactFeedbackGenerator?
    private var _notifyHaptic: UINotificationFeedbackGenerator?

    private var lightHaptic: UIImpactFeedbackGenerator {
        if let g = _lightHaptic { return g }
        let g = UIImpactFeedbackGenerator(style: .light)
        _lightHaptic = g
        return g
    }

    private var mediumHaptic: UIImpactFeedbackGenerator {
        if let g = _mediumHaptic { return g }
        let g = UIImpactFeedbackGenerator(style: .medium)
        _mediumHaptic = g
        return g
    }

    private var notifyHaptic: UINotificationFeedbackGenerator {
        if let g = _notifyHaptic { return g }
        let g = UINotificationFeedbackGenerator()
        _notifyHaptic = g
        return g
    }

    // MARK: - Darwin IPC Tokens

    private var voiceStateObserver: CueKeyDarwinObserverToken?
    private var screenshotObserver: CueKeyDarwinObserverToken?
    private var liveSnapshotObserver: CueKeyDarwinObserverToken?

    // MARK: - State

    private var config = AiConfig()
    private var selfProfile = SelfProfile()
    private var personas: [PersonaProfile] = PersonaProfile.defaults()
    private var activePersona: PersonaProfile = .generic
    private var scenarioPacks: [ScenarioPack] = BuiltInScenarioPacks.all()
    private var activePack: ScenarioPack = BuiltInScenarioPacks.friends
    private var strings: CueKeyStrings.Pack = CueKeyStrings.forLanguage(.zhCN)
    private var theme: KeyboardTheme = KeyboardTheme.resolve(themeMode: .system, palette: .dynamic, traits: .current)

    private var currentTab: KeyboardTab = .reply
    private var panelState: PanelState = .idle
    private var selectedVoiceMode: VoiceRelayMode = .polish
    private var latestVoiceState: BackgroundVoiceState?
    private var voicePollTimer: Timer?
    private var keyboardDisappearShutdownWorkItem: DispatchWorkItem?
    private var keyboardHiddenAt: Date?

    // Hold-to-Talk Gesture State (in-place visual updates prevent breaking UIControl touch tracking)
    private var isHoldingVoiceButton: Bool = false
    private var voicePressStartDate: Date?
    private var voicePressOriginY: CGFloat = 0
    private var isVoiceInCancelZone: Bool = false
    private var activeVoiceSessionId: String?
    private var voiceButtonIsCompact: Bool = false
    private weak var currentVoicePanelView: UIView?
    private weak var currentVoiceActionButton: UIButton?
    private weak var currentVoiceIconView: UIImageView?
    private weak var currentVoiceSpinner: UIActivityIndicatorView?
    private weak var currentVoicePrimaryLabel: UILabel?
    private weak var currentVoiceStatusDot: UIView?
    private weak var currentVoiceSubLabel: UILabel?
    private weak var currentVoiceWaveformView: VoiceWaveformView?
    private weak var currentVoiceMicOffButton: UIButton?

    // In-memory IPC Snapshot Cache (zero per-frame disk / Keychain I/O storms during layout & renderPanel!)
    private var cachedLiveSnapshot: LiveScreenSnapshot?
    private var cachedScreenshotCache: SharedScreenshotCache?
    private var cachedScreenshotConsumption: ScreenshotConsumptionRecord?
    private var cachedVoiceHeartbeat: BackgroundVoiceHeartbeat?
    private var streamingAskAiPreview: String?
    private weak var streamingAskAiLabel: UILabel?
    private var lastRetryAction: (() -> Void)?

    private var lastContextText: String = ""
    private var lastDetectedContactName: String?
    private var activeDocumentId: UUID?
    private var isSyncingDocumentSession: Bool = false
    private var personaWasAutoBound: Bool = false
    private var clipboardBuffer: [String] = []
    private var undoInsertedLengths: [Int] = []
    private var lastClearedInputForUndo: String?
    private var expandedRefineIndex: Int?
    private var isJudgeExpanded: Bool = false
    private var pendingExtractedFacts: [String] = []
    private var activeTask: Task<Void, Never>?
    private var isPickerVisible: Bool = false
    private var isToolsDrawerExpanded: Bool = KeyboardDashboardPolicy.defaultToolsDrawerExpanded
    private var isSecureFieldActive: Bool = false
    private var clipboardHasTextHint: Bool = false
    private var isQuickSymbolBarExpanded: Bool = false
    private var quickSymbolMode: QuickSymbolMode = .symbols
    private var suppressedLiveSnapshotUpdatedAtMs: Int64 = 0
    private weak var currentLiveBannerView: UIView?
    private weak var currentLiveHeaderLabel: UILabel?
    private weak var currentDraftTile: TactileControl?
    private weak var currentDraftIconBg: UIView?
    private weak var currentDraftIconView: UIImageView?
    private weak var currentDraftTitleLabel: UILabel?
    private weak var currentDraftSubLabel: UILabel?
    private var currentDraftTileDense: Bool = false
    private var hasCompletedInitialAppear: Bool = false
    private var lastBottomBarSignature: String = ""
    private var backspaceHoldWorkItem: DispatchWorkItem?
    private var backspaceRepeatTimer: Timer?

    #if DEBUG
    var debugHasFullAccessOverride: Bool?
    var debugNeedsInputModeSwitchKeyOverride: Bool?
    var debugTextDocumentProxyOverride: UITextDocumentProxy?
    var debugCompactScreenOverride: Bool?

    public override var hasFullAccess: Bool {
        if let overrideVal = debugHasFullAccessOverride {
            return overrideVal
        }
        return super.hasFullAccess
    }

    public override var needsInputModeSwitchKey: Bool {
        if let overrideVal = debugNeedsInputModeSwitchKeyOverride {
            return overrideVal
        }
        return super.needsInputModeSwitchKey
    }

    public override var textDocumentProxy: UITextDocumentProxy {
        if let overrideProxy = debugTextDocumentProxyOverride {
            return overrideProxy
        }
        return super.textDocumentProxy
    }
    #endif

    private var hostScreenBounds: CGRect {
        view.window?.windowScene?.screen.bounds ?? UIScreen.main.bounds
    }

    private var isCompactScreen: Bool {
        #if DEBUG
        if let overrideVal = debugCompactScreenOverride {
            return overrideVal
        }
        #endif
        return hostScreenBounds.height <= 700
    }

    // Floating Toast Overlay (never pushes down 2x2 grid or Voice dock!)
    private let toastContainer = UIControl()
    private let toastIconView = UIImageView()
    private let toastLabel = UILabel()
    private let toastActionButton = UIButton(type: .system)
    private var toastActionHandler: (() -> Void)?
    private var toastHideWorkItem: DispatchWorkItem?
    private var lastObservedScreenshotEpochMs: Int64 = 0

    // MARK: - UI Hierarchy

    private var heightConstraint: NSLayoutConstraint?
    private let rootStack = UIStackView()

    // Top Bar (fixed 36pt — calm CUEKEY-2 dashboard status bar)
    private let topBar = UIView()
    private let contextPickerButton = UIButton(type: .system)
    private let toolsDrawerToggleButton = ShadowKeycapButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let dismissButton = UIButton(type: .system)

    // Middle Content Scroll Area
    private let contentScrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Collapsible Quick Symbol / Numeric Bar (directly above bottom bar, collapsed by default)
    private let quickSymbolBarContainer = UIStackView()
    private let quickSymbolModeButton = UIButton(type: .system)
    private let quickSymbolScrollView = EdgeFadeScrollView()
    private let quickSymbolStack = UIStackView()

    // Bottom Utility Bar (fixed 40pt: @符 + equal-width icon keys + rightmost blue Return/Send key)
    private let bottomBar = UIStackView()
    private let bottomIconStack = UIStackView()
    private let quickSymbolToggleButton = ShadowKeycapButton(type: .system)
    private let undoButton = ShadowKeycapButton(type: .system)
    private let backspaceButton = ShadowKeycapButton(type: .system)
    private let clearInputButton = ShadowKeycapButton(type: .system)
    private let nextKeyboardButton = ShadowKeycapButton(type: .system)
    private let settingsButton = ShadowKeycapButton(type: .system)
    private let returnButton = ShadowKeycapButton(type: .system)

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        reloadSharedState()
        setupViews()
        registerDarwinObservers()
        activeDocumentId = safeDocumentIdentifier()
        if let existingShot = cachedScreenshotCache {
            lastObservedScreenshotEpochMs = existingShot.capturedAtEpochMs
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: KeyboardViewController, _) in
            self.lastBottomBarSignature = ""
            self.applyThemeAndStrings()
            self.renderPanel()
        }
        refreshSecurityState()
        applyThemeAndStrings()
        renderPanel()
    }

    deinit {
        voiceStateObserver?.invalidate()
        screenshotObserver?.invalidate()
        liveSnapshotObserver?.invalidate()
        voicePollTimer?.invalidate()
        backspaceHoldWorkItem?.cancel()
        backspaceRepeatTimer?.invalidate()
        keyboardDisappearShutdownWorkItem?.cancel()
        toastHideWorkItem?.cancel()
        activeTask?.cancel()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keyboardDisappearShutdownWorkItem?.cancel()
        keyboardDisappearShutdownWorkItem = nil
        keyboardHiddenAt = nil
        sharedStore.saveKeyboardHiddenAtEpochMs(nil)

        if hasCompletedInitialAppear {
            reloadSharedState()
            syncActiveDocumentSessionIfNeeded(shouldRender: false)
            refreshSecurityState()
            applyThemeAndStrings()
        } else {
            hasCompletedInitialAppear = true
            syncActiveDocumentSessionIfNeeded(shouldRender: false)
            refreshSecurityState()
        }
        sharedStore.recordKeyboardStatus(hasFullAccess: hasFullAccess)
        updateKeyboardHeightConstraint()
        probeClipboardSilently()
        consumePendingVoiceResultsIfAvailable()
        checkFreshScreenshotArrival(showRecentToast: true)
        renderPanel()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopBackspaceRepeat()
        scheduleKeepAliveShutdownOnKeyboardHideIfNeeded()
    }

    private func scheduleKeepAliveShutdownOnKeyboardHideIfNeeded() {
        let isRecording = latestVoiceState?.status == .recording && (latestVoiceState?.isFresh(maxAgeSeconds: 15) == true)
        guard !isRecording, sharedStore.loadBackgroundVoiceHeartbeat()?.isAlive() == true else { return }

        let hiddenAt = Date()
        keyboardHiddenAt = hiddenAt
        sharedStore.saveKeyboardHiddenAtEpochMs(Int64(hiddenAt.timeIntervalSince1970 * 1000))

        keyboardDisappearShutdownWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let recorded = self.keyboardHiddenAt else { return }
            if Date().timeIntervalSince(recorded) >= BackgroundVoiceHeartbeat.keyboardHideShutdownSeconds - 0.5 {
                self.sharedStore.saveBackgroundVoiceHeartbeat(BackgroundVoiceHeartbeat(isActive: false))
                CueKeyDarwinNotifier.shared.post(.voiceRequestShutdown)
            }
        }
        keyboardDisappearShutdownWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + BackgroundVoiceHeartbeat.keyboardHideShutdownSeconds, execute: work)
    }

    public override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        updateBottomBarControls()
    }

    public override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        guard isViewLoaded else { return }
        syncActiveDocumentSessionIfNeeded(shouldRender: true)
    }

    public override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        guard isViewLoaded else { return }
        syncActiveDocumentSessionIfNeeded(shouldRender: true)
        let wasSecure = isSecureFieldActive
        refreshSecurityState()
        updateBottomBarControls()
        if wasSecure != isSecureFieldActive {
            if isSecureFieldActive {
                activeTask?.cancel()
                panelState = .idle
                isPickerVisible = false
                isToolsDrawerExpanded = false
            }
            renderPanel()
        } else if !isSecureFieldActive && currentTab == .reply && isCurrentlyIdle && !isPickerVisible {
            // Live in-place Draft Pulse safety alert refresh as the user types/deletes/pastes (zero view teardown!)
            refreshDraftPulseTileInPlace()
        }
    }

    /// Nil-safe reader for `UITextDocumentProxy.documentIdentifier`.
    /// UIKit's Objective-C header declares `documentIdentifier` as `nonnull` (`UUID` in Swift),
    /// yet inside real `UIInputViewController` keyboard extensions it returns ObjC `nil` during
    /// `viewDidLoad()` and host-proxy transitions, which otherwise traps Swift's
    /// `UUID._unconditionallyBridgeFromObjectiveC(nil)` with `EXC_BREAKPOINT (SIGTRAP)`.
    private func safeDocumentIdentifier() -> UUID? {
        let proxyObj = textDocumentProxy as AnyObject
        let sel = NSSelectorFromString("documentIdentifier")
        guard proxyObj.responds(to: sel),
              let unmanaged = proxyObj.perform(sel) else {
            return nil
        }
        let rawValue = unmanaged.takeUnretainedValue()
        if let uuid = rawValue as? UUID {
            return uuid
        }
        if let nsuuid = rawValue as? NSUUID {
            return nsuuid as UUID
        }
        return nil
    }

    private var currentDocumentIdString: String? {
        (activeDocumentId ?? safeDocumentIdentifier())?.uuidString
    }

    /// Detects host conversation switches via iOS 16+ `UITextDocumentProxy.documentIdentifier`.
    /// Immediately clears stale results, cancels in-flight async LLM requests, clears Ask AI turns,
    /// and unbinds any auto-bound persona back to generic so Chat A's suggestions never leak into Chat B.
    private func syncActiveDocumentSessionIfNeeded(shouldRender: Bool) {
        guard isViewLoaded, !isSyncingDocumentSession else { return }
        guard let currentDocId = safeDocumentIdentifier() else { return }
        guard let previousDocId = activeDocumentId else {
            activeDocumentId = currentDocId
            return
        }
        guard previousDocId != currentDocId else { return }

        isSyncingDocumentSession = true
        defer { isSyncingDocumentSession = false }

        activeDocumentId = currentDocId
        activeTask?.cancel()
        activeTask = nil
        panelState = .idle
        lastContextText = ""
        lastDetectedContactName = nil
        expandedRefineIndex = nil
        isJudgeExpanded = false
        pendingExtractedFacts = []
        undoInsertedLengths = []
        lastClearedInputForUndo = nil
        isPickerVisible = false
        if KeyboardDashboardPolicy.autoCollapseDrawerOnDocumentSwitch {
            isToolsDrawerExpanded = false
        }
        askAiSession.clear()
        hideToast(animated: false)

        // Switching dialogs / apps immediately suppresses any live-broadcast snapshot from the previous dialog
        // until a brand-new live broadcast frame is captured for the new dialog.
        let currentLiveUpdated = cachedLiveSnapshot?.updatedAtEpochMs ?? 0
        suppressedLiveSnapshotUpdatedAtMs = max(
            suppressedLiveSnapshotUpdatedAtMs,
            max(currentLiveUpdated, Int64(Date().timeIntervalSince1970 * 1000))
        )
        streamingAskAiPreview = nil

        if personaWasAutoBound {
            activePersona = .generic
            personaWasAutoBound = false
            sharedStore.saveActivePersonaId(PersonaProfile.genericId)
            applyThemeAndStrings()
        }

        if shouldRender {
            renderPanel()
        }
    }

    public override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        _pipeline?.clearCache()
        _lightHaptic = nil
        _mediumHaptic = nil
        _notifyHaptic = nil
        clipboardBuffer.removeAll(keepingCapacity: false)
        undoInsertedLengths.removeAll(keepingCapacity: false)
        lastClearedInputForUndo = nil
    }

    // MARK: - iOS 16+ Native UIPasteControl Target (Zero System Paste Banner)

    public override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        guard !isSecureFieldActive && hasFullAccess else { return false }
        return itemProviders.contains {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) ||
            $0.canLoadObject(ofClass: NSString.self)
        }
    }

    public override func paste(itemProviders: [NSItemProvider]) {
        guard !isSecureFieldActive else { return }
        lightHaptic.impactOccurred()
        guard let provider = itemProviders.first(where: {
            $0.canLoadObject(ofClass: NSString.self) ||
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) else {
            panelState = .error("剪贴板中未检测到纯文本内容，请先复制对方的聊天消息。")
            renderPanel()
            return
        }

        provider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
            let text = (object as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                self?.handleZeroPromptPastedText(text)
            }
        }
    }

    private func handleZeroPromptPastedText(_ pasted: String) {
        guard !isSecureFieldActive else { return }
        if currentTab == .askAi {
            guard !pasted.isEmpty else {
                panelState = .error("剪贴板为空，请先复制内容再问 AI。")
                renderPanel()
                return
            }
            runAskAiTurn(question: pasted, sourceTag: "剪贴板")
            return
        }

        var combined = clipboardBuffer
        if !pasted.isEmpty && combined.last != pasted {
            combined.append(pasted)
        }
        guard !combined.isEmpty else {
            panelState = .error("剪贴板为空，请先复制对方的聊天消息。")
            renderPanel()
            return
        }
        clipboardBuffer.removeAll()
        runReplyPipeline(mode: .clipboardReply, contextText: combined.joined(separator: "\n"))
    }

    // MARK: - Darwin IPC Subscriptions

    private func registerDarwinObservers() {
        voiceStateObserver = CueKeyDarwinNotifier.shared.observe(.voiceStateChanged) { [weak self] in
            DispatchQueue.main.async {
                self?.handleDarwinVoiceStateChanged()
            }
        }
        screenshotObserver = CueKeyDarwinNotifier.shared.observe(.screenshotUpdated) { [weak self] in
            DispatchQueue.main.async {
                self?.handleDarwinScreenshotUpdated()
            }
        }
        liveSnapshotObserver = CueKeyDarwinNotifier.shared.observe(.liveSnapshotUpdated) { [weak self] in
            DispatchQueue.main.async {
                guard let self, !self.isSecureFieldActive else { return }
                self.cachedLiveSnapshot = self.sharedStore.loadLiveScreenSnapshot()
                guard self.currentTab == .reply, case .idle = self.panelState, !self.isPickerVisible else { return }
                // Non-destructive in-place text update when Live Banner is already mounted (never rips buttons mid-tap!)
                if let liveCtx = self.activeLiveBannerContext(),
                   self.currentLiveBannerView != nil,
                   let headerLbl = self.currentLiveHeaderLabel {
                    headerLbl.text = "\(self.strings.liveScreenAnalyzePrefix)：「\(String(liveCtx.latestMessage.prefix(22)))」"
                } else {
                    self.updateKeyboardHeightConstraint()
                    self.renderPanel()
                }
            }
        }
    }

    private func handleDarwinScreenshotUpdated() {
        guard !isSecureFieldActive else { return }
        cachedScreenshotCache = sharedStore.loadScreenshotCache()
        cachedScreenshotConsumption = sharedStore.loadScreenshotConsumption()
        let clearedOldResult = checkFreshScreenshotArrival(showRecentToast: false)
        if clearedOldResult || isCurrentlyIdle {
            renderPanel()
        }
    }

    private var isCurrentlyIdle: Bool {
        if case .idle = panelState { return true }
        return false
    }

    @discardableResult
    private func checkFreshScreenshotArrival(showRecentToast: Bool) -> Bool {
        let currentDocStr = currentDocumentIdString
        let validation = ScreenshotCacheGuard.validate(
            cache: cachedScreenshotCache,
            currentDocumentId: currentDocStr,
            lastConsumption: cachedScreenshotConsumption,
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )

        if case .valid(let cache) = validation {
            let ageSeconds = max(0, Int(Date().timeIntervalSince1970 - Double(cache.capturedAtEpochMs) / 1000.0))
            if cache.capturedAtEpochMs > lastObservedScreenshotEpochMs {
                lastObservedScreenshotEpochMs = cache.capturedAtEpochMs
                var clearedOldResult = false
                if !isCurrentlyIdle {
                    // Brand-new screenshot arrived while viewing old result/error -> clear stale result immediately!
                    activeTask?.cancel()
                    activeTask = nil
                    panelState = .idle
                    expandedRefineIndex = nil
                    pendingExtractedFacts = []
                    clearedOldResult = true
                }
                if !showRecentToast || ageSeconds <= 15 {
                    lightHaptic.impactOccurred()
                    let contactHint: String
                    if let name = cache.detectedContactName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                        contactHint = "「\(String(name.prefix(8)))」"
                    } else {
                        contactHint = ""
                    }
                    showToast("已静默读屏\(contactHint) \(cache.totalCharCount) 字，点击读截图即可研判", isError: false, isSuccess: true)
                }
                return clearedOldResult
            }
            return false
        }

        let diag = sharedStore.loadIpcDiagnostics()
        if diag.lastShortcutRunEpochMs > lastObservedScreenshotEpochMs,
           diag.lastShortcutStatus.hasPrefix("失败") {
            lastObservedScreenshotEpochMs = diag.lastShortcutRunEpochMs
            if !showRecentToast {
                showToast("快捷指令\(diag.lastShortcutStatus)", isError: true)
            }
        }
        return false
    }

    #if DEBUG
    public func debugSimulateScreenshotDarwinArrival(animated: Bool = false) {
        lastObservedScreenshotEpochMs = 0
        guard !isSecureFieldActive else { return }
        cachedScreenshotCache = sharedStore.loadScreenshotCache()
        cachedScreenshotConsumption = sharedStore.loadScreenshotConsumption()
        let currentDocStr = currentDocumentIdString
        let validation = ScreenshotCacheGuard.validate(
            cache: cachedScreenshotCache,
            currentDocumentId: currentDocStr,
            lastConsumption: cachedScreenshotConsumption,
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )
        if case .valid(let cache) = validation {
            lastObservedScreenshotEpochMs = cache.capturedAtEpochMs
            if !isCurrentlyIdle {
                activeTask?.cancel()
                activeTask = nil
                panelState = .idle
                expandedRefineIndex = nil
                pendingExtractedFacts = []
            }
            renderPanel()
            let contactHint: String
            if let name = cache.detectedContactName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                contactHint = "「\(String(name.prefix(8)))」"
            } else {
                contactHint = ""
            }
            showToast("已静默读屏\(contactHint) \(cache.totalCharCount) 字，点击读截图即可研判", isError: false, isSuccess: true, animated: animated)
        }
    }

    public func debugTriggerReadShortcutOrLive() {
        handleReadShortcutOrLive()
    }

    public func debugMarkScreenshotConsumedInCurrentDocument(contactName: String? = nil) {
        guard let cache = sharedStore.loadScreenshotCache() else { return }
        cachedScreenshotCache = cache
        let docId = currentDocumentIdString ?? ""
        let rec = ScreenshotConsumptionRecord(
            screenshotEpochMs: cache.capturedAtEpochMs,
            documentId: docId,
            contactName: contactName ?? cache.detectedContactName
        )
        cachedScreenshotConsumption = rec
        sharedStore.saveScreenshotConsumption(rec)
    }

    public func debugApplyContactAutoBinding(detectedName: String?) {
        applyContactAutoBinding(detectedName: detectedName)
    }

    public var debugIsPanelIdle: Bool { isCurrentlyIdle }
    public var debugActivePersonaId: String { activePersona.id }
    public var debugCurrentToastText: String? { toastContainer.isHidden ? nil : toastLabel.text }
    #endif

    private func handleDarwinVoiceStateChanged() {
        guard !isSecureFieldActive else { return }
        cachedVoiceHeartbeat = sharedStore.loadBackgroundVoiceHeartbeat()
        if isHoldingVoiceButton {
            latestVoiceState = sharedStore.loadBackgroundVoiceState()
            refreshCurrentVoiceButtonAppearance()
            return
        }
        consumePendingVoiceResultsIfAvailable()
        syncVoicePollTimerIfNeeded()
        renderPanel()
    }

    private func syncVoicePollTimerIfNeeded() {
        let active = latestVoiceState?.status == .recording || latestVoiceState?.status == .processing
        if active {
            if voicePollTimer == nil {
                voicePollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.pollActiveVoiceState()
                    }
                }
            }
        } else {
            voicePollTimer?.invalidate()
            voicePollTimer = nil
        }
    }

    private func pollActiveVoiceState() {
        guard !isSecureFieldActive else {
            voicePollTimer?.invalidate()
            voicePollTimer = nil
            return
        }
        if isHoldingVoiceButton {
            latestVoiceState = sharedStore.loadBackgroundVoiceState()
            refreshCurrentVoiceButtonAppearance()
            return
        }
        let prevStatus = latestVoiceState?.status
        let prevElapsed = latestVoiceState?.elapsedSeconds ?? 0
        consumePendingVoiceResultsIfAvailable()
        syncVoicePollTimerIfNeeded()
        let newStatus = latestVoiceState?.status
        let newElapsed = latestVoiceState?.elapsedSeconds ?? 0
        if prevStatus != newStatus {
            renderPanel()
        } else if abs(newElapsed - prevElapsed) >= 0.2 {
            refreshCurrentVoiceButtonAppearance()
        }
    }

    // MARK: - State Loading & Security Guard

    private func reloadSharedState() {
        config = sharedStore.loadConfig()
        selfProfile = sharedStore.loadSelfProfile()
        personas = sharedStore.loadPersonas()
        activePersona = sharedStore.activePersona()
        scenarioPacks = sharedStore.loadScenarioPacks()
        activePack = sharedStore.activeScenarioPack()
        strings = CueKeyStrings.forLanguage(config.appLanguage)
        latestVoiceState = sharedStore.loadBackgroundVoiceState()
        cachedVoiceHeartbeat = sharedStore.loadBackgroundVoiceHeartbeat()
        cachedLiveSnapshot = sharedStore.loadLiveScreenSnapshot()
        cachedScreenshotCache = sharedStore.loadScreenshotCache()
        cachedScreenshotConsumption = sharedStore.loadScreenshotConsumption()
    }

    private func refreshSecurityState() {
        let secure = textDocumentProxy.isSecureTextEntry == true
        let contentType = textDocumentProxy.textContentType?.rawValue
        isSecureFieldActive = KeyboardSecurityGuard.shouldBlockAiAndClipboard(
            isSecureTextEntry: secure,
            textContentTypeRawValue: contentType
        )
    }

    /// Uses zero-prompt `hasStrings` only — never reads `UIPasteboard.general.string`.
    private func probeClipboardSilently() {
        guard !isSecureFieldActive && hasFullAccess else {
            clipboardHasTextHint = false
            return
        }
        clipboardHasTextHint = UIPasteboard.general.hasStrings
    }

    /// Returns the active ReplayKit live-screen banner context ONLY when broadcasting is genuinely
    /// running (`isBroadcasting && isHeartbeatAlive()`), has a valid non-noise message, and has NOT
    /// been invalidated by a conversation/app switch (`documentIdentifier` change).
    private func activeLiveBannerContext() -> (snapshot: LiveScreenSnapshot, latestMessage: String)? {
        guard !isSecureFieldActive else { return nil }
        guard let snapshot = cachedLiveSnapshot,
              snapshot.isBroadcasting,
              snapshot.isHeartbeatAlive(),
              snapshot.updatedAtEpochMs > suppressedLiveSnapshotUpdatedAtMs,
              let latest = snapshot.latestOtherMessage,
              !ChatScreenshotLayoutParser.isOcrNoiseFragment(latest) else {
            return nil
        }
        return (snapshot, latest)
    }

    private func isIdleBannerStackDense() -> Bool {
        guard currentTab == .reply, case .idle = panelState, !isSecureFieldActive, !isPickerVisible else {
            return false
        }
        let hasDraftAlert = DraftPulseAnalyzer.analyze(draft: readCurrentInputText()) != nil
        return activeLiveBannerContext() != nil || !hasFullAccess || hasDraftAlert || isToolsDrawerExpanded
    }

    private func updateKeyboardHeightConstraint() {
        let screenHeight = hostScreenBounds.height
        let percent = CGFloat(config.normalizedKeyboardHeightPercent()) / 100.0
        let sectionGap: CGFloat = isCompactScreen ? 5 : CueKeyMetrics.keyboardSectionSpacing
        let quickSymbolExtra: CGFloat = isQuickSymbolBarExpanded ? (CueKeyMetrics.quickSymbolBarHeight + sectionGap) : 0
        let hasActiveLiveBanner = (currentTab == .reply && isCurrentlyIdle && activeLiveBannerContext() != nil)
        let hasNoFullAccessBanner = (!hasFullAccess && !isSecureFieldActive)
        let hasDraftPulseBanner = (currentTab == .reply && isCurrentlyIdle && !isSecureFieldActive && !isPickerVisible
            && DraftPulseAnalyzer.analyze(draft: readCurrentInputText()) != nil)

        let targetHeight: CGFloat
        let denseCompact = isCompactScreen && (hasActiveLiveBanner || hasNoFullAccessBanner || hasDraftPulseBanner || isToolsDrawerExpanded)
        let readScreenH: CGFloat = denseCompact
            ? CueKeyMetrics.primaryReadScreenDenseHeight
            : (isCompactScreen ? CueKeyMetrics.primaryReadScreenCompactHeight : CueKeyMetrics.primaryReadScreenHeight)
        let idleVoiceH: CGFloat = denseCompact
            ? CueKeyMetrics.primaryVoiceDenseHeight
            : (isCompactScreen ? CueKeyMetrics.primaryVoiceCompactHeight : CueKeyMetrics.primaryVoiceHeight)
        let candidateHintH: CGFloat = isCompactScreen
            ? CueKeyMetrics.primaryCandidateSlotCompactHeight
            : CueKeyMetrics.primaryCandidateSlotHeight
        let showCandidateHint = !denseCompact
        let idleContentSpacing: CGFloat = denseCompact ? 5 : (isCompactScreen ? 7 : CueKeyMetrics.idleTileSpacing)
        var idleContentH: CGFloat = readScreenH + idleVoiceH + idleContentSpacing + 6
        if showCandidateHint { idleContentH += candidateHintH + idleContentSpacing }
        if hasActiveLiveBanner { idleContentH += 50 + idleContentSpacing }
        if hasNoFullAccessBanner { idleContentH += 42 + idleContentSpacing }
        if hasDraftPulseBanner { idleContentH += CueKeyMetrics.draftPulseBannerHeight + 2 + idleContentSpacing }
        if isToolsDrawerExpanded && currentTab == .reply && isCurrentlyIdle && !isPickerVisible {
            idleContentH += 118 + idleContentSpacing
        }
        let chromeH: CGFloat = CueKeyMetrics.keyboardVerticalPadding * 2
            + CueKeyMetrics.topBarHeight
            + CueKeyMetrics.bottomBarHeight
            + sectionGap * 2
        let userDelta = CGFloat(config.normalizedKeyboardHeightPercent() - AiConfig.defaultKeyboardHeightPercent) * 1.4
        let snugIdleHeight = max(chromeH + idleContentH + max(0, userDelta), 292)

        if isSecureFieldActive {
            // Password protection shield: snug compact height, zero wasted void
            targetHeight = min(max(292 + quickSymbolExtra, 292), 360)
        } else if isPickerVisible {
            let pickerBase = min(max(screenHeight * percent, 340), 420)
            targetHeight = min(pickerBase + quickSymbolExtra, 474)
        } else if currentTab == .reply && !isCurrentlyIdle {
            // Rich Result / Loading panel: generous viewport so candidates fit cleanly without clipping
            let rawPercentHeight = max(screenHeight * percent, isCompactScreen ? 334 : 368)
            let richBase = min(rawPercentHeight, 424)
            targetHeight = min(richBase + quickSymbolExtra + (hasNoFullAccessBanner ? 42 : 0), 478)
        } else if currentTab == .askAi {
            // Keep Ask AI height rock-steady with Idle on compact screens (zero tab-switch height jump!)
            // and comfortably tall on large Pro Max screens.
            let askBase: CGFloat = isCompactScreen
                ? snugIdleHeight
                : min(max(screenHeight * percent, 340), 400)
            targetHeight = min(askBase + quickSymbolExtra + (hasNoFullAccessBanner && !isCompactScreen ? 42 : 0), 478)
        } else {
            // Idle panel: exact natural height so ZERO dead gray void appears on SE 3 or Pro Max
            targetHeight = min(snugIdleHeight + quickSymbolExtra, 468)
        }

        if let heightConstraint {
            if abs(heightConstraint.constant - targetHeight) > 0.5 {
                heightConstraint.constant = targetHeight
            }
            heightConstraint.priority = UILayoutPriority(999)
        } else {
            let c = view.heightAnchor.constraint(equalToConstant: targetHeight)
            c.priority = UILayoutPriority(999)
            c.isActive = true
            heightConstraint = c
        }
    }

    // MARK: - View Construction (Strict 8pt Grid)

    private func setupViews() {
        rootStack.axis = .vertical
        rootStack.spacing = isCompactScreen ? 5 : CueKeyMetrics.keyboardSectionSpacing
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: CueKeyMetrics.keyboardVerticalPadding),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: CueKeyMetrics.keyboardHorizontalPadding),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -CueKeyMetrics.keyboardHorizontalPadding),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -CueKeyMetrics.keyboardVerticalPadding)
        ])

        setupTopBar()
        setupMiddleScroll()
        setupQuickSymbolBar()
        setupBottomBar()

        rootStack.addArrangedSubview(topBar)
        rootStack.addArrangedSubview(contentScrollView)
        rootStack.addArrangedSubview(quickSymbolBarContainer)
        rootStack.addArrangedSubview(bottomBar)

        setupFloatingToastOverlay()
    }

    private func setupFloatingToastOverlay() {
        toastContainer.isHidden = true
        toastContainer.alpha = 0
        toastContainer.isOpaque = true
        toastContainer.layer.cornerRadius = 12
        toastContainer.layer.borderWidth = 0
        toastContainer.layer.shadowColor = UIColor.black.cgColor
        toastContainer.layer.shadowOpacity = 0.28
        toastContainer.layer.shadowOffset = CGSize(width: 0, height: 4)
        toastContainer.layer.shadowRadius = 10
        toastContainer.translatesAutoresizingMaskIntoConstraints = false
        toastContainer.addTarget(self, action: #selector(handleDismissToast), for: .touchUpInside)

        toastIconView.contentMode = .scaleAspectFit
        toastIconView.setContentHuggingPriority(.required, for: .horizontal)
        toastIconView.isUserInteractionEnabled = false

        toastLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.numberOfLines = 2
        toastLabel.lineBreakMode = .byTruncatingTail
        toastLabel.isUserInteractionEnabled = false

        var actionCfg = UIButton.Configuration.filled()
        actionCfg.cornerStyle = .capsule
        actionCfg.baseBackgroundColor = UIColor.white.withAlphaComponent(0.22)
        actionCfg.baseForegroundColor = .white
        actionCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        toastActionButton.configuration = actionCfg
        toastActionButton.isHidden = true
        toastActionButton.setContentHuggingPriority(.required, for: .horizontal)
        toastActionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        toastActionButton.addTarget(self, action: #selector(handleToastActionTap), for: .touchUpInside)

        let hStack = UIStackView(arrangedSubviews: [toastIconView, toastLabel, toastActionButton])
        hStack.axis = .horizontal
        hStack.alignment = .center
        hStack.spacing = 8
        hStack.translatesAutoresizingMaskIntoConstraints = false
        toastContainer.addSubview(hStack)
        view.addSubview(toastContainer)

        NSLayoutConstraint.activate([
            hStack.topAnchor.constraint(equalTo: toastContainer.topAnchor, constant: 10),
            hStack.bottomAnchor.constraint(equalTo: toastContainer.bottomAnchor, constant: -10),
            hStack.leadingAnchor.constraint(equalTo: toastContainer.leadingAnchor, constant: 12),
            hStack.trailingAnchor.constraint(equalTo: toastContainer.trailingAnchor, constant: -12),

            toastContainer.topAnchor.constraint(equalTo: contentScrollView.topAnchor, constant: 4),
            toastContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            toastContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12)
        ])
    }

    private func showToast(
        _ message: String,
        isError: Bool = true,
        isSuccess: Bool = false,
        actionTitle: String? = nil,
        actionHandler: (() -> Void)? = nil,
        animated: Bool = true
    ) {
        toastHideWorkItem?.cancel()
        toastContainer.layer.removeAllAnimations()
        // 100% opaque high-contrast background + pure white text (never translucent, never red-on-red!)
        if isError {
            toastContainer.backgroundColor = UIColor(red: 0.78, green: 0.16, blue: 0.16, alpha: 1.0)
        } else if isSuccess {
            toastContainer.backgroundColor = UIColor(red: 0.11, green: 0.54, blue: 0.29, alpha: 1.0)
        } else {
            toastContainer.backgroundColor = UIColor(white: 0.16, alpha: 1.0)
        }
        toastIconView.image = symbolImage(isError ? CueKeySymbols.warning : CueKeySymbols.checkmark, size: 15, weight: .semibold)
        toastIconView.tintColor = .white
        toastLabel.textColor = .white
        toastLabel.text = message

        if let actionTitle, !actionTitle.isEmpty, let actionHandler {
            var cfg = toastActionButton.configuration ?? UIButton.Configuration.filled()
            var attr = AttributedString(actionTitle)
            attr.font = .systemFont(ofSize: 11.5, weight: .semibold)
            cfg.attributedTitle = attr
            toastActionButton.configuration = cfg
            toastActionButton.isHidden = false
            self.toastActionHandler = actionHandler
        } else {
            toastActionButton.isHidden = true
            self.toastActionHandler = nil
        }

        toastContainer.isHidden = false
        view.bringSubviewToFront(toastContainer)

        if animated {
            UIView.animate(withDuration: 0.18) {
                self.toastContainer.alpha = 1
            }
        } else {
            toastContainer.alpha = 1
        }

        let work = DispatchWorkItem { [weak self] in
            self?.hideToast(animated: true)
        }
        toastHideWorkItem = work
        let stayDuration: TimeInterval = (actionTitle != nil) ? 5.0 : 3.5
        DispatchQueue.main.asyncAfter(deadline: .now() + stayDuration, execute: work)
    }

    @objc private func handleToastActionTap() {
        let handler = toastActionHandler
        hideToast(animated: true)
        handler?()
    }

    @objc private func handleDismissToast() {
        hideToast(animated: true)
    }

    private func hideToast(animated: Bool = true) {
        toastHideWorkItem?.cancel()
        toastHideWorkItem = nil
        toastActionHandler = nil
        toastActionButton.isHidden = true
        toastContainer.layer.removeAllAnimations()
        if animated && !toastContainer.isHidden && toastContainer.alpha > 0.01 {
            UIView.animate(withDuration: 0.18, animations: {
                self.toastContainer.alpha = 0
            }, completion: { _ in
                self.toastContainer.isHidden = true
            })
        } else {
            toastContainer.alpha = 0
            toastContainer.isHidden = true
        }
    }

    private func setupTopBar() {
        let barStack = UIStackView()
        barStack.axis = .horizontal
        barStack.alignment = .center
        barStack.spacing = CueKeyMetrics.topBarSpacing
        barStack.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(barStack)

        NSLayoutConstraint.activate([
            barStack.topAnchor.constraint(equalTo: topBar.topAnchor),
            barStack.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            barStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            barStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: CueKeyMetrics.topBarHeight)
        ])

        // Left: calm passive context status pill (or 1-tap "← 回消息" when in Ask AI mode)
        var pickerCfg = UIButton.Configuration.plain()
        pickerCfg.titleLineBreakMode = .byTruncatingTail
        pickerCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        contextPickerButton.configuration = pickerCfg
        contextPickerButton.layer.borderWidth = 0
        contextPickerButton.contentHorizontalAlignment = .leading
        contextPickerButton.titleLabel?.numberOfLines = 1
        contextPickerButton.titleLabel?.lineBreakMode = .byTruncatingTail
        contextPickerButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contextPickerButton.setContentHuggingPriority(.defaultLow, for: .horizontal)
        contextPickerButton.heightAnchor.constraint(equalToConstant: CueKeyMetrics.topControlHeight).isActive = true
        contextPickerButton.addTarget(self, action: #selector(handleContextStatusTap), for: .touchUpInside)

        // Center-right: 1-tap expandable Secondary Tools Drawer toggle (collapsed by default!)
        var toolsCfg = UIButton.Configuration.plain()
        toolsCfg.cornerStyle = .fixed
        toolsCfg.background.cornerRadius = CueKeyMetrics.topControlHeight / 2
        toolsCfg.imagePadding = 4
        toolsCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        toolsDrawerToggleButton.configuration = toolsCfg
        toolsDrawerToggleButton.accessibilityIdentifier = "cuekey_tools_drawer_toggle"
        toolsDrawerToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        toolsDrawerToggleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        toolsDrawerToggleButton.heightAnchor.constraint(equalToConstant: CueKeyMetrics.topControlHeight).isActive = true
        toolsDrawerToggleButton.addTarget(self, action: #selector(handleToggleToolsDrawer), for: .touchUpInside)

        // Right: contextual Clear button (hidden in clean Idle) + always-available Dismiss button
        configureSquareTopButton(clearButton)
        clearButton.setImage(symbolImage(CueKeySymbols.clear, size: 13, weight: .medium), for: .normal)
        clearButton.accessibilityLabel = strings.clearPanel
        clearButton.addTarget(self, action: #selector(handleClearPanel), for: .touchUpInside)

        configureSquareTopButton(dismissButton)
        dismissButton.setImage(symbolImage(CueKeySymbols.dismissKeyboard, size: 14, weight: .medium), for: .normal)
        dismissButton.accessibilityLabel = strings.dismissKeyboardAccessibility
        dismissButton.addTarget(self, action: #selector(handleDismissKeyboard), for: .touchUpInside)

        barStack.addArrangedSubview(contextPickerButton)
        barStack.addArrangedSubview(toolsDrawerToggleButton)
        barStack.addArrangedSubview(clearButton)
        barStack.addArrangedSubview(dismissButton)
    }

    private func configureSquareTopButton(_ button: UIButton) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.layer.cornerRadius = CueKeyMetrics.topIconButtonSize / 2
        button.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        button.clipsToBounds = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: CueKeyMetrics.topIconButtonSize),
            button.heightAnchor.constraint(equalToConstant: CueKeyMetrics.topIconButtonSize)
        ])
    }

    private func setupMiddleScroll() {
        contentScrollView.showsVerticalScrollIndicator = false
        contentScrollView.alwaysBounceVertical = true
        contentScrollView.translatesAutoresizingMaskIntoConstraints = false

        contentStack.axis = .vertical
        contentStack.spacing = isCompactScreen ? 6 : CueKeyMetrics.idleTileSpacing
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentScrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: contentScrollView.topAnchor, constant: 2),
            contentStack.leadingAnchor.constraint(equalTo: contentScrollView.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: contentScrollView.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: contentScrollView.bottomAnchor, constant: -2),
            contentStack.widthAnchor.constraint(equalTo: contentScrollView.widthAnchor)
        ])
    }

    private func setupQuickSymbolBar() {
        quickSymbolBarContainer.axis = .horizontal
        quickSymbolBarContainer.alignment = .center
        quickSymbolBarContainer.spacing = 6
        quickSymbolBarContainer.isHidden = !isQuickSymbolBarExpanded
        quickSymbolBarContainer.heightAnchor.constraint(equalToConstant: CueKeyMetrics.quickSymbolBarHeight).isActive = true

        // Left fixed mode switch button (123 <-> @符 / @#)
        var modeCfg = UIButton.Configuration.plain()
        modeCfg.cornerStyle = .fixed
        modeCfg.background.cornerRadius = CueKeyMetrics.quickSymbolButtonCornerRadius
        modeCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        quickSymbolModeButton.configuration = modeCfg
        quickSymbolModeButton.setContentHuggingPriority(.required, for: .horizontal)
        quickSymbolModeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        quickSymbolModeButton.addTarget(self, action: #selector(handleToggleQuickSymbolMode), for: .touchUpInside)
        NSLayoutConstraint.activate([
            quickSymbolModeButton.heightAnchor.constraint(equalToConstant: CueKeyMetrics.quickSymbolButtonHeight),
            quickSymbolModeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: CueKeyMetrics.quickSymbolWideKeyMinWidth)
        ])

        // Right horizontally scrollable strip of quick symbol / numeric keys
        quickSymbolScrollView.showsHorizontalScrollIndicator = false
        quickSymbolScrollView.alwaysBounceHorizontal = true
        quickSymbolScrollView.translatesAutoresizingMaskIntoConstraints = false
        quickSymbolScrollView.heightAnchor.constraint(equalToConstant: CueKeyMetrics.quickSymbolButtonHeight).isActive = true

        quickSymbolStack.axis = .horizontal
        quickSymbolStack.alignment = .center
        quickSymbolStack.spacing = 5
        quickSymbolStack.translatesAutoresizingMaskIntoConstraints = false
        quickSymbolScrollView.addSubview(quickSymbolStack)

        NSLayoutConstraint.activate([
            quickSymbolStack.topAnchor.constraint(equalTo: quickSymbolScrollView.topAnchor),
            quickSymbolStack.bottomAnchor.constraint(equalTo: quickSymbolScrollView.bottomAnchor),
            quickSymbolStack.leadingAnchor.constraint(equalTo: quickSymbolScrollView.leadingAnchor),
            quickSymbolStack.trailingAnchor.constraint(equalTo: quickSymbolScrollView.trailingAnchor),
            quickSymbolStack.heightAnchor.constraint(equalTo: quickSymbolScrollView.heightAnchor)
        ])

        quickSymbolBarContainer.addArrangedSubview(quickSymbolModeButton)
        quickSymbolBarContainer.addArrangedSubview(quickSymbolScrollView)
    }

    private func rebuildQuickSymbolBarButtons() {
        let modeTitle = QuickSymbolCatalog.modeSwitchTitle(for: quickSymbolMode, strings: strings)
        var modeCfg = quickSymbolModeButton.configuration ?? UIButton.Configuration.plain()
        modeCfg.cornerStyle = .fixed
        modeCfg.background.cornerRadius = CueKeyMetrics.quickSymbolButtonCornerRadius
        modeCfg.background.backgroundColor = theme.secondaryKeyBackground
        modeCfg.background.strokeColor = theme.border
        modeCfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
        var modeAttr = AttributedString(modeTitle)
        modeAttr.font = .systemFont(ofSize: 12, weight: .semibold)
        modeCfg.attributedTitle = modeAttr
        modeCfg.baseForegroundColor = theme.primaryText
        quickSymbolModeButton.configuration = modeCfg
        theme.applyKeycapElevation(to: quickSymbolModeButton, cornerRadius: CueKeyMetrics.quickSymbolButtonCornerRadius)
        quickSymbolModeButton.accessibilityLabel = modeTitle

        quickSymbolStack.arrangedSubviews.forEach { v in
            quickSymbolStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        let catalogItems = QuickSymbolCatalog.items(for: quickSymbolMode)
        for (idx, item) in catalogItems.enumerated() {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.plain()
            cfg.cornerStyle = .fixed
            cfg.background.cornerRadius = CueKeyMetrics.quickSymbolButtonCornerRadius
            // Restrained accent tint for @ key instead of screaming solid blue block
            cfg.background.backgroundColor = item.isPrimary ? theme.accentSoft : theme.cardBackground
            cfg.background.strokeColor = item.isPrimary ? theme.accent.withAlphaComponent(0.35) : theme.cardBorder
            cfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
            let labelText = item.localizedLabel(using: strings)
            var attr = AttributedString(labelText)
            attr.font = .systemFont(ofSize: item.isWide ? 12 : 15, weight: item.isPrimary ? .bold : .medium)
            cfg.attributedTitle = attr
            cfg.contentInsets = NSDirectionalEdgeInsets(
                top: 0,
                leading: item.isWide ? 10 : 6,
                bottom: 0,
                trailing: item.isWide ? 10 : 6
            )
            cfg.baseForegroundColor = item.isPrimary ? theme.accent : theme.primaryText
            btn.configuration = cfg
            theme.applyKeycapElevation(to: btn, cornerRadius: CueKeyMetrics.quickSymbolButtonCornerRadius)
            btn.tag = idx
            btn.accessibilityIdentifier = "quick_symbol_\(item.id)"
            btn.accessibilityLabel = labelText
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.addTarget(self, action: #selector(handleTapQuickSymbol(_:)), for: .touchUpInside)

            let minW = item.isWide ? CueKeyMetrics.quickSymbolWideKeyMinWidth : CueKeyMetrics.quickSymbolMinKeyWidth
            NSLayoutConstraint.activate([
                btn.heightAnchor.constraint(equalToConstant: CueKeyMetrics.quickSymbolButtonHeight),
                btn.widthAnchor.constraint(greaterThanOrEqualToConstant: minW)
            ])
            quickSymbolStack.addArrangedSubview(btn)
        }
    }

    private func setupBottomBar() {
        let barSpacing: CGFloat = isCompactScreen ? CueKeyMetrics.bottomBarCompactSpacing : CueKeyMetrics.bottomBarSpacing
        bottomBar.axis = .horizontal
        bottomBar.distribution = .fill
        bottomBar.alignment = .center
        bottomBar.spacing = barSpacing
        bottomBar.heightAnchor.constraint(equalToConstant: CueKeyMetrics.bottomBarHeight).isActive = true

        bottomIconStack.axis = .horizontal
        bottomIconStack.distribution = .fillEqually
        bottomIconStack.alignment = .center
        bottomIconStack.spacing = barSpacing

        // Leftmost collapsible quick symbol toggle (@符 / @#) + 5 equal-width icon keys
        let leftKeys = [quickSymbolToggleButton, undoButton, backspaceButton, clearInputButton, nextKeyboardButton, settingsButton]
        for btn in leftKeys {
            configureBottomIconButton(btn)
            bottomIconStack.addArrangedSubview(btn)
        }

        // Rightmost primary hardware-proportioned Return / Send key
        var retCfg = UIButton.Configuration.filled()
        retCfg.cornerStyle = .fixed
        retCfg.background.cornerRadius = CueKeyMetrics.bottomButtonCornerRadius
        retCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        returnButton.configuration = retCfg
        returnButton.setContentHuggingPriority(.required, for: .horizontal)
        returnButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let returnWidth: CGFloat = isCompactScreen ? 62 : 76
        NSLayoutConstraint.activate([
            returnButton.heightAnchor.constraint(equalToConstant: CueKeyMetrics.bottomButtonHeight),
            returnButton.widthAnchor.constraint(equalToConstant: returnWidth)
        ])

        bottomBar.addArrangedSubview(bottomIconStack)
        bottomBar.addArrangedSubview(returnButton)

        quickSymbolToggleButton.addTarget(self, action: #selector(handleToggleQuickSymbolBar), for: .touchUpInside)
        undoButton.addTarget(self, action: #selector(handleUndo), for: .touchUpInside)
        // Backspace supports BOTH single tap AND long-press continuous repeat deletion!
        backspaceButton.addTarget(self, action: #selector(handleBackspaceTouchDown), for: .touchDown)
        backspaceButton.addTarget(self, action: #selector(handleBackspaceTouchEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        clearInputButton.addTarget(self, action: #selector(handleClearInput), for: .touchUpInside)
        nextKeyboardButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        nextKeyboardButton.addTarget(self, action: #selector(handleNextKeyboardTap), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(handleOpenSettings), for: .touchUpInside)
        returnButton.addTarget(self, action: #selector(handleReturnKeyTap), for: .touchUpInside)
    }

    private func configureBottomIconButton(_ button: UIButton) {
        var cfg = UIButton.Configuration.plain()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = CueKeyMetrics.bottomButtonCornerRadius
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        button.configuration = cfg
        button.heightAnchor.constraint(equalToConstant: CueKeyMetrics.bottomButtonHeight).isActive = true
    }

    private func setBottomIconButtonStyle(_ button: UIButton, symbol: String, accessibilityLabel: String) {
        var cfg = button.configuration ?? UIButton.Configuration.plain()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = CueKeyMetrics.bottomButtonCornerRadius
        cfg.background.backgroundColor = theme.cardBackground
        cfg.background.strokeColor = theme.cardBorder
        cfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
        cfg.image = symbolImage(symbol, size: 15, weight: .regular)
        cfg.baseForegroundColor = theme.primaryText
        button.configuration = cfg
        button.accessibilityLabel = accessibilityLabel
        theme.applyKeycapElevation(to: button, cornerRadius: CueKeyMetrics.bottomButtonCornerRadius)
    }

    private func updateBottomBarControls(force: Bool = false) {
        // On non-notch / Home-button devices (iPhone SE, needsInputModeSwitchKey == true),
        // the globe switch-keyboard key MUST ALWAYS remain visible in EVERY state!
        let showGlobe = KeyboardSecurityGuard.shouldShowInKeyboardSwitchKey(
            needsInputModeSwitchKey: needsInputModeSwitchKey
        )
        let returnRaw = (textDocumentProxy.returnKeyType ?? .default).rawValue
        let sig = "\(showGlobe)|\(returnRaw)|\(config.appLanguage.rawValue)|\(isQuickSymbolBarExpanded)|\(theme.isDark)"
        guard force || sig != lastBottomBarSignature else { return }
        lastBottomBarSignature = sig

        nextKeyboardButton.isHidden = !showGlobe

        let returnTitle = CueKeyFormatter.returnKeyTitle(
            forReturnKeyTypeRawValue: returnRaw,
            language: config.appLanguage
        )
        var retCfg = returnButton.configuration ?? UIButton.Configuration.filled()
        retCfg.cornerStyle = .fixed
        retCfg.background.cornerRadius = CueKeyMetrics.bottomButtonCornerRadius
        var attrTitle = AttributedString(returnTitle)
        attrTitle.font = .systemFont(ofSize: isCompactScreen ? 13.5 : 14, weight: .semibold)
        retCfg.attributedTitle = attrTitle
        retCfg.baseBackgroundColor = theme.accent
        retCfg.baseForegroundColor = .white
        returnButton.configuration = retCfg
        theme.applyKeycapElevation(to: returnButton, cornerRadius: CueKeyMetrics.bottomButtonCornerRadius, prominent: true)
        returnButton.accessibilityLabel = returnTitle

        updateQuickSymbolToggleAppearance()
    }

    private func updateQuickSymbolToggleAppearance() {
        var cfg = quickSymbolToggleButton.configuration ?? UIButton.Configuration.plain()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = CueKeyMetrics.bottomButtonCornerRadius
        var attr = AttributedString(strings.btnQuickSymbol)
        attr.font = .systemFont(ofSize: 12.5, weight: .semibold)
        cfg.attributedTitle = attr
        cfg.titleLineBreakMode = .byClipping
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        // Restrained accent-soft tint when expanded instead of screaming solid blue block
        cfg.baseForegroundColor = isQuickSymbolBarExpanded ? theme.accent : theme.primaryText
        cfg.background.backgroundColor = isQuickSymbolBarExpanded ? theme.accentSoft : theme.cardBackground
        cfg.background.strokeColor = isQuickSymbolBarExpanded
            ? theme.accent.withAlphaComponent(0.45)
            : theme.cardBorder
        cfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
        quickSymbolToggleButton.configuration = cfg
        quickSymbolToggleButton.titleLabel?.numberOfLines = 1
        theme.applyKeycapElevation(to: quickSymbolToggleButton, cornerRadius: CueKeyMetrics.bottomButtonCornerRadius)
        quickSymbolToggleButton.accessibilityLabel = strings.btnQuickSymbol
        quickSymbolBarContainer.isHidden = !isQuickSymbolBarExpanded
    }

    private func applyThemeAndStrings() {
        theme = KeyboardTheme.resolve(themeMode: config.themeMode, palette: config.colorPalette, traits: traitCollection)
        view.backgroundColor = theme.background

        updateTopBarAppearance()

        setBottomIconButtonStyle(undoButton, symbol: CueKeySymbols.undo, accessibilityLabel: strings.btnUndo)
        setBottomIconButtonStyle(backspaceButton, symbol: CueKeySymbols.backspace, accessibilityLabel: strings.btnBackspace)
        setBottomIconButtonStyle(clearInputButton, symbol: CueKeySymbols.clearInput, accessibilityLabel: strings.btnClearInput)
        setBottomIconButtonStyle(nextKeyboardButton, symbol: CueKeySymbols.globe, accessibilityLabel: strings.btnSwitchKeyboard)
        setBottomIconButtonStyle(settingsButton, symbol: CueKeySymbols.settings, accessibilityLabel: strings.btnSettings)
        if isQuickSymbolBarExpanded {
            rebuildQuickSymbolBarButtons()
        }
        updateBottomBarControls(force: true)
    }

    private func updateTopBarAppearance() {
        var pickerCfg = contextPickerButton.configuration ?? UIButton.Configuration.plain()
        pickerCfg.cornerStyle = .fixed
        pickerCfg.background.cornerRadius = CueKeyMetrics.topControlHeight / 2
        if currentTab == .askAi {
            pickerCfg.image = symbolImage(CueKeySymbols.chevronLeft, size: 11, weight: .semibold)
            pickerCfg.imagePlacement = .leading
            pickerCfg.imagePadding = 4
            pickerCfg.background.backgroundColor = theme.accentSoft
            pickerCfg.background.strokeColor = theme.accent.withAlphaComponent(0.32)
            pickerCfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
            var titleAttr = AttributedString("\(strings.backToReply) · \(strings.modeAskAi)")
            titleAttr.font = .systemFont(ofSize: 12, weight: .semibold)
            pickerCfg.attributedTitle = titleAttr
            pickerCfg.baseForegroundColor = theme.accent
        } else {
            let pillText = CueKeyFormatter.formatContextPillTitle(
                packName: activePack.name,
                personaName: activePersona.name,
                isGenericPersona: activePersona.isGeneric
            )
            pickerCfg.image = nil
            pickerCfg.background.backgroundColor = theme.surface.withAlphaComponent(theme.isDark ? 0.78 : 0.72)
            pickerCfg.background.strokeColor = theme.border
            pickerCfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
            var titleAttr = AttributedString(pillText)
            titleAttr.font = .systemFont(ofSize: 12, weight: .medium)
            pickerCfg.attributedTitle = titleAttr
            pickerCfg.baseForegroundColor = theme.secondaryText
        }
        pickerCfg.titleLineBreakMode = .byTruncatingTail
        contextPickerButton.configuration = pickerCfg
        contextPickerButton.titleLabel?.numberOfLines = 1

        let drawerActive = isToolsDrawerExpanded || isPickerVisible
        var toolsCfg = toolsDrawerToggleButton.configuration ?? UIButton.Configuration.plain()
        toolsCfg.cornerStyle = .fixed
        toolsCfg.background.cornerRadius = CueKeyMetrics.topControlHeight / 2
        toolsCfg.image = symbolImage(drawerActive ? CueKeySymbols.chevronUp : CueKeySymbols.sliders, size: 11.5, weight: .semibold)
        toolsCfg.imagePlacement = .leading
        toolsCfg.imagePadding = 4
        let toolsLabel = drawerActive ? strings.toolsDrawerCollapse : strings.toolsDrawerExpand
        var toolsAttr = AttributedString(toolsLabel)
        toolsAttr.font = .systemFont(ofSize: 12, weight: .semibold)
        toolsCfg.attributedTitle = toolsAttr
        toolsCfg.titleLineBreakMode = .byClipping
        toolsCfg.background.backgroundColor = drawerActive ? theme.accentSoft : theme.cardBackground
        toolsCfg.background.strokeColor = drawerActive ? theme.accent.withAlphaComponent(0.45) : theme.cardBorder
        toolsCfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
        toolsCfg.baseForegroundColor = drawerActive ? theme.accent : theme.primaryText
        toolsDrawerToggleButton.configuration = toolsCfg
        toolsDrawerToggleButton.accessibilityLabel = toolsLabel
        theme.applyKeycapElevation(to: toolsDrawerToggleButton, cornerRadius: CueKeyMetrics.topControlHeight / 2)

        clearButton.isHidden = !KeyboardDashboardPolicy.shouldShowClearButton(
            isIdle: isCurrentlyIdle,
            isAskAi: currentTab == .askAi,
            askAiTurnCount: askAiSession.history().count
        )
        clearButton.accessibilityLabel = strings.clearPanel
        dismissButton.accessibilityLabel = strings.dismissKeyboardAccessibility

        for iconBtn in [clearButton, dismissButton] {
            iconBtn.tintColor = theme.secondaryText
            iconBtn.backgroundColor = theme.cardBackground
            iconBtn.layer.borderColor = theme.cardBorder.cgColor
            theme.applyKeycapElevation(to: iconBtn, cornerRadius: CueKeyMetrics.topIconButtonSize / 2)
        }
    }

    private func symbolImage(_ name: String, size: CGFloat, weight: UIImage.SymbolWeight = .medium) -> UIImage? {
        let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: weight)
        return UIImage(systemName: name, withConfiguration: cfg)
    }

    // MARK: - Panel Rendering

    private func renderPanel() {
        currentLiveBannerView = nil
        currentLiveHeaderLabel = nil
        currentDraftTile = nil
        currentDraftIconBg = nil
        currentDraftIconView = nil
        currentDraftTitleLabel = nil
        currentDraftSubLabel = nil
        currentVoicePanelView = nil
        currentVoiceActionButton = nil
        currentVoiceIconView = nil
        currentVoiceSpinner = nil
        currentVoicePrimaryLabel = nil
        currentVoiceStatusDot = nil
        currentVoiceSubLabel = nil
        currentVoiceWaveformView = nil
        currentVoiceMicOffButton = nil
        streamingAskAiLabel = nil
        contentStack.arrangedSubviews.forEach { v in
            contentStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        updateKeyboardHeightConstraint()
        updateTopBarAppearance()
        let denseCompact = isCompactScreen && (isIdleBannerStackDense() || currentTab == .askAi)
        contentStack.spacing = denseCompact ? 5 : (isCompactScreen ? 7 : CueKeyMetrics.idleTileSpacing)
        contentScrollView.showsVerticalScrollIndicator = !isSecureFieldActive && (currentTab == .askAi || !isCurrentlyIdle || isToolsDrawerExpanded || isPickerVisible)

        // Guideline 4.4.1 Strict Password Guard: hide all AI / Clipboard / Voice controls
        if isSecureFieldActive {
            hideToast(animated: false)
            topBar.isUserInteractionEnabled = false
            topBar.alpha = 0.45
            contentStack.addArrangedSubview(makePasswordProtectionCard())
            updateBottomBarControls()
            return
        }

        topBar.isUserInteractionEnabled = true
        topBar.alpha = 1.0

        if !hasFullAccess {
            contentStack.addArrangedSubview(makeFullAccessBanner())
        }

        if isPickerVisible {
            contentStack.addArrangedSubview(makeScenarioPersonaPickerCard())
            updateBottomBarControls()
            return
        }

        switch currentTab {
        case .askAi:
            hideToast(animated: false)
            if isToolsDrawerExpanded {
                contentStack.addArrangedSubview(makeSecondaryToolsDrawer(forResult: nil))
            }
            renderAskAiPanel()
        case .reply:
            renderReplyPanel()
        }
        updateBottomBarControls()
    }

    private func renderReplyPanel() {
        switch panelState {
        case .idle:
            renderReplyIdle()
        case .loading(let status, let stagedJudge):
            hideToast(animated: false)
            contentStack.addArrangedSubview(makeLoadingRow(status: status))
            if let stagedJudge {
                contentStack.addArrangedSubview(makeJudgeCard(stagedJudge))
                contentStack.addArrangedSubview(ShimmerSkeletonCard(theme: theme))
                contentStack.addArrangedSubview(ShimmerSkeletonCard(theme: theme))
            } else {
                contentStack.addArrangedSubview(ShimmerSkeletonCard(theme: theme))
                contentStack.addArrangedSubview(ShimmerSkeletonCard(theme: theme))
            }
        case .result(let response):
            hideToast(animated: false)
            if let notice = response.fallbackUsedNotice, !notice.isEmpty {
                contentStack.addArrangedSubview(makeCompactNoticeBanner(
                    symbol: CueKeySymbols.bolt,
                    text: notice
                ))
            }
            contentStack.addArrangedSubview(makeJudgeCard(response.judge))
            if canOfferMemorySave() {
                contentStack.addArrangedSubview(makeExtractedFactsCard(pendingExtractedFacts))
            }
            if isToolsDrawerExpanded {
                contentStack.addArrangedSubview(makeSecondaryToolsDrawer(forResult: response))
            }
            // Physical Key ③: Direct-Tap Candidate Cards (100% full-width when drawer is collapsed)
            for (idx, candidate) in response.candidates.enumerated() {
                contentStack.addArrangedSubview(makeCandidateCard(candidate: candidate, index: idx))
            }
            // Compact bottom primary dock keeps Key ① (Read Screen) + Key ② (Hold-to-Talk Voice) at thumb reach
            contentStack.addArrangedSubview(makeResultPrimaryActionDock())
        case .error(let msg):
            // Reset to idle and show actionable floating Toast so primary keys are NEVER clipped!
            panelState = .idle
            updateKeyboardHeightConstraint()
            updateTopBarAppearance()
            renderReplyIdle()
            let (actionTitle, actionHandler) = resolveToastAction(forError: msg)
            showToast(msg, isError: true, actionTitle: actionTitle, actionHandler: actionHandler)
        }
    }

    private func canOfferMemorySave() -> Bool {
        guard !pendingExtractedFacts.isEmpty else { return false }
        if !activePersona.isGeneric {
            return ContactPersonaMatcher.canWriteFactsToPersona(activePersona: activePersona, lastDetectedContactName: lastDetectedContactName)
        }
        // Zero-Friction Auto-Memory: even when activePersona is generic, if OCR detected a real contact name,
        // offer 1-tap auto-create + save!
        let contact = (lastDetectedContactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return contact.count >= 2
    }

    private func resolveToastAction(forError msg: String) -> (String?, (() -> Void)?) {
        let lower = msg.lowercased()
        if lower.contains("允许完全访问") || lower.contains("允許完全取用") || lower.contains("allow full access") {
            return (strings.noFullAccessActionTitle, { [weak self] in self?.handleOpenSettings() })
        }
        if lower.contains("api key") || lower.contains("401") || lower.contains("密钥") || lower.contains("未配置") {
            return ("去配置", { [weak self] in self?.handleOpenSettings() })
        }
        if let retry = lastRetryAction,
           (lower.contains("超时") || lower.contains("timeout") || lower.contains("429") || lower.contains("网络") || lower.contains("限流") || lower.contains("50") || lower.contains("失败")) {
            return ("重试", retry)
        }
        return (nil, nil)
    }

    private func renderReplyIdle() {
        // 1. On-demand ReplayKit Live Screen Banner — shown ONLY when broadcast is actively running
        //    with live heartbeat and has not been superseded by switching to a different chat/app.
        let liveContext = activeLiveBannerContext()
        let hasDraftAlert = DraftPulseAnalyzer.analyze(draft: readCurrentInputText()) != nil
        let denseCompact = isCompactScreen && (liveContext != nil || !hasFullAccess || hasDraftAlert || isToolsDrawerExpanded)
        if let liveContext {
            let card = makeLiveScreenCard(snapshot: liveContext.snapshot, latestMessage: liveContext.latestMessage)
            currentLiveBannerView = card
            contentStack.addArrangedSubview(card)
        }

        // 2. On-demand Pre-Send Draft Pulse Safety Strip (hidden 0pt when input box is empty/safe;
        //    surfaces immediately in-place on textDidChange when PII / chasing / over-promise is detected!)
        let draftAlertBanner = makeInteractiveDraftPulseTile(dense: denseCompact)
        contentStack.addArrangedSubview(draftAlertBanner)

        // 3. Collapsible Secondary Tools Drawer (collapsed by default — holds Scenario/Persona,
        //    Reply Language, Voice Direct/Polish, OCR/VL toggle, Ask AI, Clipboard, Draft Check & Icebreaker)
        if isToolsDrawerExpanded {
            contentStack.addArrangedSubview(makeSecondaryToolsDrawer(forResult: nil))
        }

        // 4. Physical Key ①: Read Screen -> Suggestions (large full-width blind-pressable Hero key;
        //    preserves live status & anti-crosstalk / stale-screenshot alerts!)
        let currentDocStr = currentDocumentIdString
        let shotValidation = ScreenshotCacheGuard.validate(
            cache: cachedScreenshotCache,
            currentDocumentId: currentDocStr,
            lastConsumption: cachedScreenshotConsumption,
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )
        let liveSnapshot = cachedLiveSnapshot
        let liveAlive = liveSnapshot?.isHeartbeatAlive() == true
        let liveCapturedCount = liveSnapshot?.recentOtherMessages.count ?? 0
        let readPresentation = KeyboardDashboardPolicy.resolveReadScreenPresentation(
            liveAlive: liveAlive,
            liveCapturedCount: liveCapturedCount,
            shotValidation: shotValidation,
            language: config.appLanguage,
            strings: strings,
            hasFullAccess: hasFullAccess
        )
        contentStack.addArrangedSubview(makePrimaryReadScreenKey(presentation: readPresentation, dense: denseCompact))

        // 5. Physical Key ②: Hold-to-Talk Voice Input (full-width Hero key without inline Direct/Polish clutter;
        //    preserves hold-to-talk, slide-up cancel, 60s auto mic-off & one-tap Mic Off!)
        contentStack.addArrangedSubview(makeNoJumpVoicePanel(compact: false, dense: denseCompact))

        // 6. Physical Key ③ Readiness Slot (calm 1-line cue for direct candidate tap; omitted in dense SE stack
        //    so stacked banners / expanded drawer NEVER clip vertically!)
        if !denseCompact {
            contentStack.addArrangedSubview(makePrimaryCandidateReadinessSlot(isCompact: isCompactScreen))
        }
    }

    private func renderAskAiPanel() {
        let row = UIStackView(arrangedSubviews: [
            makeUniformChipButton(symbol: CueKeySymbols.keyboardInput, title: strings.askFromInput, action: #selector(handleAskFromInput)),
            makeZeroPromptCompactPasteButton(),
            makeUniformChipButton(symbol: CueKeySymbols.screenshot, title: strings.askFromScreenshot, action: #selector(handleAskFromScreenshot))
        ])
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.spacing = 6
        contentStack.addArrangedSubview(row)

        if let streamPreview = streamingAskAiPreview, !streamPreview.isEmpty {
            let (streamCard, streamLbl) = makeStreamingBannerCard(
                symbol: CueKeySymbols.icebreaker,
                text: "AI：\(streamPreview)"
            )
            streamingAskAiLabel = streamLbl
            contentStack.addArrangedSubview(streamCard)
        } else if case .loading(let status, _) = panelState {
            contentStack.addArrangedSubview(makeLoadingRow(status: status))
        } else if case .error(let msg) = panelState {
            contentStack.addArrangedSubview(makeBannerCard(
                symbol: CueKeySymbols.warning,
                text: msg,
                bg: theme.cautionBg,
                fg: theme.cautionText,
                compact: true
            ))
        }

        let turns = askAiSession.history()
        if turns.isEmpty {
            contentStack.addArrangedSubview(makeBannerCard(
                symbol: CueKeySymbols.tip,
                text: "随时问 AI（多轮对话）：在输入框打字、点上方粘贴或轻点背面截屏后即可直接提问。",
                bg: theme.cardBackground,
                fg: theme.secondaryText,
                compact: true
            ))
        } else {
            for turn in turns.suffix(isCompactScreen ? 3 : 4) {
                let prefix = turn.role == AskAiSession.roleUser ? "我：\(turn.content)" : "AI：\(turn.content)"
                let bg = turn.role == AskAiSession.roleUser ? theme.accentSoft : theme.cardBackground
                contentStack.addArrangedSubview(makeBannerCard(
                    symbol: turn.role == AskAiSession.roleUser ? CueKeySymbols.keyboardInput : CueKeySymbols.icebreaker,
                    text: prefix,
                    bg: bg,
                    fg: theme.primaryText,
                    compact: true
                ))
            }
            if askAiSession.lastAssistantReply() != nil {
                let insertBtn = makeUniformChipButton(
                    symbol: CueKeySymbols.insertReply,
                    title: strings.insertLastAnswer,
                    highlighted: true,
                    action: #selector(handleInsertLastAskAiReply)
                )
                contentStack.addArrangedSubview(insertBtn)
            }
        }
        contentStack.addArrangedSubview(makeNoJumpVoicePanel(compact: true, dense: isCompactScreen))
    }

    // MARK: - Native UI Component Builders (Strict 8pt Grid & SF Symbols)

    private func makePasswordProtectionCard() -> UIView {
        let card = UIView()
        card.backgroundColor = theme.cardBackground
        card.layer.cornerRadius = CueKeyMetrics.cardCornerRadius
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.border.cgColor

        let icon = UIImageView(image: symbolImage(CueKeySymbols.passwordLock, size: 28, weight: .semibold))
        icon.tintColor = theme.accent
        icon.contentMode = .scaleAspectFit

        let title = UILabel()
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = theme.primaryText
        title.text = "密码输入保护中 · 请切回系统键盘"
        title.textAlignment = .center

        let subtitle = UILabel()
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = theme.secondaryText
        subtitle.text = "已自动屏蔽联网研判、语音与剪贴板读取，保障隐私安全。"
        subtitle.textAlignment = .center
        subtitle.numberOfLines = 0

        let switchBtn = makeUniformChipButton(
            symbol: CueKeySymbols.globe,
            title: "切回系统键盘",
            highlighted: true,
            action: #selector(handleNextKeyboardTap)
        )

        let stack = UIStackView(arrangedSubviews: [icon, title, subtitle, switchBtn])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16)
        ])
        return card
    }

    private func makeFullAccessBanner() -> UIView {
        let card = UIView()
        card.backgroundColor = theme.cautionBg
        card.layer.cornerRadius = CueKeyMetrics.cardCornerRadius
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.cautionText.withAlphaComponent(0.3).cgColor

        let icon = UIImageView(image: symbolImage(CueKeySymbols.fullAccessBanner, size: 15, weight: .semibold))
        icon.tintColor = theme.cautionText
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = theme.cautionText
        label.text = strings.fullAccessBannerCompactText
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail

        let openBtn = makeUniformChipButton(
            symbol: CueKeySymbols.settings,
            title: strings.noFullAccessActionTitle,
            highlighted: false,
            action: #selector(handleOpenSettings)
        )
        openBtn.setContentHuggingPriority(.required, for: .horizontal)
        openBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [icon, label, openBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8)
        ])
        return card
    }

    private func makeInteractiveDraftPulseTile(dense: Bool) -> UIView {
        let tile = TactileControl()
        tile.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        theme.applyKeycapElevation(to: tile, cornerRadius: 10)
        tile.heightAnchor.constraint(equalToConstant: CueKeyMetrics.draftPulseBannerHeight).isActive = true
        tile.addTarget(self, action: #selector(handleDraftCheck), for: .touchUpInside)

        let iconBg = UIView()
        iconBg.layer.cornerRadius = 7
        iconBg.layer.cornerCurve = .continuous
        iconBg.isUserInteractionEnabled = false
        NSLayoutConstraint.activate([
            iconBg.widthAnchor.constraint(equalToConstant: 24),
            iconBg.heightAnchor.constraint(equalToConstant: 24)
        ])

        let iconView = UIImageView()
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBg.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor)
        ])

        let titleLabel = UILabel()
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.isUserInteractionEnabled = false

        let subLabel = UILabel()
        subLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subLabel.isUserInteractionEnabled = false

        let hStack = UIStackView(arrangedSubviews: [iconBg, titleLabel, subLabel])
        hStack.axis = .horizontal
        hStack.alignment = .center
        hStack.spacing = 7
        hStack.isUserInteractionEnabled = false
        hStack.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(hStack)
        NSLayoutConstraint.activate([
            hStack.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 10),
            hStack.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -10),
            hStack.centerYAnchor.constraint(equalTo: tile.centerYAnchor)
        ])

        currentDraftTile = tile
        currentDraftIconBg = iconBg
        currentDraftIconView = iconView
        currentDraftTitleLabel = titleLabel
        currentDraftSubLabel = subLabel
        currentDraftTileDense = dense
        refreshDraftPulseTileInPlace(updateHeight: false)
        return tile
    }

    private func refreshDraftPulseTileInPlace(updateHeight: Bool = true) {
        guard let tile = currentDraftTile,
              let iconBg = currentDraftIconBg,
              let iconView = currentDraftIconView,
              let titleLabel = currentDraftTitleLabel,
              let subLabel = currentDraftSubLabel else { return }

        let iconPt: CGFloat = 13.5
        let pulse = DraftPulseAnalyzer.analyze(draft: readCurrentInputText())
        let wasHidden = tile.isHidden

        if let pulse, KeyboardDashboardPolicy.shouldShowDraftPulseAlert(signal: pulse) {
            let tint: UIColor
            let normalBg: UIColor
            let symbolName: String
            let tintTitle: Bool
            switch pulse.severity {
            case .privacyAlert:
                tint = theme.riskHigh
                normalBg = theme.riskHighSoft
                symbolName = "exclamationmark.shield.fill"
                tintTitle = true
            case .cautionAmber:
                tint = theme.riskMid
                normalBg = theme.riskMidSoft
                symbolName = "waveform.path.ecg"
                tintTitle = true
            case .calmInfo:
                tint = theme.accent
                normalBg = theme.accentSoft
                symbolName = CueKeySymbols.draftCheck
                tintTitle = false
            }
            tile.isHidden = false
            tile.normalBackgroundColor = normalBg
            tile.highlightedBackgroundColor = theme.surface
            tile.layer.borderColor = tint.withAlphaComponent(theme.isDark ? 0.48 : 0.36).cgColor
            iconBg.backgroundColor = tint.withAlphaComponent(theme.isDark ? 0.24 : 0.14)
            iconView.image = symbolImage(symbolName, size: iconPt, weight: .semibold)
            iconView.tintColor = tint
            titleLabel.textColor = tintTitle ? tint : theme.primaryText
            titleLabel.text = pulse.shortTitle
            subLabel.textColor = tint
            subLabel.text = "· \(pulse.subtitle)"
        } else {
            tile.isHidden = true
            titleLabel.text = nil
            subLabel.text = nil
        }

        if updateHeight && wasHidden != tile.isHidden {
            let nowDense = isCompactScreen && isIdleBannerStackDense()
            if KeyboardDashboardPolicy.shouldReRenderOnDraftPulseVisibilityChange(
                isCompactScreen: isCompactScreen,
                wasDenseCompact: currentDraftTileDense,
                nowDenseCompact: nowDense,
                isHoldingVoiceButton: isHoldingVoiceButton
            ) {
                renderPanel()
            } else {
                updateKeyboardHeightConstraint()
                view.setNeedsLayout()
            }
        }
    }

    // MARK: - CUEKEY-2 Primary 3-Key Dashboard & Collapsible Secondary Drawer

    /// Physical Key ①: Full-width blind-pressable "读屏出建议" Hero tactile key.
    /// Surfaces live broadcast readiness, fresh screenshot stats, or anti-crosstalk / stale alerts on demand.
    private func makePrimaryReadScreenKey(
        presentation: KeyboardDashboardPolicy.ReadScreenKeyPresentation,
        dense: Bool
    ) -> UIView {
        let tile = TactileControl()
        let isAlert = (presentation.badge == .crossChatAlert || presentation.badge == .expiredAlert || presentation.badge == .noFullAccessAlert)
        let tint: UIColor = isAlert ? theme.riskMid : theme.accent
        let normalBg: UIColor
        if isAlert {
            normalBg = theme.riskMidSoft
        } else if presentation.isHighlighted {
            normalBg = theme.accentSoft
        } else {
            normalBg = theme.cardBackground
        }
        tile.normalBackgroundColor = normalBg
        tile.highlightedBackgroundColor = (presentation.isHighlighted || isAlert)
            ? tint.withAlphaComponent(theme.isDark ? 0.28 : 0.18)
            : theme.surface
        tile.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        tile.layer.borderColor = ((presentation.isHighlighted || isAlert) ? tint.withAlphaComponent(0.45) : theme.cardBorder).cgColor
        theme.applyKeycapElevation(to: tile, cornerRadius: CueKeyMetrics.voicePanelCornerRadius, prominent: presentation.isHighlighted)

        let tileH: CGFloat = dense
            ? CueKeyMetrics.primaryReadScreenDenseHeight
            : (isCompactScreen ? CueKeyMetrics.primaryReadScreenCompactHeight : CueKeyMetrics.primaryReadScreenHeight)
        tile.heightAnchor.constraint(equalToConstant: tileH).isActive = true
        tile.accessibilityIdentifier = "cuekey_primary_read_screen"
        tile.addTarget(self, action: #selector(handleReadShortcutOrLive), for: .touchUpInside)

        let iconBoxSize: CGFloat = dense ? 30 : 36
        let iconBg = UIView()
        iconBg.backgroundColor = (presentation.isHighlighted || isAlert)
            ? tint.withAlphaComponent(theme.isDark ? 0.26 : 0.15)
            : theme.accentSoft
        iconBg.layer.cornerRadius = dense ? 8 : 10
        iconBg.layer.cornerCurve = .continuous
        iconBg.isUserInteractionEnabled = false
        NSLayoutConstraint.activate([
            iconBg.widthAnchor.constraint(equalToConstant: iconBoxSize),
            iconBg.heightAnchor.constraint(equalToConstant: iconBoxSize)
        ])

        let iconSymbol = isAlert ? CueKeySymbols.warning : CueKeySymbols.screenshot
        let iconView = UIImageView(image: symbolImage(iconSymbol, size: dense ? 15 : 18, weight: .semibold))
        iconView.tintColor = tint
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBg.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor)
        ])

        let titleLabel = UILabel()
        titleLabel.font = .systemFont(ofSize: dense ? 14 : 15.5, weight: .semibold)
        titleLabel.textColor = isAlert ? tint : theme.primaryText
        titleLabel.text = strings.primaryReadScreenTitle
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false

        let subLabel = UILabel()
        subLabel.font = .systemFont(ofSize: dense ? 11 : 11.5, weight: (presentation.isHighlighted || isAlert) ? .medium : .regular)
        subLabel.textColor = (presentation.isHighlighted || isAlert) ? tint : theme.secondaryText
        subLabel.text = presentation.subtitle
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.isUserInteractionEnabled = false

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subLabel])
        textStack.axis = .vertical
        textStack.spacing = dense ? 1 : 2.5
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.isUserInteractionEnabled = false

        var rowItems: [UIView] = [iconBg, textStack]
        if presentation.badge == .ready || isAlert {
            let badgeContainer = UIView()
            badgeContainer.backgroundColor = isAlert
                ? theme.riskMid.withAlphaComponent(theme.isDark ? 0.28 : 0.16)
                : theme.accent.withAlphaComponent(theme.isDark ? 0.28 : 0.16)
            badgeContainer.layer.cornerRadius = 10
            badgeContainer.layer.cornerCurve = .continuous
            badgeContainer.isUserInteractionEnabled = false
            badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
            badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

            let badgeLabel = UILabel()
            badgeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
            badgeLabel.textColor = tint
            if presentation.badge == .noFullAccessAlert {
                badgeLabel.text = strings.primaryReadScreenNoFullAccessBadge
            } else {
                badgeLabel.text = isAlert ? strings.primaryReadScreenAlertBadge : strings.primaryReadScreenReadyBadge
            }
            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            badgeContainer.addSubview(badgeLabel)
            NSLayoutConstraint.activate([
                badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 4),
                badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -4),
                badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 8),
                badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -8)
            ])
            rowItems.append(badgeContainer)
        } else {
            let chevron = UIImageView(image: symbolImage(CueKeySymbols.chevronRight, size: 12, weight: .semibold))
            chevron.tintColor = theme.tertiaryText
            chevron.setContentHuggingPriority(.required, for: .horizontal)
            chevron.isUserInteractionEnabled = false
            rowItems.append(chevron)
        }

        let hStack = UIStackView(arrangedSubviews: rowItems)
        hStack.axis = .horizontal
        hStack.alignment = .center
        hStack.spacing = dense ? 9 : 11
        hStack.isUserInteractionEnabled = false
        hStack.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(hStack)
        NSLayoutConstraint.activate([
            hStack.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 12),
            hStack.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -12),
            hStack.centerYAnchor.constraint(equalTo: tile.centerYAnchor)
        ])
        return tile
    }

    /// Physical Key ③ Idle Readiness Slot: calm single-row visual anchor explaining direct candidate insertion.
    private func makePrimaryCandidateReadinessSlot(isCompact: Bool) -> UIView {
        let slot = TactileControl()
        slot.normalBackgroundColor = theme.surface.withAlphaComponent(theme.isDark ? 0.65 : 0.70)
        slot.highlightedBackgroundColor = theme.surface
        slot.layer.cornerRadius = 10
        slot.layer.cornerCurve = .continuous
        slot.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        slot.layer.borderColor = theme.border.cgColor
        slot.heightAnchor.constraint(
            equalToConstant: isCompact ? CueKeyMetrics.primaryCandidateSlotCompactHeight : CueKeyMetrics.primaryCandidateSlotHeight
        ).isActive = true
        slot.accessibilityIdentifier = "cuekey_primary_candidate_slot"
        slot.addTarget(self, action: #selector(handlePrimaryCandidateSlotTap), for: .touchUpInside)

        let icon = UIImageView(image: symbolImage(CueKeySymbols.textBubble, size: 13.5, weight: .medium))
        icon.tintColor = theme.secondaryText
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.isUserInteractionEnabled = false

        let titleLabel = UILabel()
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = theme.secondaryText
        titleLabel.text = strings.primaryCandidateSlotTitle
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.isUserInteractionEnabled = false

        let subLabel = UILabel()
        subLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subLabel.textColor = theme.tertiaryText
        subLabel.text = "· \(strings.primaryCandidateSlotSub)"
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subLabel.isUserInteractionEnabled = false

        let row = UIStackView(arrangedSubviews: [icon, titleLabel, subLabel])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: slot.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: slot.trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
        ])
        return slot
    }

    /// Collapsible Secondary Tools Drawer (collapsed by default).
    /// Houses ALL low-frequency / advanced controls so 100% of CueKey features remain 1-tap reachable:
    /// - Row 1: Scenario & Persona Picker (with Profile Create/Manage) + Reply Language cycle
    /// - Row 2: Voice Direct/Polish toggle + OCR/Cloud VL toggle + Ask AI/Reply mode switch
    /// - Row 3 (Idle): Zero-prompt Clipboard (UIPasteControl) + Draft Check + Icebreaker
    /// - Row 3+4 (Result): Tone Switcher + Refresh Batch + Quick Refines + Custom Edit ("提要求改")
    private func makeSecondaryToolsDrawer(forResult response: PipelineResponse?) -> UIView {
        let card = ShadowCardView()
        card.backgroundColor = theme.cardBackground
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.cardBorder.cgColor
        card.accessibilityIdentifier = "cuekey_secondary_tools_drawer"
        theme.applyKeycapElevation(to: card, cornerRadius: CueKeyMetrics.drawerCornerRadius)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 7),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -7),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8)
        ])

        // Row 1: Scenario & Persona Dropdown + Reply Language Switch
        let pillText = CueKeyFormatter.formatContextPillTitle(
            packName: activePack.name,
            personaName: activePersona.name,
            isGenericPersona: activePersona.isGeneric
        )
        let scenarioBtn = makeUniformChipButton(
            symbol: CueKeySymbols.personMemory,
            title: "\(pillText) ▾",
            highlighted: false,
            nested: true,
            action: #selector(handleTogglePicker)
        )
        scenarioBtn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scenarioBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scenarioBtn.titleLabel?.lineBreakMode = .byTruncatingTail
        scenarioBtn.accessibilityIdentifier = "cuekey_drawer_scenario_persona"

        let langTitle = "\(strings.targetLangPrefix)·\(config.replyLanguage.shortBadge(for: config.appLanguage))"
        let langBtn = makeUniformChipButton(
            symbol: CueKeySymbols.globeLang,
            title: langTitle,
            highlighted: config.replyLanguage != .auto,
            nested: config.replyLanguage == .auto,
            action: #selector(handleCycleLanguage)
        )
        langBtn.setContentHuggingPriority(.required, for: .horizontal)
        langBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        langBtn.accessibilityIdentifier = "cuekey_drawer_language"

        let row1 = UIStackView(arrangedSubviews: [scenarioBtn, langBtn])
        row1.axis = .horizontal
        row1.alignment = .center
        row1.spacing = 6
        stack.addArrangedSubview(row1)

        // Row 2: Voice Direct/Polish + OCR/VL Toggle + Ask AI / Reply Mode
        let isVoiceDirect = (selectedVoiceMode == .direct)
        let voiceBusy = isVoiceChannelBusy
        let voiceModeBtn = makeUniformChipButton(
            symbol: CueKeySymbols.mic,
            title: isVoiceDirect ? strings.drawerVoiceDirect : strings.drawerVoicePolish,
            highlighted: isVoiceDirect,
            nested: !isVoiceDirect,
            action: #selector(handleToggleVoiceModeFromDrawer)
        )
        voiceModeBtn.isEnabled = !voiceBusy
        voiceModeBtn.alpha = voiceBusy ? 0.5 : 1.0
        voiceModeBtn.accessibilityIdentifier = "cuekey_drawer_voice_mode"

        let isCloudVL = (config.screenshotEngineMode == .alwaysCloudVL)
        let vlBtn = makeUniformChipButton(
            symbol: CueKeySymbols.eye,
            title: isCloudVL ? strings.drawerEngineVl : strings.drawerEngineOcr,
            highlighted: isCloudVL,
            nested: !isCloudVL,
            action: #selector(handleToggleVlEngineFromDrawer)
        )
        vlBtn.accessibilityIdentifier = "cuekey_drawer_vl_toggle"

        let isAskAi = (currentTab == .askAi)
        let modeBtn = makeUniformChipButton(
            symbol: isAskAi ? CueKeySymbols.chevronLeft : CueKeySymbols.icebreaker,
            title: isAskAi ? strings.backToReply : strings.modeAskAi,
            highlighted: isAskAi,
            nested: !isAskAi,
            action: #selector(handleToggleAskAiMode)
        )
        modeBtn.accessibilityIdentifier = "cuekey_drawer_ask_ai"

        let row2 = UIStackView(arrangedSubviews: [voiceModeBtn, vlBtn, modeBtn])
        row2.axis = .horizontal
        row2.distribution = .fillEqually
        row2.spacing = 6
        stack.addArrangedSubview(row2)

        // Row 3: Context-specific advanced tools
        if let response {
            stack.addArrangedSubview(makeToneSwitcherRow(activeTone: response.activeTone, recommended: response.judge.recommendedTones))
            stack.addArrangedSubview(makeDrawerRefineRow())
        } else if currentTab == .reply {
            let clipBtn = makeZeroPromptCompactPasteButton()
            let draftBtn = makeUniformChipButton(
                symbol: CueKeySymbols.draftCheck,
                title: strings.actionDraftCheckShort,
                nested: true,
                action: #selector(handleDraftCheck)
            )
            draftBtn.accessibilityIdentifier = "cuekey_drawer_draft_check"
            let iceBtn = makeUniformChipButton(
                symbol: CueKeySymbols.icebreaker,
                title: strings.actionIcebreakerShort,
                nested: true,
                action: #selector(handleIcebreaker)
            )
            iceBtn.accessibilityIdentifier = "cuekey_drawer_icebreaker"

            let row3 = UIStackView(arrangedSubviews: [clipBtn, draftBtn, iceBtn])
            row3.axis = .horizontal
            row3.distribution = .fillEqually
            row3.spacing = 6
            stack.addArrangedSubview(row3)
        }

        return card
    }

    /// Horizontal Quick-Refine + Custom-Edit ("提要求改") strip inside the expanded Secondary Drawer in Result state.
    private func makeDrawerRefineRow() -> UIView {
        let container = UIStackView()
        container.axis = .horizontal
        container.alignment = .center
        container.spacing = 6
        container.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight).isActive = true

        let scroll = EdgeFadeScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -14),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor),
            scroll.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight)
        ])

        for (rIdx, refine) in activePack.quickRefines.enumerated() {
            let chip = makeUniformChipButton(symbol: nil, title: refine.label, nested: true, action: #selector(handleQuickRefineTap(_:)))
            // Targets top candidate (index 0) by default from the drawer
            chip.tag = rIdx
            stack.addArrangedSubview(chip)
        }

        let customEditBtn = makeUniformChipButton(
            symbol: CueKeySymbols.pencilRefine,
            title: strings.drawerCustomRefineBtn,
            highlighted: false,
            nested: true,
            action: #selector(handleCustomRefineFromInput)
        )
        customEditBtn.accessibilityIdentifier = "cuekey_drawer_custom_refine"
        customEditBtn.setContentHuggingPriority(.required, for: .horizontal)
        customEditBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        container.addArrangedSubview(scroll)
        container.addArrangedSubview(customEditBtn)
        return container
    }

    /// Compact bottom action dock in Result state pairing Physical Key ① (Read Screen) + Physical Key ② (Hold-to-Talk Voice).
    private func makeResultPrimaryActionDock() -> UIView {
        let readBtn = ShadowKeycapButton(type: .system)
        var cfg = UIButton.Configuration.plain()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = 12
        cfg.background.backgroundColor = theme.cardBackground
        cfg.background.strokeColor = theme.cardBorder
        cfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
        cfg.image = symbolImage(CueKeySymbols.screenshot, size: 13.5, weight: .semibold)
        cfg.imagePadding = 4
        var attr = AttributedString(strings.primaryReadScreenCompact)
        attr.font = .systemFont(ofSize: 12.5, weight: .semibold)
        cfg.attributedTitle = attr
        cfg.baseForegroundColor = theme.primaryText
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        readBtn.configuration = cfg
        theme.applyKeycapElevation(to: readBtn, cornerRadius: 12)
        readBtn.setContentHuggingPriority(.required, for: .horizontal)
        readBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        readBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
        readBtn.addTarget(self, action: #selector(handleReadShortcutOrLive), for: .touchUpInside)

        let voicePanel = makeNoJumpVoicePanel(compact: true)

        let dock = UIStackView(arrangedSubviews: [readBtn, voicePanel])
        dock.axis = .horizontal
        dock.alignment = .center
        dock.spacing = 6
        return dock
    }

    private func makeZeroPromptCompactPasteButton() -> UIView {
        if !hasFullAccess {
            return makeUniformChipButton(symbol: "lock.fill", title: strings.actionReadClipboard, highlighted: false, nested: true, action: #selector(handleOpenSettings))
        }
        // Styled capsule container with crisp visible fallback behind native UIPasteControl
        // so snapshot rendering or pasteboardd warm-up NEVER shows a blank white gap!
        let wrapper = ShadowCardView()
        wrapper.backgroundColor = theme.accent
        theme.applyKeycapElevation(to: wrapper, cornerRadius: CueKeyMetrics.chipCornerRadius, prominent: true)
        wrapper.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight).isActive = true

        let fallbackIcon = UIImageView(image: symbolImage(CueKeySymbols.clipboard, size: 11, weight: .semibold))
        fallbackIcon.tintColor = .white
        let fallbackLabel = UILabel()
        fallbackLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        fallbackLabel.textColor = .white
        fallbackLabel.text = strings.actionReadClipboard
        fallbackLabel.numberOfLines = 1
        fallbackLabel.lineBreakMode = .byTruncatingTail
        let fallbackStack = UIStackView(arrangedSubviews: [fallbackIcon, fallbackLabel])
        fallbackStack.axis = .horizontal
        fallbackStack.alignment = .center
        fallbackStack.spacing = 4
        fallbackStack.isUserInteractionEnabled = false
        fallbackStack.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(fallbackStack)

        let pasteCfg = UIPasteControl.Configuration()
        pasteCfg.displayMode = .iconAndLabel
        pasteCfg.cornerStyle = .capsule
        pasteCfg.baseBackgroundColor = theme.accent
        pasteCfg.baseForegroundColor = .white
        let pasteControl = UIPasteControl(configuration: pasteCfg)
        pasteControl.target = self
        pasteControl.layer.cornerRadius = CueKeyMetrics.chipCornerRadius
        pasteControl.clipsToBounds = true
        pasteControl.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(pasteControl)

        NSLayoutConstraint.activate([
            fallbackStack.centerXAnchor.constraint(equalTo: wrapper.centerXAnchor),
            fallbackStack.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
            fallbackStack.leadingAnchor.constraint(greaterThanOrEqualTo: wrapper.leadingAnchor, constant: 6),
            fallbackStack.trailingAnchor.constraint(lessThanOrEqualTo: wrapper.trailingAnchor, constant: -6),
            pasteControl.topAnchor.constraint(equalTo: wrapper.topAnchor),
            pasteControl.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
            pasteControl.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            pasteControl.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor)
        ])
        return wrapper
    }

    /// Unified Hold-to-Talk Voice Panel (Hero in Idle; compact 44pt strip in Result / Ask AI).
    /// Supports `.touchDown` -> `.touchDrag*` (slide up >= 60pt to red cancel zone) -> `.touchUp*` / `.touchCancel`
    /// with in-place UI updates so touch tracking is never interrupted mid-hold.
    private func makeNoJumpVoicePanel(compact: Bool = false, dense: Bool = false) -> UIView {
        let heartbeatAlive = cachedVoiceHeartbeat?.isAlive() == true
        let voiceState = latestVoiceState
        let isProcessing = !isHoldingVoiceButton && voiceState?.status == .processing && (voiceState?.isFresh(maxAgeSeconds: 45) == true)

        let panel = ShadowCardView()
        panel.backgroundColor = theme.cardBackground
        panel.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        panel.layer.borderColor = theme.cardBorder.cgColor
        theme.applyKeycapElevation(to: panel, cornerRadius: compact ? 12 : CueKeyMetrics.voicePanelCornerRadius)
        let panelMinH: CGFloat = compact
            ? (dense ? 42 : 44)
            : (dense ? CueKeyMetrics.primaryVoiceDenseHeight : (isCompactScreen ? CueKeyMetrics.primaryVoiceCompactHeight : CueKeyMetrics.primaryVoiceHeight))
        let voiceBtnH: CGFloat = compact
            ? 34
            : (dense ? 44 : (isCompactScreen ? 52 : 56))
        panel.heightAnchor.constraint(greaterThanOrEqualToConstant: panelMinH).isActive = true

        // Full-width Hold-to-Talk Voice Action Button (Direct/Polish toggle moved to Secondary Tools Drawer!)
        let voiceBtn = UIButton(type: .system)
        voiceBtn.layer.cornerRadius = compact ? 9 : 11
        voiceBtn.layer.cornerCurve = .continuous
        voiceBtn.heightAnchor.constraint(equalToConstant: voiceBtnH).isActive = true
        voiceBtn.accessibilityIdentifier = "cuekey_primary_voice_hold"
        voiceBtn.addTarget(self, action: #selector(handleVoiceTouchDown(_:forEvent:)), for: .touchDown)
        voiceBtn.addTarget(self, action: #selector(handleVoiceTouchDrag(_:forEvent:)), for: [.touchDragInside, .touchDragOutside])
        voiceBtn.addTarget(self, action: #selector(handleVoiceTouchUp(_:)), for: [.touchUpInside, .touchUpOutside])
        voiceBtn.addTarget(self, action: #selector(handleVoiceTouchCancel(_:)), for: .touchCancel)

        let micIcon = UIImageView(image: symbolImage(CueKeySymbols.mic, size: compact ? 15 : 17, weight: .semibold))
        micIcon.contentMode = .scaleAspectFit
        micIcon.isUserInteractionEnabled = false
        NSLayoutConstraint.activate([
            micIcon.widthAnchor.constraint(equalToConstant: compact ? 18 : 20),
            micIcon.heightAnchor.constraint(equalToConstant: compact ? 18 : 20)
        ])

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.hidesWhenStopped = true
        spinner.isUserInteractionEnabled = false

        let primaryLabel = UILabel()
        primaryLabel.font = .systemFont(ofSize: compact ? 12.5 : 13.5, weight: .semibold)
        primaryLabel.lineBreakMode = .byTruncatingTail
        primaryLabel.isUserInteractionEnabled = false

        let statusDot = UIView()
        statusDot.layer.cornerRadius = 3.5
        statusDot.isUserInteractionEnabled = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7)
        ])

        let subLabel = UILabel()
        subLabel.font = .systemFont(ofSize: compact ? 10 : 11, weight: .medium)
        subLabel.lineBreakMode = .byTruncatingTail
        subLabel.isUserInteractionEnabled = false

        let waveformView = VoiceWaveformView()
        waveformView.isHidden = true
        waveformView.setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            waveformView.widthAnchor.constraint(equalToConstant: 26),
            waveformView.heightAnchor.constraint(equalToConstant: 16)
        ])

        let subRow = UIStackView(arrangedSubviews: [statusDot, subLabel, waveformView])
        subRow.axis = .horizontal
        subRow.alignment = .center
        subRow.spacing = 5
        subRow.isUserInteractionEnabled = false

        let textCol = UIStackView(arrangedSubviews: compact ? [primaryLabel] : [primaryLabel, subRow])
        textCol.axis = .vertical
        textCol.spacing = 2
        textCol.isUserInteractionEnabled = false

        let leadingStack = UIStackView(arrangedSubviews: [micIcon, spinner])
        leadingStack.axis = .horizontal
        leadingStack.alignment = .center
        leadingStack.isUserInteractionEnabled = false

        let btnContent = UIStackView(arrangedSubviews: compact ? [statusDot, leadingStack, primaryLabel, waveformView] : [leadingStack, textCol])
        btnContent.axis = .horizontal
        btnContent.alignment = .center
        btnContent.spacing = compact ? 6 : 8
        btnContent.isUserInteractionEnabled = false
        btnContent.translatesAutoresizingMaskIntoConstraints = false
        voiceBtn.addSubview(btnContent)
        NSLayoutConstraint.activate([
            btnContent.leadingAnchor.constraint(equalTo: voiceBtn.leadingAnchor, constant: compact ? 8 : 10),
            btnContent.trailingAnchor.constraint(equalTo: voiceBtn.trailingAnchor, constant: -8),
            btnContent.centerYAnchor.constraint(equalTo: voiceBtn.centerYAnchor)
        ])

        var rowItems: [UIView] = [voiceBtn]

        // Sleek hardware-proportioned one-tap "关麦" keycap when background voice channel is alive
        var micOffRef: UIButton?
        if heartbeatAlive && !isProcessing {
            let micOffBtn = UIButton(type: .system)
            var offCfg = UIButton.Configuration.plain()
            offCfg.cornerStyle = .fixed
            offCfg.background.cornerRadius = 10
            offCfg.background.backgroundColor = theme.riskHighSoft
            offCfg.background.strokeColor = theme.riskHigh.withAlphaComponent(0.32)
            offCfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
            offCfg.image = symbolImage(CueKeySymbols.micSlash, size: compact ? 11 : 12.5, weight: .semibold)
            offCfg.imagePlacement = compact ? .leading : .top
            offCfg.imagePadding = compact ? 3 : 2
            var offTitle = AttributedString(strings.voiceMicOffBtn)
            offTitle.font = .systemFont(ofSize: 10, weight: .semibold)
            offCfg.attributedTitle = offTitle
            offCfg.baseForegroundColor = theme.riskHigh
            offCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
            micOffBtn.configuration = offCfg
            micOffBtn.setContentHuggingPriority(.required, for: .horizontal)
            micOffBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            NSLayoutConstraint.activate([
                micOffBtn.widthAnchor.constraint(greaterThanOrEqualToConstant: compact ? 52 : (isCompactScreen ? 44 : 48)),
                micOffBtn.heightAnchor.constraint(equalToConstant: voiceBtnH)
            ])
            micOffBtn.addTarget(self, action: #selector(handleDeactivateBackgroundMic), for: .touchUpInside)
            micOffRef = micOffBtn
            rowItems.append(micOffBtn)
        }

        let row = UIStackView(arrangedSubviews: rowItems)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(row)
        let vPad: CGFloat = (compact && dense) ? 4 : ((compact || dense) ? 5 : 7)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: panel.topAnchor, constant: vPad),
            row.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -vPad),
            row.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8)
        ])

        // Bind in-place visual references for uninterrupted hold-to-talk updates
        self.voiceButtonIsCompact = compact
        self.currentVoicePanelView = panel
        self.currentVoiceActionButton = voiceBtn
        self.currentVoiceIconView = micIcon
        self.currentVoiceSpinner = spinner
        self.currentVoicePrimaryLabel = primaryLabel
        self.currentVoiceStatusDot = statusDot
        self.currentVoiceSubLabel = subLabel
        self.currentVoiceWaveformView = waveformView
        self.currentVoiceMicOffButton = micOffRef
        refreshCurrentVoiceButtonAppearance()
        return panel
    }

    private func refreshCurrentVoiceButtonAppearance() {
        guard let panel = currentVoicePanelView,
              let voiceBtn = currentVoiceActionButton,
              let micIcon = currentVoiceIconView,
              let spinner = currentVoiceSpinner,
              let primaryLabel = currentVoicePrimaryLabel,
              let statusDot = currentVoiceStatusDot,
              let subLabel = currentVoiceSubLabel else { return }

        let heartbeatAlive = cachedVoiceHeartbeat?.isAlive() == true
        let voiceState = latestVoiceState
        let isRecording = isHoldingVoiceButton || (voiceState?.status == .recording && (voiceState?.isFresh(maxAgeSeconds: 15) == true))
        let isProcessing = !isHoldingVoiceButton && voiceState?.status == .processing && (voiceState?.isFresh(maxAgeSeconds: 45) == true)
        let iconSize: CGFloat = voiceButtonIsCompact ? 15 : 17

        // Hide destructive "关麦" button while actively holding/recording so user's thumb cannot accidentally tap it
        currentVoiceMicOffButton?.isHidden = isHoldingVoiceButton || isRecording || isProcessing
        // Keep calm single-surface outer panel border (no dated double-box colored outline!)
        panel.layer.borderColor = theme.cardBorder.cgColor

        if isHoldingVoiceButton && isVoiceInCancelZone {
            // 1. Slide-Up Red Cancel Zone
            let cancelRed = UIColor(red: 0.84, green: 0.17, blue: 0.17, alpha: 1.0)
            voiceBtn.backgroundColor = cancelRed
            spinner.stopAnimating()
            currentVoiceWaveformView?.isHidden = true
            micIcon.isHidden = false
            micIcon.image = symbolImage(CueKeySymbols.clearInput, size: iconSize, weight: .semibold)
            micIcon.tintColor = .white
            primaryLabel.textColor = .white
            primaryLabel.text = strings.voiceCancelZoneTitle
            statusDot.backgroundColor = .white
            subLabel.textColor = UIColor.white.withAlphaComponent(0.92)
            subLabel.text = strings.voiceCancelZoneSubtitle
        } else if isRecording {
            // 2. Active Hold-to-Talk Recording (High-contrast emerald green + clean mic icon + 5-bar native equalizer!)
            let recordingGreen = UIColor(red: 0.10, green: 0.56, blue: 0.34, alpha: 1.0)
            voiceBtn.backgroundColor = recordingGreen
            spinner.stopAnimating()
            micIcon.isHidden = false
            micIcon.image = symbolImage(CueKeySymbols.mic, size: iconSize, weight: .semibold)
            micIcon.tintColor = .white
            primaryLabel.textColor = .white
            primaryLabel.text = strings.voiceListeningTitle
            statusDot.backgroundColor = .white
            subLabel.textColor = UIColor.white.withAlphaComponent(0.94)
            let elapsed = voicePressStartDate.map { Date().timeIntervalSince($0) } ?? (voiceState?.elapsedSeconds ?? 0)
            subLabel.text = String(format: "正在聆听 %.1fs", max(0, elapsed))
            currentVoiceWaveformView?.isHidden = false
            currentVoiceWaveformView?.setBarColor(.white)
            currentVoiceWaveformView?.update(level01: voiceState?.level01 ?? 0.42)
        } else if isProcessing {
            // 3. Processing / Transcribing / Polishing with active Spinner
            voiceBtn.backgroundColor = theme.accentSoft
            currentVoiceWaveformView?.isHidden = true
            micIcon.isHidden = true
            spinner.color = theme.accent
            spinner.startAnimating()
            primaryLabel.textColor = theme.accent
            let fallbackMsg = selectedVoiceMode == .direct ? strings.voiceProcessingDirect : strings.voiceProcessingPolish
            primaryLabel.text = (voiceState?.statusMessage.isEmpty == false) ? voiceState!.statusMessage : fallbackMsg
            statusDot.backgroundColor = theme.accent
            subLabel.textColor = theme.secondaryText
            subLabel.text = "完成后自动回传，无需切 App"
        } else if heartbeatAlive {
            // 4. Online & Ready for Zero-Jump Hold-to-Talk (Single Hero Solid Accent CTA)
            voiceBtn.backgroundColor = theme.accent
            spinner.stopAnimating()
            currentVoiceWaveformView?.isHidden = true
            micIcon.isHidden = false
            micIcon.image = symbolImage(CueKeySymbols.mic, size: iconSize, weight: .semibold)
            micIcon.tintColor = .white
            primaryLabel.textColor = .white
            primaryLabel.text = selectedVoiceMode == .direct ? strings.voiceHoldDirectTitle : strings.voiceHoldPolishTitle
            statusDot.backgroundColor = theme.statusOnline
            subLabel.textColor = UIColor.white.withAlphaComponent(0.92)
            subLabel.text = strings.formatVoiceReadySubtitle(timeoutSeconds: config.normalizedVoiceIdleTimeoutSeconds())
        } else {
            // 5. Channel Offline (Tap to activate keep-alive OR single-shot voice relay)
            voiceBtn.backgroundColor = theme.accent
            spinner.stopAnimating()
            currentVoiceWaveformView?.isHidden = true
            micIcon.isHidden = false
            micIcon.image = symbolImage(CueKeySymbols.mic, size: iconSize, weight: .semibold)
            micIcon.tintColor = .white
            primaryLabel.textColor = .white
            statusDot.backgroundColor = theme.statusOffline
            subLabel.textColor = UIColor.white.withAlphaComponent(0.92)
            if config.enableBackgroundVoiceKeepAlive {
                primaryLabel.text = strings.voiceActivateTitle
                subLabel.text = strings.voiceActivateSubtitle
            } else {
                primaryLabel.text = strings.voiceSingleShotTitle
                subLabel.text = strings.voiceSingleShotSubtitle
            }
        }
    }

    /// Compact live screen banner (<= 48pt total height) shown ONLY while ReplayKit broadcast is alive.
    private func makeLiveScreenCard(snapshot: LiveScreenSnapshot, latestMessage: String) -> UIView {
        let card = UIView()
        card.backgroundColor = theme.accentSoft
        card.layer.cornerRadius = 10
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.accent.withAlphaComponent(0.45).cgColor

        let dotIcon = UIImageView(image: symbolImage(CueKeySymbols.liveBroadcast, size: 12, weight: .semibold))
        dotIcon.tintColor = theme.riskHigh
        dotIcon.setContentHuggingPriority(.required, for: .horizontal)

        let headerLabel = UILabel()
        headerLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        headerLabel.textColor = theme.primaryText
        headerLabel.text = "\(strings.liveScreenAnalyzePrefix)：「\(String(latestMessage.prefix(22)))」"
        headerLabel.lineBreakMode = .byTruncatingTail
        currentLiveHeaderLabel = headerLabel

        let topRow = UIStackView(arrangedSubviews: [dotIcon, headerLabel])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 5

        func makeCompactLiveChip(symbol: String, title: String, highlighted: Bool, action: Selector) -> UIButton {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.plain()
            cfg.cornerStyle = .fixed
            cfg.background.cornerRadius = 13
            cfg.background.backgroundColor = highlighted ? theme.accentSoft : theme.cardBackground
            cfg.background.strokeColor = highlighted ? theme.accent.withAlphaComponent(0.45) : theme.cardBorder
            cfg.background.strokeWidth = CueKeyMetrics.hairlineBorderWidth
            cfg.image = symbolImage(symbol, size: 10, weight: .semibold)
            cfg.imagePadding = 3
            var attr = AttributedString(title)
            attr.font = .systemFont(ofSize: 11, weight: highlighted ? .semibold : .medium)
            cfg.attributedTitle = attr
            cfg.baseForegroundColor = highlighted ? theme.accent : theme.primaryText
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
            btn.configuration = cfg
            btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
            btn.addTarget(self, action: action, for: .touchUpInside)
            return btn
        }

        let btnRow = UIStackView()
        btnRow.axis = .horizontal
        btnRow.spacing = 6
        btnRow.addArrangedSubview(makeCompactLiveChip(
            symbol: CueKeySymbols.bolt,
            title: "立即分析最新",
            highlighted: true,
            action: #selector(handleAnalyzeLiveLatest)
        ))

        if snapshot.recentOtherMessages.count > 1 {
            btnRow.addArrangedSubview(makeCompactLiveChip(
                symbol: CueKeySymbols.screenshot,
                title: "更早消息(\(snapshot.recentOtherMessages.count))",
                highlighted: false,
                action: #selector(handleAnalyzeLiveFullTranscript)
            ))
        }

        let stack = UIStackView(arrangedSubviews: [topRow, btnRow])
        stack.axis = .vertical
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8)
        ])
        return card
    }

    private func makeLoadingRow(status: String) -> UIView {
        let container = UIView()
        container.backgroundColor = theme.cardBackground
        container.layer.cornerRadius = CueKeyMetrics.cardCornerRadius
        container.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        container.layer.borderColor = theme.border.cgColor

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        spinner.color = theme.accent

        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = theme.primaryText
        label.text = status

        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12)
        ])
        return container
    }

    /// Sleek 1-line expandable Judge Capsule (gives 70%+ of Result viewport back to candidate cards!).
    /// Tapping smoothly expands/collapses full `潜台词` & `雷区` analysis. When `optionalNoReplyHint` is active,
    /// renders a calm sage-green "建议留白 · 本轮可不回" row with a one-tap `[收起键盘]` button!
    private func makeJudgeCard(_ judge: JudgeResult) -> UIView {
        let card = ShadowCardView()
        card.backgroundColor = theme.cardBackground
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.cardBorder.cgColor
        theme.applyKeycapElevation(to: card, cornerRadius: CueKeyMetrics.cardCornerRadius)

        let riskColor = theme.riskColor(for: judge.risk)
        let riskBar = UIView()
        riskBar.backgroundColor = riskColor
        riskBar.layer.cornerRadius = CueKeyMetrics.riskAccentBarWidth / 2
        riskBar.isUserInteractionEnabled = false
        riskBar.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(riskBar)

        let outerStack = UIStackView()
        outerStack.axis = .vertical
        outerStack.spacing = 6
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(outerStack)

        NSLayoutConstraint.activate([
            riskBar.topAnchor.constraint(equalTo: card.topAnchor, constant: 7),
            riskBar.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -7),
            riskBar.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 7),
            riskBar.widthAnchor.constraint(equalToConstant: CueKeyMetrics.riskAccentBarWidth),

            outerStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 7),
            outerStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -7),
            outerStack.leadingAnchor.constraint(equalTo: riskBar.trailingAnchor, constant: 8),
            outerStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        let toggleControl = TactileControl()
        toggleControl.normalBackgroundColor = .clear
        toggleControl.highlightedBackgroundColor = theme.surface.withAlphaComponent(0.55)
        toggleControl.layer.cornerRadius = 6
        toggleControl.addTarget(self, action: #selector(handleToggleJudgeExpanded), for: .touchUpInside)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 4
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        toggleControl.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: toggleControl.topAnchor),
            stack.bottomAnchor.constraint(equalTo: toggleControl.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: toggleControl.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: toggleControl.trailingAnchor)
        ])

        // Compact single-line summary row: Intent · Risk X/9 · Pacing  +  trailing expand chevron
        let header = UILabel()
        header.font = .systemFont(ofSize: 12.5, weight: .semibold)
        header.textColor = theme.primaryText
        let riskBadgeText = "\(judge.risk)/9 \(judge.riskLevelLabel)"
        header.text = "\(judge.intent) · \(riskBadgeText) · \(judge.pacing)"
        header.numberOfLines = 1
        header.lineBreakMode = .byTruncatingTail
        header.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let expandHint = UILabel()
        expandHint.font = .systemFont(ofSize: 11, weight: .medium)
        expandHint.textColor = theme.secondaryText
        expandHint.text = isJudgeExpanded ? "收起 ▴" : "研判 ▾"
        expandHint.setContentHuggingPriority(.required, for: .horizontal)
        expandHint.setContentCompressionResistancePriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [header, expandHint])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 6
        stack.addArrangedSubview(topRow)

        let showGist = CrossLingualResolver.shouldDisplayOriginalGist(
            detectedOtherLanguage: judge.detectedOtherLanguage,
            originalGistInUiLang: judge.originalGistInUiLang,
            uiLanguage: config.appLanguage
        )

        if !isJudgeExpanded {
            let callout = UILabel()
            callout.numberOfLines = 1
            callout.lineBreakMode = .byTruncatingTail
            if let caution = judge.cautionBanner, !caution.isEmpty {
                callout.font = .systemFont(ofSize: 11, weight: .semibold)
                callout.textColor = theme.cautionText
                callout.text = "风险：\(caution)"
            } else if judge.isLastMessageFromSelf {
                callout.font = .systemFont(ofSize: 11, weight: .semibold)
                callout.textColor = theme.accent
                callout.text = "最新一条是你自己发的 · 以下为你的补充 / 续聊建议"
            } else if showGist {
                callout.font = .systemFont(ofSize: 11.5, weight: .medium)
                callout.textColor = theme.accent
                callout.text = "\(strings.originalGistPrefix)\(judge.originalGistInUiLang)"
            } else if judge.risk >= 4 && !judge.riskReason.isEmpty {
                callout.font = .systemFont(ofSize: 11.5, weight: .medium)
                callout.textColor = riskColor
                callout.text = "雷区：\(judge.riskReason)"
            } else {
                callout.font = .systemFont(ofSize: 11.5)
                callout.textColor = theme.secondaryText
                callout.text = "潜台词：\(judge.subtext)"
            }
            stack.addArrangedSubview(callout)
        } else {
            if judge.isLastMessageFromSelf {
                let selfLabel = UILabel()
                selfLabel.font = .systemFont(ofSize: 11, weight: .semibold)
                selfLabel.textColor = theme.accent
                selfLabel.text = "最新一条是你自己发的 · 以下为你的补充 / 续聊建议"
                selfLabel.numberOfLines = 2
                stack.addArrangedSubview(selfLabel)
            }
            if showGist {
                let gistLabel = UILabel()
                gistLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
                gistLabel.textColor = theme.accent
                gistLabel.text = "\(strings.originalGistPrefix)\(judge.originalGistInUiLang)"
                gistLabel.numberOfLines = 2
                stack.addArrangedSubview(gistLabel)
            }
            let subtextLabel = UILabel()
            subtextLabel.font = .systemFont(ofSize: 12)
            subtextLabel.textColor = theme.primaryText
            subtextLabel.text = "潜台词：\(judge.subtext)"
            subtextLabel.numberOfLines = 0
            stack.addArrangedSubview(subtextLabel)

            let riskLabel = UILabel()
            riskLabel.font = .systemFont(ofSize: 11.5)
            riskLabel.textColor = theme.secondaryText
            riskLabel.text = "雷区：\(judge.riskReason)"
            riskLabel.numberOfLines = 0
            stack.addArrangedSubview(riskLabel)

            if let caution = judge.cautionBanner, !caution.isEmpty {
                let cautionLabel = UILabel()
                cautionLabel.font = .systemFont(ofSize: 11, weight: .semibold)
                cautionLabel.textColor = theme.cautionText
                cautionLabel.text = "风险提示：\(caution)"
                cautionLabel.numberOfLines = 2
                stack.addArrangedSubview(cautionLabel)
            }
        }
        outerStack.addArrangedSubview(toggleControl)

        if let noReply = judge.optionalNoReplyHint, !noReply.isEmpty {
            let noReplyBar = UIView()
            noReplyBar.backgroundColor = theme.riskLowSoft
            noReplyBar.layer.cornerRadius = 8
            noReplyBar.layer.cornerCurve = .continuous

            let checkIcon = UIImageView(image: symbolImage(CueKeySymbols.checkmark, size: 11, weight: .semibold))
            checkIcon.tintColor = theme.riskLow
            checkIcon.setContentHuggingPriority(.required, for: .horizontal)

            let hintLabel = UILabel()
            hintLabel.font = .systemFont(ofSize: 11, weight: .semibold)
            hintLabel.textColor = theme.riskLow
            hintLabel.text = "建议留白 · \(noReply)"
            hintLabel.numberOfLines = 1
            hintLabel.lineBreakMode = .byTruncatingTail

            let closeBtn = UIButton(type: .system)
            var closeCfg = UIButton.Configuration.filled()
            closeCfg.cornerStyle = .capsule
            closeCfg.baseBackgroundColor = theme.riskLowAction
            closeCfg.baseForegroundColor = .white
            var closeAttr = AttributedString("收起键盘")
            closeAttr.font = .systemFont(ofSize: 10.5, weight: .semibold)
            closeCfg.attributedTitle = closeAttr
            closeCfg.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8)
            closeBtn.configuration = closeCfg
            closeBtn.setContentHuggingPriority(.required, for: .horizontal)
            closeBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            closeBtn.addTarget(self, action: #selector(handleDismissKeyboard), for: .touchUpInside)

            let nrRow = UIStackView(arrangedSubviews: [checkIcon, hintLabel, closeBtn])
            nrRow.axis = .horizontal
            nrRow.alignment = .center
            nrRow.spacing = 6
            nrRow.translatesAutoresizingMaskIntoConstraints = false
            noReplyBar.addSubview(nrRow)
            NSLayoutConstraint.activate([
                nrRow.topAnchor.constraint(equalTo: noReplyBar.topAnchor, constant: 4),
                nrRow.bottomAnchor.constraint(equalTo: noReplyBar.bottomAnchor, constant: -4),
                nrRow.leadingAnchor.constraint(equalTo: noReplyBar.leadingAnchor, constant: 8),
                nrRow.trailingAnchor.constraint(equalTo: noReplyBar.trailingAnchor, constant: -6)
            ])
            outerStack.addArrangedSubview(noReplyBar)
        }

        return card
    }

    private func makeToneSwitcherRow(activeTone: String, recommended: [String]) -> UIView {
        let container = UIStackView()
        container.axis = .horizontal
        container.alignment = .center
        container.spacing = 6
        container.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight).isActive = true

        let scroll = EdgeFadeScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -14),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor),
            scroll.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight)
        ])

        let tones = activePack.tones.isEmpty ? ToneStyle.defaults() : activePack.tones
        var selectedBtn: UIButton?
        for tone in tones {
            let isSelected = tone.name == activeTone
            let isRec = recommended.contains(tone.name)
            // Keep selected state crisp via fill contrast; star icon marks AI-recommended tones cleanly
            let btn = makeUniformChipButton(
                symbol: (!isSelected && isRec) ? CueKeySymbols.star : nil,
                title: tone.name,
                highlighted: isSelected,
                action: #selector(handleToneChipTap(_:))
            )
            btn.accessibilityLabel = tone.name
            stack.addArrangedSubview(btn)
            if isSelected {
                selectedBtn = btn
            }
        }

        if let activeBtn = selectedBtn {
            DispatchQueue.main.async { [weak scroll, weak activeBtn] in
                guard let scroll, let activeBtn else { return }
                let target = activeBtn.frame.insetBy(dx: -16, dy: 0)
                scroll.scrollRectToVisible(target, animated: false)
            }
        }

        // Fixed right-aligned "换一批" 30pt capsule so it never replaces the bottom globe key
        let refreshBtn = makeUniformChipButton(
            symbol: CueKeySymbols.refresh,
            title: strings.btnRefreshBatch,
            highlighted: false,
            action: #selector(handleRefreshBatch)
        )
        refreshBtn.setContentHuggingPriority(.required, for: .horizontal)
        refreshBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

        container.addArrangedSubview(scroll)
        container.addArrangedSubview(refreshBtn)
        return container
    }

    private func makeCandidateCard(candidate: ReplyCandidate, index: Int) -> UIView {
        let card = ShadowCardView()
        card.backgroundColor = theme.cardBackground
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.cardBorder.cgColor
        theme.applyKeycapElevation(to: card, cornerRadius: CueKeyMetrics.cardCornerRadius)

        let rootVStack = UIStackView()
        rootVStack.axis = .vertical
        rootVStack.spacing = 6
        rootVStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(rootVStack)
        NSLayoutConstraint.activate([
            rootVStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 9),
            rootVStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9),
            rootVStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            rootVStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        // Tappable text column with authentic press-down spring feedback -> ZERO vertical overlap!
        let tapControl = TactileControl()
        tapControl.normalBackgroundColor = .clear
        tapControl.highlightedBackgroundColor = theme.accentSoft
        tapControl.layer.cornerRadius = 8
        tapControl.tag = index
        tapControl.addTarget(self, action: #selector(handleInsertCandidate(_:)), for: .touchUpInside)
        tapControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textColumn = UIStackView()
        textColumn.axis = .vertical
        textColumn.spacing = 3
        textColumn.isUserInteractionEnabled = false
        textColumn.translatesAutoresizingMaskIntoConstraints = false
        tapControl.addSubview(textColumn)
        NSLayoutConstraint.activate([
            textColumn.topAnchor.constraint(equalTo: tapControl.topAnchor, constant: 1),
            textColumn.bottomAnchor.constraint(equalTo: tapControl.bottomAnchor, constant: -1),
            textColumn.leadingAnchor.constraint(equalTo: tapControl.leadingAnchor, constant: 2),
            textColumn.trailingAnchor.constraint(equalTo: tapControl.trailingAnchor, constant: -2)
        ])

        let primaryLabel = UILabel()
        primaryLabel.font = .systemFont(ofSize: 14.5, weight: .medium)
        primaryLabel.textColor = theme.primaryText
        if candidate.segments.count == 2 {
            // Show explicit visual split cues (① / ②) so users know exact boundaries before tapping 发第1句 / 发第2句
            let attr = NSMutableAttributedString()
            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: theme.accent
            ]
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 14.5, weight: .medium),
                .foregroundColor: theme.primaryText
            ]
            attr.append(NSAttributedString(string: "① ", attributes: badgeAttrs))
            attr.append(NSAttributedString(string: candidate.segments[0], attributes: bodyAttrs))
            attr.append(NSAttributedString(string: "\n② ", attributes: badgeAttrs))
            attr.append(NSAttributedString(string: candidate.segments[1], attributes: bodyAttrs))
            primaryLabel.attributedText = attr
        } else {
            primaryLabel.text = candidate.text
        }
        primaryLabel.numberOfLines = 0
        primaryLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        textColumn.addArrangedSubview(primaryLabel)

        if isToolsDrawerExpanded {
            // Right fixed-width "微调" pill revealed only when Secondary Tools Drawer is expanded
            let refineToggle = makeUniformChipButton(
                symbol: CueKeySymbols.sliders,
                title: strings.btnRefineShort,
                highlighted: expandedRefineIndex == index,
                nested: true,
                action: #selector(handleToggleRefineRow(_:))
            )
            refineToggle.tag = index
            refineToggle.setContentHuggingPriority(.required, for: .horizontal)
            refineToggle.setContentCompressionResistancePriority(.required, for: .horizontal)
            refineToggle.widthAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true

            let mainHRow = UIStackView(arrangedSubviews: [tapControl, refineToggle])
            mainHRow.axis = .horizontal
            mainHRow.alignment = .top
            mainHRow.spacing = 8
            rootVStack.addArrangedSubview(mainHRow)
        } else {
            // Clean full-width direct-tap candidate surface when Secondary Drawer is collapsed!
            rootVStack.addArrangedSubview(tapControl)
        }

        // Full-width backTranslation & functional angle below mainHRow so Chinese translations never suffer orphan 2-char wraps!
        let cleanAngle = candidate.angle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.backTranslation.isEmpty || !cleanAngle.isEmpty {
            let subTap = TactileControl()
            subTap.normalBackgroundColor = .clear
            subTap.highlightedBackgroundColor = theme.accentSoft
            subTap.layer.cornerRadius = 6
            subTap.tag = index
            subTap.addTarget(self, action: #selector(handleInsertCandidate(_:)), for: .touchUpInside)

            let subCol = UIStackView()
            subCol.axis = .vertical
            subCol.spacing = 2
            subCol.isUserInteractionEnabled = false
            subCol.translatesAutoresizingMaskIntoConstraints = false
            subTap.addSubview(subCol)
            NSLayoutConstraint.activate([
                subCol.topAnchor.constraint(equalTo: subTap.topAnchor),
                subCol.bottomAnchor.constraint(equalTo: subTap.bottomAnchor),
                subCol.leadingAnchor.constraint(equalTo: subTap.leadingAnchor, constant: 2),
                subCol.trailingAnchor.constraint(equalTo: subTap.trailingAnchor, constant: -2)
            ])

            if !candidate.backTranslation.isEmpty {
                let backLabel = UILabel()
                backLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
                backLabel.textColor = theme.secondaryText
                backLabel.text = "\(strings.backTransPrefix)\(candidate.backTranslation)"
                backLabel.numberOfLines = 0
                backLabel.setContentCompressionResistancePriority(.required, for: .vertical)
                subCol.addArrangedSubview(backLabel)
            }

            if !cleanAngle.isEmpty {
                let metaLabel = UILabel()
                metaLabel.font = .systemFont(ofSize: 11, weight: .regular)
                metaLabel.textColor = theme.tertiaryText
                metaLabel.text = cleanAngle
                metaLabel.numberOfLines = 1
                metaLabel.lineBreakMode = .byTruncatingTail
                metaLabel.setContentCompressionResistancePriority(.required, for: .vertical)
                subCol.addArrangedSubview(metaLabel)
            }
            rootVStack.addArrangedSubview(subTap)
        }

        // Optional split-two buttons row (recessed surface fill inside card)
        if candidate.segments.count == 2 {
            let splitRow = UIStackView()
            splitRow.axis = .horizontal
            splitRow.spacing = 6
            splitRow.alignment = .center
            let p1 = makeUniformChipButton(symbol: nil, title: strings.btnSendPart1, nested: true, action: #selector(handleInsertSegment1(_:)))
            p1.tag = index
            let p2 = makeUniformChipButton(symbol: nil, title: strings.btnSendPart2, nested: true, action: #selector(handleInsertSegment2(_:)))
            p2.tag = index
            splitRow.addArrangedSubview(p1)
            splitRow.addArrangedSubview(p2)
            splitRow.addArrangedSubview(UIView())
            rootVStack.addArrangedSubview(splitRow)
        }

        // Collapsible refine drawer (uniform 30pt height, smooth edge fade)
        if isToolsDrawerExpanded && expandedRefineIndex == index && !activePack.quickRefines.isEmpty {
            let refineScroll = EdgeFadeScrollView()
            refineScroll.showsHorizontalScrollIndicator = false
            let refineStack = UIStackView()
            refineStack.axis = .horizontal
            refineStack.spacing = 6
            refineStack.translatesAutoresizingMaskIntoConstraints = false
            refineScroll.addSubview(refineStack)
            NSLayoutConstraint.activate([
                refineStack.topAnchor.constraint(equalTo: refineScroll.topAnchor),
                refineStack.bottomAnchor.constraint(equalTo: refineScroll.bottomAnchor),
                refineStack.leadingAnchor.constraint(equalTo: refineScroll.leadingAnchor),
                refineStack.trailingAnchor.constraint(equalTo: refineScroll.trailingAnchor, constant: -14),
                refineStack.heightAnchor.constraint(equalTo: refineScroll.heightAnchor),
                refineScroll.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight)
            ])
            for (rIdx, refine) in activePack.quickRefines.enumerated() {
                let chip = makeUniformChipButton(symbol: nil, title: refine.label, action: #selector(handleQuickRefineTap(_:)))
                chip.tag = index * 100 + rIdx
                refineStack.addArrangedSubview(chip)
            }
            rootVStack.addArrangedSubview(refineScroll)
        }

        return card
    }

    /// Sleek 1-line 32pt above-the-fold Auto-Memory capsule placed directly below JudgeCard
    /// so users see & tap 1-click "建档记住" without scrolling past candidate cards!
    private func makeExtractedFactsCard(_ facts: [String]) -> UIView {
        let card = ShadowCardView()
        card.backgroundColor = theme.accentSoft
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.accent.withAlphaComponent(0.36).cgColor
        theme.applyKeycapElevation(to: card, cornerRadius: 10)

        let isNewAutoProfile = activePersona.isGeneric
        let targetName: String = isNewAutoProfile
            ? (lastDetectedContactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            : activePersona.name

        let icon = UIImageView(image: symbolImage(CueKeySymbols.personMemory, size: 12.5, weight: .semibold))
        icon.tintColor = theme.accent
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = theme.primaryText
        lbl.numberOfLines = 1
        lbl.lineBreakMode = .byTruncatingTail
        let joinedFacts = facts.joined(separator: "·")
        lbl.text = "记住「\(targetName)」：\(joinedFacts)"
        lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let saveBtn = UIButton(type: .system)
        var saveCfg = UIButton.Configuration.filled()
        saveCfg.cornerStyle = .capsule
        saveCfg.baseBackgroundColor = theme.accent
        saveCfg.baseForegroundColor = .white
        var saveAttr = AttributedString(isNewAutoProfile ? "建档记住" : strings.factSaveBtn)
        saveAttr.font = .systemFont(ofSize: 10.5, weight: .semibold)
        saveCfg.attributedTitle = saveAttr
        saveCfg.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8)
        saveBtn.configuration = saveCfg
        saveBtn.setContentHuggingPriority(.required, for: .horizontal)
        saveBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        saveBtn.addTarget(self, action: #selector(handleSaveExtractedFacts), for: .touchUpInside)

        let ignoreBtn = UIButton(type: .system)
        ignoreBtn.setImage(symbolImage("xmark", size: 10.5, weight: .semibold), for: .normal)
        ignoreBtn.tintColor = theme.secondaryText
        ignoreBtn.accessibilityLabel = strings.factIgnoreBtn
        ignoreBtn.setContentHuggingPriority(.required, for: .horizontal)
        ignoreBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        ignoreBtn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        ignoreBtn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        ignoreBtn.addTarget(self, action: #selector(handleIgnoreExtractedFacts), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [icon, lbl, saveBtn, ignoreBtn])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 5),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -5),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 9),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6)
        ])
        return card
    }

    private func makeScenarioPersonaPickerCard() -> UIView {
        let card = UIView()
        card.backgroundColor = theme.cardBackground
        card.layer.cornerRadius = CueKeyMetrics.cardCornerRadius
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.border.cgColor

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        let packHeader = UILabel()
        packHeader.font = .systemFont(ofSize: 12, weight: .semibold)
        packHeader.textColor = theme.secondaryText
        packHeader.text = "选择场景能力包"
        stack.addArrangedSubview(packHeader)

        let packGrid = UIStackView()
        packGrid.axis = .vertical
        packGrid.spacing = 6
        for chunk in stride(from: 0, to: scenarioPacks.count, by: 2) {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 6
            for i in chunk..<min(chunk + 2, scenarioPacks.count) {
                let pack = scenarioPacks[i]
                let btn = makeUniformChipButton(
                    symbol: nil,
                    title: pack.name,
                    highlighted: pack.id == activePack.id,
                    action: #selector(handleSelectScenarioPack(_:))
                )
                btn.tag = i
                row.addArrangedSubview(btn)
            }
            packGrid.addArrangedSubview(row)
        }
        stack.addArrangedSubview(packGrid)

        let personaHeader = UILabel()
        personaHeader.font = .systemFont(ofSize: 12, weight: .semibold)
        personaHeader.textColor = theme.secondaryText
        personaHeader.text = "选择沟通对象档案"
        stack.addArrangedSubview(personaHeader)

        let allPersonas = [PersonaProfile.generic] + personas
        for (idx, p) in allPersonas.enumerated() {
            let btn = makeUniformChipButton(
                symbol: p.id == activePersona.id ? CueKeySymbols.checkmark : nil,
                title: "\(p.name) · \(p.relationshipStage)",
                highlighted: p.id == activePersona.id,
                action: #selector(handleSelectPersona(_:))
            )
            btn.tag = idx
            btn.contentHorizontalAlignment = .leading
            stack.addArrangedSubview(btn)
        }

        // Quick Profile Create (when OCR detected a new contact) + Manage Profiles deep link
        let profileActionRow = UIStackView()
        profileActionRow.axis = .horizontal
        profileActionRow.distribution = .fillEqually
        profileActionRow.spacing = 6

        if let detected = lastDetectedContactName?.trimmingCharacters(in: .whitespacesAndNewlines),
           detected.count >= 2,
           !personas.contains(where: { $0.name.localizedCaseInsensitiveContains(detected) }) {
            let quickCreateBtn = makeUniformChipButton(
                symbol: CueKeySymbols.personMemory,
                title: strings.formatQuickCreateProfile(name: String(detected.prefix(6))),
                highlighted: true,
                action: #selector(handleQuickCreateDetectedPersona)
            )
            profileActionRow.addArrangedSubview(quickCreateBtn)
        }

        let manageBtn = makeUniformChipButton(
            symbol: CueKeySymbols.personMemory,
            title: strings.drawerManageProfiles,
            highlighted: false,
            nested: true,
            action: #selector(handleOpenProfiles)
        )
        profileActionRow.addArrangedSubview(manageBtn)
        stack.addArrangedSubview(profileActionRow)
        return card
    }

    private func makeCompactNoticeBanner(symbol: String, text: String) -> UIView {
        let card = UIView()
        card.backgroundColor = theme.accentSoft
        card.layer.cornerRadius = 8
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.accent.withAlphaComponent(0.28).cgColor

        let iv = UIImageView(image: symbolImage(symbol, size: 11.5, weight: .semibold))
        iv.tintColor = theme.accent
        iv.setContentHuggingPriority(.required, for: .horizontal)

        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = theme.accent
        lbl.text = text
        lbl.numberOfLines = 1
        lbl.lineBreakMode = .byTruncatingTail

        let row = UIStackView(arrangedSubviews: [iv, lbl])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 5
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 9),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -9)
        ])
        return card
    }

    private func makeStreamingBannerCard(symbol: String, text: String) -> (UIView, UILabel) {
        let card = UIView()
        card.backgroundColor = theme.cardBackground
        card.layer.cornerRadius = CueKeyMetrics.cardCornerRadius
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.accent.withAlphaComponent(0.35).cgColor

        let iv = UIImageView(image: symbolImage(symbol, size: 13.5, weight: .medium))
        iv.tintColor = theme.accent
        iv.setContentHuggingPriority(.required, for: .horizontal)

        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 12)
        lbl.textColor = theme.primaryText
        lbl.text = text
        lbl.numberOfLines = 0

        let hStack = UIStackView(arrangedSubviews: [iv, lbl])
        hStack.axis = .horizontal
        hStack.alignment = .top
        hStack.spacing = 7
        hStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(hStack)
        NSLayoutConstraint.activate([
            hStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            hStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
            hStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            hStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])
        return (card, lbl)
    }

    private func makeBannerCard(symbol: String?, text: String, bg: UIColor, fg: UIColor, compact: Bool = false) -> UIView {
        let card = UIView()
        card.backgroundColor = bg
        card.layer.cornerRadius = CueKeyMetrics.cardCornerRadius
        card.layer.borderWidth = CueKeyMetrics.hairlineBorderWidth
        card.layer.borderColor = theme.border.cgColor

        let hStack = UIStackView()
        hStack.axis = .horizontal
        hStack.alignment = .top
        hStack.spacing = compact ? 6 : 8
        hStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(hStack)

        if let symbol {
            let iv = UIImageView(image: symbolImage(symbol, size: compact ? 13 : 14, weight: .medium))
            iv.tintColor = fg
            iv.setContentHuggingPriority(.required, for: .horizontal)
            hStack.addArrangedSubview(iv)
        }

        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 12)
        lbl.textColor = fg
        lbl.text = text
        lbl.numberOfLines = 0
        hStack.addArrangedSubview(lbl)

        let vPad: CGFloat = compact ? 5 : 8
        NSLayoutConstraint.activate([
            hStack.topAnchor.constraint(equalTo: card.topAnchor, constant: vPad),
            hStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -vPad),
            hStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            hStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])
        return card
    }

    /// Strictly uniform 30pt height, 15pt radius capsule chip button.
    /// `nested = true` uses a recessed/elevated secondary surface fill with no drop shadow for clean figure-ground depth inside cards.
    private func makeUniformChipButton(
        symbol: String?,
        title: String,
        highlighted: Bool = false,
        nested: Bool = false,
        action: Selector
    ) -> UIButton {
        let btn = ShadowKeycapButton(type: .system)
        var cfg = UIButton.Configuration.plain()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = CueKeyMetrics.chipCornerRadius
        let restingFill = nested ? theme.nestedSurface : theme.cardBackground
        cfg.background.backgroundColor = highlighted ? theme.accent : restingFill
        cfg.background.strokeColor = highlighted ? .clear : (nested ? theme.border : theme.cardBorder)
        cfg.background.strokeWidth = highlighted ? 0 : CueKeyMetrics.hairlineBorderWidth
        if let symbol {
            cfg.image = symbolImage(symbol, size: 11, weight: .semibold)
            cfg.imagePadding = 4
        }
        var attrTitle = AttributedString(title)
        attrTitle.font = .systemFont(ofSize: 12, weight: highlighted ? .semibold : .medium)
        cfg.attributedTitle = attrTitle
        cfg.titleLineBreakMode = .byTruncatingTail
        cfg.baseForegroundColor = highlighted ? .white : theme.primaryText
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        btn.configuration = cfg
        btn.titleLabel?.numberOfLines = 1
        btn.titleLabel?.lineBreakMode = .byTruncatingTail
        if !nested {
            theme.applyKeycapElevation(to: btn, cornerRadius: CueKeyMetrics.chipCornerRadius, prominent: highlighted)
        }
        btn.heightAnchor.constraint(equalToConstant: CueKeyMetrics.chipHeight).isActive = true
        btn.addTarget(self, action: action, for: .touchUpInside)
        return btn
    }

    // MARK: - Actions

    @objc private func handleContextStatusTap() {
        lightHaptic.impactOccurred()
        if currentTab == .askAi {
            hideToast(animated: false)
            currentTab = .reply
            isPickerVisible = false
            renderPanel()
        } else {
            isPickerVisible.toggle()
            renderPanel()
        }
    }

    private var isVoiceChannelBusy: Bool {
        let voiceState = latestVoiceState
        let isRecording = isHoldingVoiceButton || (voiceState?.status == .recording && (voiceState?.isFresh(maxAgeSeconds: 15) == true))
        let isProcessing = !isHoldingVoiceButton && voiceState?.status == .processing && (voiceState?.isFresh(maxAgeSeconds: 45) == true)
        return !KeyboardDashboardPolicy.canToggleVoiceMode(isRecording: isRecording, isProcessing: isProcessing)
    }

    @objc private func handleToggleToolsDrawer() {
        guard !isHoldingVoiceButton else { return }
        lightHaptic.impactOccurred()
        if isPickerVisible {
            isPickerVisible = false
            isToolsDrawerExpanded = false
        } else {
            isToolsDrawerExpanded.toggle()
        }
        if KeyboardDashboardPolicy.shouldClearExpandedRefine(drawerExpanded: isToolsDrawerExpanded) {
            expandedRefineIndex = nil
        }
        UIView.transition(
            with: contentStack,
            duration: 0.16,
            options: [.transitionCrossDissolve, .allowUserInteraction]
        ) {
            self.renderPanel()
        }
    }

    @objc private func handleToggleVoiceModeFromDrawer() {
        guard !isVoiceChannelBusy else { return }
        lightHaptic.impactOccurred()
        selectedVoiceMode = (selectedVoiceMode == .direct) ? .polish : .direct
        renderPanel()
        showToast(
            selectedVoiceMode == .direct ? strings.drawerVoiceDirectToast : strings.drawerVoicePolishToast,
            isError: false
        )
    }

    @objc private func handleToggleVlEngineFromDrawer() {
        lightHaptic.impactOccurred()
        config.screenshotEngineMode = (config.screenshotEngineMode == .alwaysCloudVL)
            ? .offlineOcrFirst
            : .alwaysCloudVL
        sharedStore.saveConfig(config)
        renderPanel()
        showToast(
            config.screenshotEngineMode == .alwaysCloudVL ? strings.drawerVlEnabledToast : strings.drawerOcrEnabledToast,
            isError: false
        )
    }

    @objc private func handleToggleAskAiMode() {
        lightHaptic.impactOccurred()
        hideToast(animated: false)
        currentTab = (currentTab == .askAi) ? .reply : .askAi
        isPickerVisible = false
        isToolsDrawerExpanded = false
        renderPanel()
    }

    @objc private func handlePrimaryCandidateSlotTap() {
        lightHaptic.impactOccurred()
        guard hasFullAccess else {
            showToast(
                strings.noFullAccessReadScreenError,
                isError: true,
                actionTitle: strings.noFullAccessActionTitle,
                actionHandler: { [weak self] in self?.handleOpenSettings() }
            )
            return
        }
        let currentDocStr = currentDocumentIdString
        let validation = ScreenshotCacheGuard.validate(
            cache: sharedStore.loadScreenshotCache(),
            currentDocumentId: currentDocStr,
            lastConsumption: sharedStore.loadScreenshotConsumption(),
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )
        if case .valid = validation {
            handleReadShortcutOrLive()
            return
        }
        if sharedStore.loadLiveScreenSnapshot()?.isHeartbeatAlive() == true {
            handleReadShortcutOrLive()
            return
        }
        showToast(strings.primaryCandidateSlotEmptyToast, isError: false)
    }

    @objc private func handleQuickCreateDetectedPersona() {
        lightHaptic.impactOccurred()
        guard let rawContact = lastDetectedContactName?.trimmingCharacters(in: .whitespacesAndNewlines),
              rawContact.count >= 2 else { return }
        var updatedPersonas = personas
        let created = PersonaProfile(
            id: "persona_\(Int(Date().timeIntervalSince1970))",
            name: rawContact,
            relationshipStage: "沟通中",
            preferencesAndTaboos: "",
            myPositioning: "真诚松弛",
            scenarioId: activePack.id
        )
        updatedPersonas.append(created)
        activePersona = created
        personas = updatedPersonas
        personaWasAutoBound = false
        sharedStore.savePersonas(updatedPersonas)
        sharedStore.saveActivePersonaId(created.id)
        isPickerVisible = false
        applyThemeAndStrings()
        renderPanel()
        showToast(strings.formatProfileCreatedToast(name: rawContact), isError: false, isSuccess: true)
    }

    @objc private func handleOpenProfiles() {
        lightHaptic.impactOccurred()
        openContainingAppURL("cuekey://profiles")
    }

    @objc private func handleTogglePicker() {
        lightHaptic.impactOccurred()
        isPickerVisible.toggle()
        renderPanel()
    }

    @objc private func handleSelectScenarioPack(_ sender: UIButton) {
        lightHaptic.impactOccurred()
        guard sender.tag < scenarioPacks.count else { return }
        activePack = scenarioPacks[sender.tag]
        sharedStore.saveActiveScenarioPackId(activePack.id)
        isPickerVisible = false
        applyThemeAndStrings()
        renderPanel()
    }

    @objc private func handleSelectPersona(_ sender: UIButton) {
        lightHaptic.impactOccurred()
        let all = [PersonaProfile.generic] + personas
        guard sender.tag < all.count else { return }
        activePersona = all[sender.tag]
        personaWasAutoBound = false
        sharedStore.saveActivePersonaId(activePersona.id)
        isPickerVisible = false
        applyThemeAndStrings()
        renderPanel()
    }

    @objc private func handleCycleLanguage() {
        lightHaptic.impactOccurred()
        config.replyLanguage = config.replyLanguage.next()
        sharedStore.saveConfig(config)
        applyThemeAndStrings()
        if case .result(let resp) = panelState, !lastContextText.isEmpty {
            runReplyPipeline(mode: resp.mode, contextText: lastContextText, preferredTone: resp.activeTone)
        } else {
            renderPanel()
        }
    }

    @objc private func handleClearPanel() {
        lightHaptic.impactOccurred()
        hideToast(animated: false)
        activeTask?.cancel()
        panelState = .idle
        expandedRefineIndex = nil
        pendingExtractedFacts = []
        if currentTab == .askAi {
            askAiSession.clear()
        }
        renderPanel()
    }

    @objc private func handleDismissKeyboard() {
        lightHaptic.impactOccurred()
        dismissKeyboard()
    }

    @objc private func handleReadShortcutOrLive() {
        lightHaptic.impactOccurred()
        guard hasFullAccess else {
            showToast(
                strings.noFullAccessReadScreenError,
                isError: true,
                actionTitle: strings.noFullAccessActionTitle,
                actionHandler: { [weak self] in self?.handleOpenSettings() }
            )
            return
        }
        // Always read freshest snapshot across App Group atomic file, UserDefaults & shared Keychain mirror
        let liveSnapshot = sharedStore.loadLiveScreenSnapshot()
        cachedLiveSnapshot = liveSnapshot
        if let snapshot = liveSnapshot, snapshot.isHeartbeatAlive() {
            if let latest = snapshot.latestOtherMessage, !latest.isEmpty {
                applyContactAutoBinding(detectedName: snapshot.detectedContactName)
                let ctx = snapshot.formattedTranscript.isEmpty ? "[对方] \(latest)" : snapshot.formattedTranscript
                runReplyPipeline(mode: .screenshotReply, contextText: ctx)
                return
            }
            if !snapshot.formattedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                applyContactAutoBinding(detectedName: snapshot.detectedContactName)
                runReplyPipeline(mode: .screenshotReply, contextText: snapshot.formattedTranscript)
                return
            }
        }

        let currentDocStr = currentDocumentIdString
        let loadedCache = sharedStore.loadScreenshotCache()
        let loadedConsumption = sharedStore.loadScreenshotConsumption()
        cachedScreenshotCache = loadedCache
        cachedScreenshotConsumption = loadedConsumption
        let validation = ScreenshotCacheGuard.validate(
            cache: loadedCache,
            currentDocumentId: currentDocStr,
            lastConsumption: loadedConsumption,
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )

        switch validation {
        case .valid(let cache):
            if let currentDocStr, !currentDocStr.isEmpty {
                let rec = ScreenshotConsumptionRecord(
                    screenshotEpochMs: cache.capturedAtEpochMs,
                    documentId: currentDocStr,
                    contactName: cache.detectedContactName
                )
                cachedScreenshotConsumption = rec
                sharedStore.saveScreenshotConsumption(rec)
            }
            applyContactAutoBinding(detectedName: cache.detectedContactName)
            runReplyPipeline(mode: .screenshotReply, contextText: cache.transcript)
            return
        case .alreadyConsumedInOtherConversation:
            showToast("缓存为上一对话的旧截图，请轻点背面重新截取当前屏幕", isError: true)
            renderPanel()
            return
        case .expired:
            showToast("上次截图已超过 1 分钟，请先轻点背面重新截屏当前对话", isError: true)
            renderPanel()
            return
        case .missing:
            break
        }

        if liveSnapshot?.isHeartbeatAlive() == true {
            let diag = sharedStore.loadIpcDiagnostics()
            showToast("直播运行中(\(diag.lastLiveStatus))，请切到聊天界面停留 2 秒再点。", isError: true)
        } else {
            let diag = sharedStore.loadIpcDiagnostics()
            if diag.lastShortcutRunEpochMs > 0 && diag.lastShortcutStatus.hasPrefix("失败") {
                showToast("快捷指令\(diag.lastShortcutStatus)", isError: true)
            } else {
                showToast(strings.noScreenshotOrLiveCacheError, isError: true)
            }
        }
    }

    @objc private func handleAnalyzeLiveLatest() {
        lightHaptic.impactOccurred()
        guard let snapshot = sharedStore.loadLiveScreenSnapshot(),
              let latest = snapshot.latestOtherMessage else { return }
        applyContactAutoBinding(detectedName: snapshot.detectedContactName)
        let context = snapshot.formattedTranscript.isEmpty ? "[对方] \(latest)" : snapshot.formattedTranscript
        runReplyPipeline(mode: .screenshotReply, contextText: context)
    }

    @objc private func handleAnalyzeLiveFullTranscript() {
        lightHaptic.impactOccurred()
        guard let snapshot = sharedStore.loadLiveScreenSnapshot(),
              !snapshot.recentOtherMessages.isEmpty else { return }
        applyContactAutoBinding(detectedName: snapshot.detectedContactName)
        let merged = snapshot.recentOtherMessages.map { "[对方] \($0)" }.joined(separator: "\n")
        runReplyPipeline(mode: .screenshotReply, contextText: merged)
    }

    @objc private func handleDraftCheck() {
        lightHaptic.impactOccurred()
        let draft = readCurrentInputText()
        guard !draft.isEmpty else {
            panelState = .error("当前输入框为空，请先输入你的草稿再点「体检 / 润色草稿」。")
            renderPanel()
            return
        }
        runReplyPipeline(mode: .draftCheck, contextText: draft)
    }

    @objc private func handleIcebreaker() {
        lightHaptic.impactOccurred()
        let hint = readCurrentInputText()
        runReplyPipeline(mode: .icebreaker, contextText: hint)
    }

    // MARK: - No-Jump Background Voice Actions

    @objc private func handleDeactivateBackgroundMic() {
        lightHaptic.impactOccurred()
        isHoldingVoiceButton = false
        isVoiceInCancelZone = false
        voicePressStartDate = nil
        activeVoiceSessionId = nil
        keyboardDisappearShutdownWorkItem?.cancel()
        keyboardDisappearShutdownWorkItem = nil
        keyboardHiddenAt = nil
        sharedStore.saveKeyboardHiddenAtEpochMs(nil)
        let offBeat = BackgroundVoiceHeartbeat(isActive: false)
        cachedVoiceHeartbeat = offBeat
        sharedStore.saveBackgroundVoiceHeartbeat(offBeat)
        CueKeyDarwinNotifier.shared.post(.voiceRequestShutdown)
        CueKeyDarwinNotifier.shared.post(.voiceRequestDeactivate)
        latestVoiceState = BackgroundVoiceState(status: .idle, mode: selectedVoiceMode, consumed: true)
        syncVoicePollTimerIfNeeded()
        renderPanel()
        showToast("已立即释放麦克风，顶部橙色条将自动消失", isError: false)
    }

    // MARK: - Hold-to-Talk Gesture Handlers (.touchDown / Drag / Up / Cancel)

    @objc private func handleVoiceTouchDown(_ sender: UIButton, forEvent event: UIEvent) {
        guard !isSecureFieldActive else { return }
        config = sharedStore.loadConfig()

        // Ignore presses while previous recording is still processing
        if let st = latestVoiceState, st.status == .processing, st.isFresh(maxAgeSeconds: 45) {
            return
        }

        // Only start hold-to-talk when the background voice channel is online
        cachedVoiceHeartbeat = sharedStore.loadBackgroundVoiceHeartbeat()
        guard cachedVoiceHeartbeat?.isAlive() == true else {
            isHoldingVoiceButton = false
            isVoiceInCancelZone = false
            voicePressStartDate = nil
            return
        }

        mediumHaptic.impactOccurred()
        hideToast(animated: false)
        let originY = event.allTouches?.first?.location(in: view).y ?? sender.convert(sender.center, to: view).y
        beginHoldVoiceRecording(originY: originY)
    }

    private func beginHoldVoiceRecording(originY: CGFloat) {
        let sessionId = UUID().uuidString
        activeVoiceSessionId = sessionId
        isHoldingVoiceButton = true
        isVoiceInCancelZone = false
        voicePressStartDate = Date()
        voicePressOriginY = originY

        let startCmd = BackgroundVoiceCommand(id: sessionId, action: .start, mode: selectedVoiceMode)
        sharedStore.saveVoiceCommand(startCmd)
        CueKeyDarwinNotifier.shared.post(.voiceRequestStart)
        latestVoiceState = BackgroundVoiceState(
            sessionId: sessionId,
            status: .recording,
            mode: selectedVoiceMode,
            statusMessage: strings.voiceListeningTitle
        )
        syncVoicePollTimerIfNeeded()
        refreshCurrentVoiceButtonAppearance()
    }

    @objc private func handleVoiceTouchDrag(_ sender: UIButton, forEvent event: UIEvent) {
        guard isHoldingVoiceButton, let touch = event.allTouches?.first else { return }
        let currentY = touch.location(in: view).y
        let upwardDrag = Double(voicePressOriginY - currentY)
        updateHoldVoiceCancelZone(upwardDragPoints: upwardDrag)
    }

    private func updateHoldVoiceCancelZone(upwardDragPoints: Double) {
        guard isHoldingVoiceButton else { return }
        let nowInCancel = HoldToTalkGestureDecision.isInCancelZone(upwardDragPoints: upwardDragPoints)
        if nowInCancel != isVoiceInCancelZone {
            isVoiceInCancelZone = nowInCancel
            if nowInCancel {
                notifyHaptic.notificationOccurred(.warning)
            } else {
                lightHaptic.impactOccurred()
            }
            refreshCurrentVoiceButtonAppearance()
        }
    }

    @objc private func handleVoiceTouchUp(_ sender: UIButton) {
        guard !isSecureFieldActive else { return }

        // If channel was offline at touchDown -> treat as clean activation tap (never trigger cancel/short-tap error!)
        if !isHoldingVoiceButton {
            config = sharedStore.loadConfig()
            if let st = latestVoiceState, st.status == .processing, st.isFresh(maxAgeSeconds: 45) {
                return
            }
            lightHaptic.impactOccurred()
            let modeParam = (selectedVoiceMode == .direct) ? "direct" : "polish"
            if config.enableBackgroundVoiceKeepAlive {
                openContainingAppURL("cuekey://voice-activate?mode=\(modeParam)")
            } else {
                openContainingAppURL("cuekey://voice-relay?mode=\(modeParam)")
            }
            return
        }

        let elapsed = voicePressStartDate.map { Date().timeIntervalSince($0) } ?? 0
        finishHoldVoiceGesture(elapsedSeconds: elapsed, wasSystemCancelled: false)
    }

    @objc private func handleVoiceTouchCancel(_ sender: UIButton) {
        guard isHoldingVoiceButton else { return }
        let elapsed = voicePressStartDate.map { Date().timeIntervalSince($0) } ?? 0
        finishHoldVoiceGesture(elapsedSeconds: elapsed, wasSystemCancelled: true)
    }

    @discardableResult
    private func finishHoldVoiceGesture(
        elapsedSeconds: TimeInterval,
        wasSystemCancelled: Bool
    ) -> HoldToTalkGestureDecision.ReleaseOutcome {
        let sessionId = activeVoiceSessionId ?? latestVoiceState?.sessionId ?? UUID().uuidString
        let wasCancelZone = isVoiceInCancelZone

        isHoldingVoiceButton = false
        isVoiceInCancelZone = false
        voicePressStartDate = nil
        activeVoiceSessionId = nil

        let outcome = HoldToTalkGestureDecision.resolveRelease(
            elapsedSeconds: elapsedSeconds,
            isInCancelZone: wasCancelZone,
            wasSystemCancelled: wasSystemCancelled
        )

        switch outcome {
        case .commitStop:
            lightHaptic.impactOccurred()
            let stopCmd = BackgroundVoiceCommand(id: sessionId, action: .stop, mode: selectedVoiceMode)
            sharedStore.saveVoiceCommand(stopCmd)
            CueKeyDarwinNotifier.shared.post(.voiceRequestStop)
            let procMsg = selectedVoiceMode == .direct ? strings.voiceProcessingDirect : strings.voiceProcessingPolish
            latestVoiceState = BackgroundVoiceState(
                sessionId: sessionId,
                status: .processing,
                mode: selectedVoiceMode,
                statusMessage: procMsg
            )
            syncVoicePollTimerIfNeeded()
            refreshCurrentVoiceButtonAppearance()

        case .slideUpCancel:
            let cancelCmd = BackgroundVoiceCommand(id: sessionId, action: .cancel, mode: selectedVoiceMode)
            sharedStore.saveVoiceCommand(cancelCmd)
            CueKeyDarwinNotifier.shared.post(.voiceRequestCancel)
            latestVoiceState = BackgroundVoiceState(
                sessionId: sessionId,
                status: .ready,
                mode: selectedVoiceMode,
                statusMessage: strings.voiceCancelledToast,
                consumed: true
            )
            syncVoicePollTimerIfNeeded()
            refreshCurrentVoiceButtonAppearance()
            showToast(strings.voiceCancelledToast, isError: false)

        case .tooShortCancel:
            let cancelCmd = BackgroundVoiceCommand(id: sessionId, action: .cancel, mode: selectedVoiceMode)
            sharedStore.saveVoiceCommand(cancelCmd)
            CueKeyDarwinNotifier.shared.post(.voiceRequestCancel)
            latestVoiceState = BackgroundVoiceState(
                sessionId: sessionId,
                status: .ready,
                mode: selectedVoiceMode,
                statusMessage: strings.voiceTooShortToast,
                consumed: true
            )
            syncVoicePollTimerIfNeeded()
            refreshCurrentVoiceButtonAppearance()
            showToast(strings.voiceTooShortToast, isError: true)

        case .systemCancel:
            let cancelCmd = BackgroundVoiceCommand(id: sessionId, action: .cancel, mode: selectedVoiceMode)
            sharedStore.saveVoiceCommand(cancelCmd)
            CueKeyDarwinNotifier.shared.post(.voiceRequestCancel)
            latestVoiceState = BackgroundVoiceState(
                sessionId: sessionId,
                status: .ready,
                mode: selectedVoiceMode,
                statusMessage: strings.voiceCancelledToast,
                consumed: true
            )
            syncVoicePollTimerIfNeeded()
            refreshCurrentVoiceButtonAppearance()
        }
        return outcome
    }

    private func consumePendingVoiceResultsIfAvailable() {
        // 1. Check Darwin Background Voice State first
        if let bgState = sharedStore.loadBackgroundVoiceState() {
            latestVoiceState = bgState
            if !bgState.consumed && bgState.isFresh() {
                switch bgState.status {
                case .completed:
                    sharedStore.markBackgroundVoiceStateConsumed(sessionId: bgState.sessionId)
                    latestVoiceState?.consumed = true
                    applyVoiceResult(mode: bgState.mode, rawTranscript: bgState.rawTranscript, candidates: bgState.candidates)
                    return
                case .failed:
                    sharedStore.markBackgroundVoiceStateConsumed(sessionId: bgState.sessionId)
                    latestVoiceState?.consumed = true
                    if let err = bgState.errorMessage, !err.isEmpty {
                        showToast(err, isError: true)
                    }
                    return
                default:
                    break
                }
            }
        }

        // 2. Legacy VoiceRelayPayload fallback
        if let payload = sharedStore.loadVoiceRelayPayload(), payload.isFresh() {
            sharedStore.markVoiceRelayConsumed(id: payload.id)
            applyVoiceResult(mode: payload.mode, rawTranscript: payload.rawTranscript, candidates: payload.candidates)
        }
    }

    private func applyVoiceResult(mode: VoiceRelayMode, rawTranscript: String, candidates: [ReplyCandidate]) {
        switch mode {
        case .direct:
            if !rawTranscript.isEmpty {
                insertTextTracked(rawTranscript)
                panelState = .idle
            }
        case .polish:
            if !candidates.isEmpty {
                let judge = JudgeResult(
                    intent: activePack.judgeSchema.intents.first ?? "语音润色",
                    confidence: 0.9,
                    subtext: "已将语音润色为可直接发送的自然口语",
                    risk: 1,
                    riskReason: "点按候选即可仅上屏目标语",
                    pacing: activePack.judgeSchema.pacingOptions.first ?? "平缓接话",
                    recommendedTones: [activePack.tones.first?.name ?? "自然接话"],
                    fromCache: true,
                    riskLabel: activePack.judgeSchema.riskLabel
                )
                let resp = PipelineResponse(
                    mode: .keywordExpand,
                    contextSummary: "语音润色：\(rawTranscript)",
                    judge: judge,
                    activeTone: activePack.tones.first?.name ?? "自然接话",
                    candidates: candidates,
                    scenarioPackId: activePack.id
                )
                lastContextText = rawTranscript
                panelState = .result(resp)
            } else if !rawTranscript.isEmpty {
                insertTextTracked(rawTranscript)
                panelState = .idle
            }
        }
    }

    // MARK: - Result & Refine Actions

    @objc private func handleToneChipTap(_ sender: UIButton) {
        lightHaptic.impactOccurred()
        guard let toneName = sender.accessibilityLabel, case .result(let resp) = panelState else { return }
        runReplyPipeline(mode: resp.mode, contextText: lastContextText, preferredTone: toneName)
    }

    @objc private func handleRefreshBatch() {
        lightHaptic.impactOccurred()
        guard case .result(let resp) = panelState else { return }
        let avoid = resp.candidates.map(\.text)
        runReplyPipeline(mode: resp.mode, contextText: lastContextText, preferredTone: resp.activeTone, avoidReplies: avoid)
    }

    @objc private func handleToggleJudgeExpanded() {
        lightHaptic.impactOccurred()
        isJudgeExpanded.toggle()
        UIView.transition(
            with: contentStack,
            duration: 0.18,
            options: [.transitionCrossDissolve, .allowUserInteraction]
        ) {
            self.renderPanel()
        }
    }

    @objc private func handleToggleRefineRow(_ sender: UIButton) {
        lightHaptic.impactOccurred()
        expandedRefineIndex = (expandedRefineIndex == sender.tag) ? nil : sender.tag
        UIView.transition(
            with: contentStack,
            duration: 0.18,
            options: [.transitionCrossDissolve, .allowUserInteraction]
        ) {
            self.renderPanel()
        }
    }

    @objc private func handleQuickRefineTap(_ sender: UIButton) {
        lightHaptic.impactOccurred()
        let candIdx = sender.tag / 100
        let refineIdx = sender.tag % 100
        guard case .result(let resp) = panelState,
              candIdx < resp.candidates.count,
              refineIdx < activePack.quickRefines.count else { return }
        let baseReply = resp.candidates[candIdx].text
        let action = activePack.quickRefines[refineIdx]
        runRefineRequest(
            baseReply: baseReply,
            refineLabel: action.label,
            refineInstruction: action.instruction,
            response: resp,
            splitIntoTwo: action.splitIntoTwo
        )
    }

    @objc private func handleCustomRefineFromInput() {
        lightHaptic.impactOccurred()
        guard case .result(let resp) = panelState, let first = resp.candidates.first else { return }
        let customInstruction = readCurrentInputText()
        guard !customInstruction.isEmpty else {
            showToast(strings.drawerCustomRefineEmptyHint, isError: false)
            return
        }
        runRefineRequest(
            baseReply: first.text,
            refineLabel: strings.drawerCustomRefineBtn,
            refineInstruction: customInstruction,
            response: resp,
            splitIntoTwo: false
        )
    }

    private func runRefineRequest(
        baseReply: String,
        refineLabel: String,
        refineInstruction: String,
        response resp: PipelineResponse,
        splitIntoTwo: Bool
    ) {
        let apiKey = secretStore.readPrimaryApiKey()
        guard !apiKey.isEmpty else {
            panelState = .error(strings.noApiKeyWarning)
            renderPanel()
            return
        }

        panelState = .loading(status: strings.formatLoadingRefining(label: refineLabel), stagedJudge: resp.judge)
        renderPanel()

        let requestDocId = activeDocumentId
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let refined = try await self.pipeline.executeRefine(
                    baseReply: baseReply,
                    refineInstruction: refineInstruction,
                    contextText: self.lastContextText,
                    existingJudge: resp.judge,
                    persona: self.activePersona,
                    tones: self.activePack.tones,
                    activeToneName: resp.activeTone,
                    config: self.config,
                    apiKey: apiKey,
                    selfProfile: self.selfProfile,
                    scenarioPack: self.activePack,
                    splitIntoTwo: splitIntoTwo
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeDocumentId == requestDocId else { return }
                    self.expandedRefineIndex = nil
                    self.panelState = .result(refined)
                    self.renderPanel()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeDocumentId == requestDocId else { return }
                    self.panelState = .error(error.localizedDescription)
                    self.renderPanel()
                }
            }
        }
    }

    @objc private func handleInsertCandidate(_ sender: UIControl) {
        guard case .result(let resp) = panelState, sender.tag < resp.candidates.count else { return }
        let candidate = resp.candidates[sender.tag]
        // Strict cross-lingual safety invariant: NEVER insert backTranslation!
        insertTextTracked(CrossLingualResolver.commitPayloadFor(candidate))
        // Crisp green tactile confirmation flash on the tapped candidate card
        var ancestor = sender.superview
        while let view = ancestor {
            if view is ShadowCardView {
                let prevBorder = view.layer.borderColor
                let prevWidth = view.layer.borderWidth
                view.layer.borderColor = theme.riskLow.cgColor
                view.layer.borderWidth = 1.5
                UIView.animate(withDuration: 0.28, delay: 0.16, options: [.allowUserInteraction]) {
                    view.layer.borderColor = prevBorder
                    view.layer.borderWidth = prevWidth
                }
                break
            }
            ancestor = view.superview
        }
    }

    @objc private func handleInsertSegment1(_ sender: UIButton) {
        guard case .result(let resp) = panelState,
              sender.tag < resp.candidates.count,
              resp.candidates[sender.tag].segments.count >= 1 else { return }
        insertTextTracked(resp.candidates[sender.tag].segments[0])
    }

    @objc private func handleInsertSegment2(_ sender: UIButton) {
        guard case .result(let resp) = panelState,
              sender.tag < resp.candidates.count,
              resp.candidates[sender.tag].segments.count >= 2 else { return }
        insertTextTracked(resp.candidates[sender.tag].segments[1])
    }

    @objc private func handleSaveExtractedFacts() {
        lightHaptic.impactOccurred()
        guard !pendingExtractedFacts.isEmpty else { return }
        let joined = pendingExtractedFacts.joined(separator: "；")
        var updatedPersonas = personas
        let savedName: String

        if !activePersona.isGeneric, let idx = updatedPersonas.firstIndex(where: { $0.id == activePersona.id }) {
            let current = updatedPersonas[idx].preferencesAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines)
            updatedPersonas[idx].preferencesAndTaboos = current.isEmpty ? joined : "\(current)；\(joined)"
            activePersona = updatedPersonas[idx]
            personas = updatedPersonas
            sharedStore.savePersonas(updatedPersonas)
            savedName = activePersona.name
        } else if let rawContact = lastDetectedContactName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  rawContact.count >= 2 {
            // Zero-Friction Auto-Memory: auto-create & bind PersonaProfile in 1 tap!
            let created = PersonaProfile(
                id: "persona_\(Int(Date().timeIntervalSince1970))",
                name: rawContact,
                relationshipStage: "沟通中",
                preferencesAndTaboos: joined,
                myPositioning: "真诚松弛",
                scenarioId: activePack.id
            )
            updatedPersonas.append(created)
            activePersona = created
            personas = updatedPersonas
            personaWasAutoBound = true
            sharedStore.savePersonas(updatedPersonas)
            sharedStore.saveActivePersonaId(created.id)
            applyThemeAndStrings()
            savedName = rawContact
        } else {
            return
        }

        pendingExtractedFacts = []
        renderPanel()
        showToast("已记住「\(savedName)」的偏好信息", isError: false, isSuccess: true)
    }

    @objc private func handleIgnoreExtractedFacts() {
        lightHaptic.impactOccurred()
        pendingExtractedFacts = []
        renderPanel()
    }

    // MARK: - Ask AI Actions

    @objc private func handleAskFromInput() {
        lightHaptic.impactOccurred()
        let q = readCurrentInputText()
        guard !q.isEmpty else {
            panelState = .error("输入框为空，请先输入要问 AI 的问题。")
            renderPanel()
            return
        }
        runAskAiTurn(question: q, sourceTag: "输入框")
    }

    @objc private func handleAskFromScreenshot() {
        lightHaptic.impactOccurred()
        guard hasFullAccess else {
            showToast(
                strings.noFullAccessReadScreenError,
                isError: true,
                actionTitle: strings.noFullAccessActionTitle,
                actionHandler: { [weak self] in self?.handleOpenSettings() }
            )
            return
        }
        let currentDocStr = currentDocumentIdString
        let validation = ScreenshotCacheGuard.validate(
            cache: sharedStore.loadScreenshotCache(),
            currentDocumentId: currentDocStr,
            lastConsumption: sharedStore.loadScreenshotConsumption(),
            maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds
        )
        switch validation {
        case .valid(let cache):
            if let currentDocStr, !currentDocStr.isEmpty {
                let rec = ScreenshotConsumptionRecord(
                    screenshotEpochMs: cache.capturedAtEpochMs,
                    documentId: currentDocStr,
                    contactName: cache.detectedContactName
                )
                cachedScreenshotConsumption = rec
                sharedStore.saveScreenshotConsumption(rec)
            }
            runAskAiTurn(question: "请分析以下截图内容并给出清晰结论：\n\(cache.transcript)", sourceTag: "截图")
        case .alreadyConsumedInOtherConversation:
            showToast("缓存为上一对话的旧截图，请轻点背面重新截取当前屏幕", isError: true)
        case .expired:
            showToast("上次截图已超过 1 分钟，请先轻点背面重新截屏当前对话", isError: true)
        case .missing:
            panelState = .error(strings.noScreenshotOrLiveCacheError)
            renderPanel()
        }
    }

    @objc private func handleInsertLastAskAiReply() {
        guard let reply = askAiSession.lastAssistantReply() else { return }
        insertTextTracked(reply)
    }

    private func runAskAiTurn(question: String, sourceTag: String) {
        guard !isSecureFieldActive else { return }
        guard hasFullAccess else {
            panelState = .error(strings.noFullAccessReadScreenError)
            renderPanel()
            return
        }
        let apiKey = secretStore.readPrimaryApiKey()
        guard !apiKey.isEmpty else {
            panelState = .error(strings.noApiKeyWarning)
            renderPanel()
            return
        }
        askAiSession.addUserTurn(question, sourceTag: sourceTag)
        lastRetryAction = { [weak self] in
            self?.runAskAiTurn(question: question, sourceTag: sourceTag)
        }
        panelState = .loading(status: "AI 思考中…", stagedJudge: nil)
        renderPanel()

        let messages = askAiSession.buildRequestMessages(selfProfile: selfProfile, replyLanguage: config.replyLanguage)
        let requestDocId = activeDocumentId
        streamingAskAiPreview = nil
        streamingAskAiLabel = nil
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let answer = try await self.apiClient.chatCompletionMessagesStream(
                    config: self.config,
                    apiKey: apiKey,
                    messages: messages,
                    temperature: 0.4,
                    maxTokens: 700,
                    onDelta: { [weak self] partial in
                        await MainActor.run {
                            guard let self, self.activeDocumentId == requestDocId else { return }
                            self.streamingAskAiPreview = partial
                            if let label = self.streamingAskAiLabel {
                                // Fast in-place label update: ZERO full-hierarchy renderPanel() rebuilds!
                                label.text = "AI：\(partial)"
                            } else {
                                self.renderPanel()
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeDocumentId == requestDocId else { return }
                    self.streamingAskAiPreview = nil
                    self.streamingAskAiLabel = nil
                    self.askAiSession.addAssistantTurn(answer)
                    self.panelState = .idle
                    self.renderPanel()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeDocumentId == requestDocId else { return }
                    self.streamingAskAiPreview = nil
                    self.streamingAskAiLabel = nil
                    self.panelState = .error(error.localizedDescription)
                    self.renderPanel()
                }
            }
        }
    }

    // MARK: - Bottom Bar Actions

    @objc private func handleToggleQuickSymbolBar() {
        lightHaptic.impactOccurred()
        isQuickSymbolBarExpanded.toggle()
        if isQuickSymbolBarExpanded {
            rebuildQuickSymbolBarButtons()
            quickSymbolScrollView.setContentOffset(.zero, animated: false)
        }
        updateQuickSymbolToggleAppearance()
        updateKeyboardHeightConstraint()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    @objc private func handleToggleQuickSymbolMode() {
        lightHaptic.impactOccurred()
        quickSymbolMode = QuickSymbolCatalog.toggledMode(from: quickSymbolMode)
        rebuildQuickSymbolBarButtons()
        quickSymbolScrollView.setContentOffset(.zero, animated: false)
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    @objc private func handleTapQuickSymbol(_ sender: UIButton) {
        let items = QuickSymbolCatalog.items(for: quickSymbolMode)
        guard sender.tag >= 0 && sender.tag < items.count else { return }
        let item = items[sender.tag]
        lightHaptic.impactOccurred()
        QuickSymbolCatalog.commitPreservingUndoState(
            item: item,
            undoInsertedLengths: &undoInsertedLengths
        ) { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
    }

    @objc private func handleUndo() {
        lightHaptic.impactOccurred()
        if let count = undoInsertedLengths.popLast(), count > 0 {
            for _ in 0..<count {
                textDocumentProxy.deleteBackward()
            }
            return
        }
        // Recover accidentally cleared input when undo stack is empty
        if let cleared = lastClearedInputForUndo, !cleared.isEmpty {
            lastClearedInputForUndo = nil
            textDocumentProxy.insertText(cleared)
            undoInsertedLengths.append(cleared.count)
        }
    }

    @objc private func handleBackspaceTouchDown() {
        lightHaptic.prepare()
        handleBackspace()
        stopBackspaceRepeat()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.backspaceRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.075, repeats: true) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.textDocumentProxy.deleteBackward()
                    self?.lightHaptic.impactOccurred(intensity: 0.55)
                }
            }
        }
        backspaceHoldWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    @objc private func handleBackspaceTouchEnd() {
        stopBackspaceRepeat()
    }

    private func stopBackspaceRepeat() {
        backspaceHoldWorkItem?.cancel()
        backspaceHoldWorkItem = nil
        backspaceRepeatTimer?.invalidate()
        backspaceRepeatTimer = nil
    }

    @objc private func handleBackspace() {
        lightHaptic.impactOccurred()
        textDocumentProxy.deleteBackward()
    }

    @objc private func handleClearInput() {
        lightHaptic.impactOccurred()
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        if !before.isEmpty {
            lastClearedInputForUndo = before
        }
        for _ in 0..<before.count {
            textDocumentProxy.deleteBackward()
        }
    }

    @objc private func handleReturnKeyTap() {
        mediumHaptic.impactOccurred()
        textDocumentProxy.insertText("\n")
    }

    @objc private func handleNextKeyboardTap() {
        lightHaptic.impactOccurred()
        advanceToNextInputMode()
    }

    @objc private func handleOpenSettings() {
        lightHaptic.impactOccurred()
        openContainingAppURL("cuekey://settings")
    }

    // MARK: - Core Pipeline Execution

    private func runReplyPipeline(
        mode: AssistMode,
        contextText: String,
        preferredTone: String? = nil,
        avoidReplies: [String] = []
    ) {
        guard !isSecureFieldActive else { return }
        guard hasFullAccess else {
            panelState = .error(strings.noFullAccessReadScreenError)
            renderPanel()
            return
        }
        let apiKey = secretStore.readPrimaryApiKey()
        guard !apiKey.isEmpty else {
            panelState = .error(strings.noApiKeyWarning)
            renderPanel()
            return
        }
        let jevApiKey = secretStore.readJevApiKey()
        lastContextText = contextText
        lastRetryAction = { [weak self] in
            self?.runReplyPipeline(mode: mode, contextText: contextText, preferredTone: preferredTone, avoidReplies: avoidReplies)
        }
        expandedRefineIndex = nil
        isJudgeExpanded = false
        panelState = .loading(status: strings.loadingJudging, stagedJudge: nil)
        renderPanel()

        let requestDocId = activeDocumentId
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await self.pipeline.execute(
                    mode: mode,
                    contextText: contextText,
                    persona: self.activePersona,
                    tones: self.activePack.tones,
                    config: self.config,
                    apiKey: apiKey,
                    jevApiKey: jevApiKey,
                    preferredToneName: preferredTone,
                    avoidReplies: avoidReplies,
                    selfProfile: self.selfProfile,
                    scenarioPack: self.activePack,
                    onJudgeReady: { [weak self] stagedJudge in
                        guard let self, !Task.isCancelled else { return }
                        await MainActor.run {
                            guard self.activeDocumentId == requestDocId else { return }
                            self.panelState = .loading(status: self.strings.loadingDrafting, stagedJudge: stagedJudge)
                            self.renderPanel()
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeDocumentId == requestDocId else { return }
                    self.pendingExtractedFacts = response.judge.extractedFacts
                    self.panelState = .result(response)
                    self.renderPanel()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.activeDocumentId == requestDocId else { return }
                    self.panelState = .error(error.localizedDescription)
                    self.renderPanel()
                }
            }
        }
    }

    private func applyContactAutoBinding(detectedName: String?) {
        lastDetectedContactName = detectedName
        let resolution = ContactPersonaMatcher.resolveOcrContactBinding(
            detectedContactName: detectedName,
            currentPersona: activePersona,
            personas: personas
        )
        if resolution.action == .switchToMatched {
            activePersona = resolution.targetPersona
            personaWasAutoBound = true
            sharedStore.saveActivePersonaId(activePersona.id)
            if !activePersona.scenarioId.isEmpty,
               let matchedPack = scenarioPacks.first(where: { $0.id == activePersona.scenarioId }) {
                activePack = matchedPack
                sharedStore.saveActiveScenarioPackId(activePack.id)
            }
            applyThemeAndStrings()
        } else if resolution.action == .unbindToGeneric {
            activePersona = resolution.targetPersona
            personaWasAutoBound = false
            sharedStore.saveActivePersonaId(activePersona.id)
            applyThemeAndStrings()
        }
    }

    private func readCurrentInputText() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let after = textDocumentProxy.documentContextAfterInput ?? ""
        return (before + after).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func insertTextTracked(_ text: String) {
        guard !text.isEmpty else { return }
        notifyHaptic.notificationOccurred(.success)
        textDocumentProxy.insertText(text)
        undoInsertedLengths.append(text.count)
        if undoInsertedLengths.count > 10 {
            undoInsertedLengths.removeFirst()
        }
    }

    private func openContainingAppURL(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }

    #if DEBUG
    // MARK: - Debug-Only Simulator QA Hooks (Compiled out of Release builds)

    var debugToastContainerView: UIView { toastContainer }
    var debugToastTextLabel: UILabel { toastLabel }
    var debugContentStackView: UIStackView { contentStack }
    var debugContentScrollView: UIScrollView { contentScrollView }
    var debugBottomBarView: UIStackView { bottomBar }
    var debugTopBarView: UIView { topBar }
    var debugNextKeyboardButton: UIButton { nextKeyboardButton }
    var debugReturnButton: UIButton { returnButton }
    var debugContextPickerButton: UIButton { contextPickerButton }
    var debugToolsDrawerToggleButton: UIButton { toolsDrawerToggleButton }
    var debugIsToolsDrawerExpanded: Bool { isToolsDrawerExpanded }
    var debugExpandedRefineIndex: Int? { expandedRefineIndex }
    var debugScreenshotEngineMode: ScreenshotEngineMode { config.screenshotEngineMode }
    var debugSelectedVoiceMode: VoiceRelayMode { selectedVoiceMode }
    var debugIsDraftPulseBannerVisible: Bool {
        guard let tile = currentDraftTile else { return false }
        return tile.superview != nil && !tile.isHidden
    }
    var debugQuickSymbolToggleButton: UIButton { quickSymbolToggleButton }
    var debugQuickSymbolBarContainer: UIStackView { quickSymbolBarContainer }
    var debugQuickSymbolModeButton: UIButton { quickSymbolModeButton }
    var debugQuickSymbolButtons: [UIButton] {
        quickSymbolStack.arrangedSubviews.compactMap { $0 as? UIButton }
    }
    var debugIsQuickSymbolBarExpanded: Bool { isQuickSymbolBarExpanded }
    var debugQuickSymbolMode: QuickSymbolMode { quickSymbolMode }
    var debugUndoStackDepth: Int { undoInsertedLengths.count }
    var debugCurrentLiveBannerView: UIView? { currentLiveBannerView }
    var debugCurrentVoicePanelView: UIView? { currentVoicePanelView }
    var debugIsLiveBannerVisible: Bool {
        guard let banner = currentLiveBannerView else { return false }
        return banner.superview != nil && !banner.isHidden
    }

    func debugTriggerLiveSnapshotDarwinArrival() {
        guard !isSecureFieldActive else { return }
        cachedLiveSnapshot = sharedStore.loadLiveScreenSnapshot()
        updateKeyboardHeightConstraint()
        if case .idle = panelState {
            renderPanel()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugResetSuppressedLiveBanner() {
        suppressedLiveSnapshotUpdatedAtMs = 0
    }

    func debugTapQuickSymbolToggle() {
        handleToggleQuickSymbolBar()
    }

    func debugTapQuickSymbolMode() {
        handleToggleQuickSymbolMode()
    }

    func debugTapQuickSymbol(id: String) {
        let items = QuickSymbolCatalog.items(for: quickSymbolMode)
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let dummy = UIButton()
        dummy.tag = idx
        handleTapQuickSymbol(dummy)
    }

    var debugContextPillTitle: String {
        if let attr = contextPickerButton.configuration?.attributedTitle {
            return String(attr.characters)
        }
        return contextPickerButton.currentTitle ?? ""
    }

    var debugReturnButtonTitle: String {
        if let attr = returnButton.configuration?.attributedTitle {
            return String(attr.characters)
        }
        return returnButton.currentTitle ?? ""
    }

    func debugRefreshAll() {
        reloadSharedState()
        refreshSecurityState()
        updateKeyboardHeightConstraint()
        applyThemeAndStrings()
        renderPanel()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugTapToolsDrawerToggle() {
        handleToggleToolsDrawer()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugToggleVoiceModeInDrawer() {
        handleToggleVoiceModeFromDrawer()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugToggleVlEngineInDrawer() {
        handleToggleVlEngineFromDrawer()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugExpandRefine(at index: Int) {
        let dummy = UIButton()
        dummy.tag = index
        handleToggleRefineRow(dummy)
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugSetIdle(hideToast: Bool = true) {
        currentTab = .reply
        isPickerVisible = false
        panelState = .idle
        if hideToast {
            self.hideToast(animated: false)
        }
        debugRefreshAll()
    }

    func debugTriggerToast(_ message: String, isError: Bool) {
        debugSetIdle(hideToast: true)
        showToast(message, isError: isError, animated: false)
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugSetLoading(status: String, stagedJudge: JudgeResult? = nil) {
        hideToast(animated: false)
        currentTab = .reply
        isPickerVisible = false
        panelState = .loading(status: status, stagedJudge: stagedJudge)
        debugRefreshAll()
    }

    func debugSetResult(_ response: PipelineResponse) {
        hideToast(animated: false)
        currentTab = .reply
        isPickerVisible = false
        panelState = .result(response)
        debugRefreshAll()
    }

    func debugSetResultWithAutoMemory(_ response: PipelineResponse, detectedContactName: String?, facts: [String]) {
        hideToast(animated: false)
        currentTab = .reply
        isPickerVisible = false
        lastDetectedContactName = detectedContactName
        pendingExtractedFacts = facts
        panelState = .result(response)
        debugRefreshAll()
    }

    func debugSetAskAi(turns: [(role: String, text: String)]) {
        hideToast(animated: false)
        currentTab = .askAi
        isPickerVisible = false
        panelState = .idle
        askAiSession.clear()
        for t in turns {
            if t.role == AskAiSession.roleUser {
                askAiSession.addUserTurn(t.text, sourceTag: "输入框")
            } else {
                askAiSession.addAssistantTurn(t.text)
            }
        }
        debugRefreshAll()
    }

    func debugTapCandidate(at index: Int) {
        let dummy = UIControl()
        dummy.tag = index
        handleInsertCandidate(dummy)
    }

    func debugTapReturnKey() {
        handleReturnKeyTap()
    }

    func debugTapBackspace() {
        handleBackspace()
    }

    func debugTapUndo() {
        handleUndo()
    }

    func debugTapClearInput() {
        handleClearInput()
    }

    func debugTapDeactivateMic() {
        handleDeactivateBackgroundMic()
    }

    var debugVoicePrimaryText: String {
        currentVoicePrimaryLabel?.text ?? ""
    }

    var debugVoiceSubText: String {
        currentVoiceSubLabel?.text ?? ""
    }

    var debugVoiceSpinnerAnimating: Bool {
        currentVoiceSpinner?.isAnimating ?? false
    }

    func debugSetVoiceChannelState(
        online: Bool,
        keepAliveEnabled: Bool = true,
        idleTimeoutSeconds: Int = 60
    ) {
        var cfg = sharedStore.loadConfig()
        cfg.enableBackgroundVoiceKeepAlive = keepAliveEnabled
        cfg.voiceIdleTimeoutSeconds = idleTimeoutSeconds
        sharedStore.saveConfig(cfg)
        let beat = BackgroundVoiceHeartbeat(
            isActive: online,
            heartbeatAtEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            idleTimeoutSeconds: TimeInterval(idleTimeoutSeconds)
        )
        cachedVoiceHeartbeat = beat
        sharedStore.saveBackgroundVoiceHeartbeat(beat)
        isHoldingVoiceButton = false
        isVoiceInCancelZone = false
        voicePressStartDate = nil
        let resetVoiceState = BackgroundVoiceState(
            status: online ? .ready : .idle,
            mode: selectedVoiceMode,
            consumed: true
        )
        sharedStore.saveBackgroundVoiceState(resetVoiceState, notify: false)
        latestVoiceState = resetVoiceState
        debugSetIdle(hideToast: true)
    }

    func debugSimulateVoiceTouchDown() {
        beginHoldVoiceRecording(originY: 250)
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func debugSimulateVoiceDragUp(points: Double) {
        updateHoldVoiceCancelZone(upwardDragPoints: points)
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    @discardableResult
    func debugSimulateVoiceRelease(
        elapsedSeconds: TimeInterval,
        wasSystemCancelled: Bool = false
    ) -> HoldToTalkGestureDecision.ReleaseOutcome {
        let outcome = finishHoldVoiceGesture(
            elapsedSeconds: elapsedSeconds,
            wasSystemCancelled: wasSystemCancelled
        )
        // Ensure toast (if any) renders immediately without CoreAnimation fade lag in snapshots
        if !toastContainer.isHidden {
            toastContainer.layer.removeAllAnimations()
            toastContainer.alpha = 1
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        return outcome
    }

    func debugSetVoiceProcessing(mode: VoiceRelayMode) {
        selectedVoiceMode = mode
        isHoldingVoiceButton = false
        isVoiceInCancelZone = false
        let procState = BackgroundVoiceState(
            sessionId: "qa-proc",
            status: .processing,
            mode: mode,
            statusMessage: mode == .direct ? strings.voiceProcessingDirect : strings.voiceProcessingPolish
        )
        sharedStore.saveBackgroundVoiceState(procState, notify: false)
        latestVoiceState = procState
        debugSetIdle(hideToast: true)
    }
    #endif
}
