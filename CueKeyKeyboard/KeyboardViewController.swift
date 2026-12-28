import UIKit
import CueKeyCore

/// Pure UIKit custom keyboard extension adhering strictly to iOS's ~50-60MB memory ceiling.
/// Implements CueKey's 3-layer state machine: Top Bar + Idle/Result/AskAI Panel + Bottom Utility Bar.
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

    // MARK: - Dependencies (Lightweight, Zero Heavy Frameworks)

    private let sharedStore = CueKeySharedStore()
    private let secretStore = KeychainSecretStore()
    private let apiClient = AiApiClient()
    private lazy var pipeline = JudgeDraftPipeline(gateway: apiClient)
    private let askAiSession = AskAiSession()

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
    private var lastContextText: String = ""
    private var lastDetectedContactName: String?
    private var clipboardBuffer: [String] = []
    private var undoInsertedLengths: [Int] = []
    private var expandedRefineIndex: Int?
    private var pendingExtractedFacts: [String] = []
    private var activeTask: Task<Void, Never>?
    private var isPickerVisible: Bool = false

    // MARK: - UI Hierarchy

    private var heightConstraint: NSLayoutConstraint?
    private let rootStack = UIStackView()

    // Top bar
    private let topBar = UIView()
    private let modeSegment = UISegmentedControl(items: ["回消息", "问AI"])
    private let contextPickerButton = UIButton(type: .system)
    private let langCycleButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)

    // Middle scrollable content area
    private let contentScrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Bottom utility bar
    private let bottomBar = UIStackView()
    private let undoButton = UIButton(type: .system)
    private let backspaceButton = UIButton(type: .system)
    private let clearInputButton = UIButton(type: .system)
    private let nextKeyboardButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        reloadSharedState()
        setupViews()
        applyThemeAndStrings()
        renderPanel()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadSharedState()
        sharedStore.recordKeyboardStatus(hasFullAccess: hasFullAccess)
        updateKeyboardHeightConstraint()
        applyThemeAndStrings()
        consumePendingVoiceRelayIfAvailable()
        renderPanel()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyThemeAndStrings()
        renderPanel()
    }

    public override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Immediately release caches to stay well under iOS keyboard memory ceiling.
        pipeline.clearCache()
        clipboardBuffer.removeAll(keepingCapacity: false)
        undoInsertedLengths.removeAll(keepingCapacity: false)
    }

    // MARK: - State Loading

    private func reloadSharedState() {
        config = sharedStore.loadConfig()
        selfProfile = sharedStore.loadSelfProfile()
        personas = sharedStore.loadPersonas()
        activePersona = sharedStore.activePersona()
        scenarioPacks = sharedStore.loadScenarioPacks()
        activePack = sharedStore.activeScenarioPack()
        strings = CueKeyStrings.forLanguage(config.appLanguage)
    }

    private func updateKeyboardHeightConstraint() {
        let screenHeight = UIScreen.main.bounds.height
        let percent = CGFloat(config.normalizedKeyboardHeightPercent()) / 100.0
        let targetHeight = min(max(screenHeight * percent, 260), 460)
        if let heightConstraint {
            heightConstraint.constant = targetHeight
        } else {
            let c = view.heightAnchor.constraint(equalToConstant: targetHeight)
            c.priority = UILayoutPriority(999)
            c.isActive = true
            heightConstraint = c
        }
    }

    // MARK: - View Construction

    private func setupViews() {
        rootStack.axis = .vertical
        rootStack.spacing = 6
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6)
        ])

        setupTopBar()
        setupMiddleScroll()
        setupBottomBar()

        rootStack.addArrangedSubview(topBar)
        rootStack.addArrangedSubview(contentScrollView)
        rootStack.addArrangedSubview(bottomBar)
    }

    private func setupTopBar() {
        let barStack = UIStackView()
        barStack.axis = .horizontal
        barStack.alignment = .center
        barStack.spacing = 6
        barStack.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(barStack)

        NSLayoutConstraint.activate([
            barStack.topAnchor.constraint(equalTo: topBar.topAnchor),
            barStack.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            barStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            barStack.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 32)
        ])

        modeSegment.selectedSegmentIndex = 0
        modeSegment.addTarget(self, action: #selector(handleModeChange), for: .valueChanged)
        modeSegment.setContentHuggingPriority(.required, for: .horizontal)

        configureCompactPillButton(contextPickerButton, fontSize: 12)
        contextPickerButton.addTarget(self, action: #selector(handleTogglePicker), for: .touchUpInside)
        contextPickerButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureCompactPillButton(langCycleButton, fontSize: 11)
        langCycleButton.addTarget(self, action: #selector(handleCycleLanguage), for: .touchUpInside)
        langCycleButton.setContentHuggingPriority(.required, for: .horizontal)

        configureCompactPillButton(clearButton, fontSize: 11)
        clearButton.addTarget(self, action: #selector(handleClearPanel), for: .touchUpInside)
        clearButton.setContentHuggingPriority(.required, for: .horizontal)

        barStack.addArrangedSubview(modeSegment)
        barStack.addArrangedSubview(contextPickerButton)
        barStack.addArrangedSubview(langCycleButton)
        barStack.addArrangedSubview(clearButton)
    }

    private func setupMiddleScroll() {
        contentScrollView.showsVerticalScrollIndicator = true
        contentScrollView.alwaysBounceVertical = true
        contentScrollView.translatesAutoresizingMaskIntoConstraints = false

        contentStack.axis = .vertical
        contentStack.spacing = 8
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentScrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: contentScrollView.topAnchor, constant: 2),
            contentStack.leadingAnchor.constraint(equalTo: contentScrollView.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: contentScrollView.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: contentScrollView.bottomAnchor, constant: -4),
            contentStack.widthAnchor.constraint(equalTo: contentScrollView.widthAnchor)
        ])
    }

    private func setupBottomBar() {
        bottomBar.axis = .horizontal
        bottomBar.distribution = .fillEqually
        bottomBar.spacing = 6
        bottomBar.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let buttons = [undoButton, backspaceButton, clearInputButton, nextKeyboardButton, settingsButton]
        for btn in buttons {
            configureCompactPillButton(btn, fontSize: 12)
            bottomBar.addArrangedSubview(btn)
        }

        undoButton.addTarget(self, action: #selector(handleUndo), for: .touchUpInside)
        backspaceButton.addTarget(self, action: #selector(handleBackspace), for: .touchUpInside)
        clearInputButton.addTarget(self, action: #selector(handleClearInput), for: .touchUpInside)
        nextKeyboardButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        nextKeyboardButton.addTarget(self, action: #selector(handleNextKeyboardTap), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(handleOpenSettings), for: .touchUpInside)
    }

    private func configureCompactPillButton(_ button: UIButton, fontSize: CGFloat) {
        button.titleLabel?.font = .systemFont(ofSize: fontSize, weight: .medium)
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.layer.cornerRadius = 8
        button.layer.borderWidth = 0.8
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
    }

    private func applyThemeAndStrings() {
        theme = KeyboardTheme.resolve(themeMode: config.themeMode, palette: config.colorPalette, traits: traitCollection)
        view.backgroundColor = theme.background

        modeSegment.setTitle(strings.modeReply, forSegmentAt: 0)
        modeSegment.setTitle(strings.modeAskAi, forSegmentAt: 1)

        let personaTitle = activePersona.isGeneric ? "通用" : String(activePersona.name.prefix(6))
        contextPickerButton.setTitle("\(activePack.icon) \(activePack.name) · \(personaTitle) ▾", for: .normal)
        langCycleButton.setTitle("\(strings.targetLangPrefix):\(config.replyLanguage.shortBadge)", for: .normal)
        clearButton.setTitle(strings.clearPanel, for: .normal)

        undoButton.setTitle("↩ \(strings.btnUndo)", for: .normal)
        backspaceButton.setTitle("⌫ \(strings.btnBackspace)", for: .normal)
        clearInputButton.setTitle(strings.btnClearInput, for: .normal)
        nextKeyboardButton.setTitle("🌐 \(strings.btnSwitchKeyboard)", for: .normal)
        settingsButton.setTitle("⚙ \(strings.btnSettings)", for: .normal)

        let pillButtons = [contextPickerButton, langCycleButton, clearButton, undoButton, backspaceButton, clearInputButton, nextKeyboardButton, settingsButton]
        for btn in pillButtons {
            btn.backgroundColor = theme.surface
            btn.setTitleColor(theme.primaryText, for: .normal)
            btn.layer.borderColor = theme.border.cgColor
        }
        langCycleButton.setTitleColor(theme.accent, for: .normal)
        langCycleButton.backgroundColor = theme.accentSoft
    }

    // MARK: - Panel Rendering

    private func renderPanel() {
        contentStack.arrangedSubviews.forEach { view in
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if !hasFullAccess {
            contentStack.addArrangedSubview(makeBannerCard(
                text: strings.noFullAccessWarning,
                bg: theme.cautionBg,
                fg: theme.cautionText
            ))
        }

        if isPickerVisible {
            contentStack.addArrangedSubview(makeScenarioPersonaPickerCard())
            return
        }

        switch currentTab {
        case .askAi:
            renderAskAiPanel()
        case .reply:
            renderReplyPanel()
        }
    }

    private func renderReplyPanel() {
        switch panelState {
        case .idle:
            renderReplyIdle()
        case .loading(let status, let stagedJudge):
            contentStack.addArrangedSubview(makeLoadingRow(status: status))
            if let stagedJudge {
                contentStack.addArrangedSubview(makeJudgeCard(stagedJudge))
            }
        case .result(let response):
            if let notice = response.fallbackUsedNotice, !notice.isEmpty {
                contentStack.addArrangedSubview(makeBannerCard(text: notice, bg: theme.accentSoft, fg: theme.accent))
            }
            contentStack.addArrangedSubview(makeJudgeCard(response.judge))
            contentStack.addArrangedSubview(makeToneSwitcherRow(activeTone: response.activeTone, recommended: response.judge.recommendedTones))
            for (idx, candidate) in response.candidates.enumerated() {
                contentStack.addArrangedSubview(makeCandidateCard(candidate: candidate, index: idx, response: response))
            }
            if !pendingExtractedFacts.isEmpty && ContactPersonaMatcher.canWriteFactsToPersona(activePersona: activePersona, lastDetectedContactName: lastDetectedContactName) {
                contentStack.addArrangedSubview(makeExtractedFactsCard(pendingExtractedFacts))
            }
        case .error(let msg):
            contentStack.addArrangedSubview(makeBannerCard(text: msg, bg: theme.cautionBg, fg: theme.cautionText))
            renderReplyIdle()
        }
    }

    private func renderReplyIdle() {
        // 1. Optional ReplayKit Live Screen Banner
        if let snapshot = sharedStore.loadLiveScreenSnapshot(),
           snapshot.isHeartbeatAlive() || !snapshot.recentOtherMessages.isEmpty,
           let latest = snapshot.latestOtherMessage {
            contentStack.addArrangedSubview(makeLiveScreenCard(snapshot: snapshot, latestMessage: latest))
        }

        // 2. Compact 2x2 Action Grid
        let shortcutCache = sharedStore.loadScreenshotCache()
        let shotSubtitle: String
        if let cache = shortcutCache, cache.isFresh() {
            let contact = cache.detectedContactName ?? "最新截图"
            shotSubtitle = "已就绪 · \(contact)"
        } else {
            shotSubtitle = "背面轻点 / 快捷指令"
        }

        let clipSubtitle = clipboardBuffer.isEmpty
            ? "读取复制的聊天"
            : "已暂存 \(clipboardBuffer.count) 段 · 点按分析"

        let row1 = UIStackView(arrangedSubviews: [
            makeActionTile(
                icon: "📸",
                title: strings.actionReadShortcutScreenshot,
                subtitle: shotSubtitle,
                highlighted: shortcutCache?.isFresh() == true,
                action: #selector(handleReadShortcutScreenshot)
            ),
            makeActionTile(
                icon: "📋",
                title: strings.actionReadClipboard,
                subtitle: clipSubtitle,
                highlighted: !clipboardBuffer.isEmpty,
                action: #selector(handleReadClipboard)
            )
        ])
        row1.axis = .horizontal
        row1.distribution = .fillEqually
        row1.spacing = 8

        let row2 = UIStackView(arrangedSubviews: [
            makeActionTile(
                icon: "🩺",
                title: strings.actionDraftCheck,
                subtitle: "体检输入框草稿防踩雷",
                highlighted: false,
                action: #selector(handleDraftCheck)
            ),
            makeActionTile(
                icon: "✨",
                title: strings.actionIcebreaker,
                subtitle: "低压力自然开场 / 续聊",
                highlighted: false,
                action: #selector(handleIcebreaker)
            )
        ])
        row2.axis = .horizontal
        row2.distribution = .fillEqually
        row2.spacing = 8

        contentStack.addArrangedSubview(row1)
        contentStack.addArrangedSubview(row2)

        // Append clipboard utility strip
        let appendRow = UIStackView()
        appendRow.axis = .horizontal
        appendRow.spacing = 8
        let appendBtn = makeSmallButton(title: strings.actionAppendClipboard, action: #selector(handleAppendClipboard))
        appendRow.addArrangedSubview(appendBtn)
        if !clipboardBuffer.isEmpty {
            let clearClipBtn = makeSmallButton(title: "清空暂存(\(clipboardBuffer.count))", action: #selector(handleClearClipboardBuffer))
            appendRow.addArrangedSubview(clearClipBtn)
        }
        contentStack.addArrangedSubview(appendRow)

        // 3. Thumb-friendly Voice Relay Dock (Direct & Polish)
        let voiceDock = UIStackView(arrangedSubviews: [
            makeVoiceButton(title: "🎙 \(strings.actionVoiceDirect)", subtitle: "录音去口癖直出", primary: false, action: #selector(handleVoiceDirect)),
            makeVoiceButton(title: "✨ \(strings.actionVoicePolish)", subtitle: "第一人称润色/跨语翻译", primary: true, action: #selector(handleVoicePolish))
        ])
        voiceDock.axis = .horizontal
        voiceDock.distribution = .fillEqually
        voiceDock.spacing = 8
        contentStack.addArrangedSubview(voiceDock)
    }

    private func renderAskAiPanel() {
        let actionRow = UIStackView(arrangedSubviews: [
            makeSmallButton(title: "⌨️ \(strings.askFromInput)", action: #selector(handleAskFromInput)),
            makeSmallButton(title: "📋 \(strings.askFromClipboard)", action: #selector(handleAskFromClipboard)),
            makeSmallButton(title: "📸 \(strings.askFromScreenshot)", action: #selector(handleAskFromScreenshot))
        ])
        actionRow.axis = .horizontal
        actionRow.distribution = .fillEqually
        actionRow.spacing = 6
        contentStack.addArrangedSubview(actionRow)

        if case .loading(let status, _) = panelState {
            contentStack.addArrangedSubview(makeLoadingRow(status: status))
        } else if case .error(let msg) = panelState {
            contentStack.addArrangedSubview(makeBannerCard(text: msg, bg: theme.cautionBg, fg: theme.cautionText))
        }

        let turns = askAiSession.history()
        if turns.isEmpty {
            contentStack.addArrangedSubview(makeBannerCard(
                text: "随时问 AI（多轮滑动窗口）：先在输入框打问题、复制文字或用背面轻点截屏，再点上方按钮即可提问。",
                bg: theme.cardBackground,
                fg: theme.secondaryText
            ))
        } else {
            for turn in turns.suffix(4) {
                let prefix = turn.role == AskAiSession.roleUser ? "我：\(turn.content)" : "AI：\(turn.content)"
                let bg = turn.role == AskAiSession.roleUser ? theme.accentSoft : theme.cardBackground
                contentStack.addArrangedSubview(makeBannerCard(text: prefix, bg: bg, fg: theme.primaryText))
            }
            if askAiSession.lastAssistantReply() != nil {
                let insertBtn = makeSmallButton(title: "✅ \(strings.insertLastAnswer)", action: #selector(handleInsertLastAskAiReply))
                insertBtn.backgroundColor = theme.accent
                insertBtn.setTitleColor(.white, for: .normal)
                contentStack.addArrangedSubview(insertBtn)
            }
        }
    }

    // MARK: - Component Builders

    private func makeLiveScreenCard(snapshot: LiveScreenSnapshot, latestMessage: String) -> UIView {
        let card = UIView()
        card.backgroundColor = theme.accentSoft
        card.layer.cornerRadius = 10
        card.layer.borderWidth = 1
        card.layer.borderColor = theme.accent.withAlphaComponent(0.5).cgColor

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        let statusDot = snapshot.isHeartbeatAlive() ? "🔴 直播读屏中" : "⏸ 最近屏幕快照"
        let headerLabel = UILabel()
        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = theme.accent
        headerLabel.text = "\(statusDot) · \(strings.liveScreenAnalyzePrefix)：「\(String(latestMessage.prefix(24)))」"
        headerLabel.numberOfLines = 1
        stack.addArrangedSubview(headerLabel)

        let btnRow = UIStackView()
        btnRow.axis = .horizontal
        btnRow.spacing = 6
        let analyzeLatest = makeSmallButton(title: "⚡ 立即分析最新", action: #selector(handleAnalyzeLiveLatest))
        analyzeLatest.backgroundColor = theme.accent
        analyzeLatest.setTitleColor(.white, for: .normal)
        btnRow.addArrangedSubview(analyzeLatest)

        if snapshot.recentOtherMessages.count > 1 {
            let earlierBtn = makeSmallButton(title: "更早消息(\(snapshot.recentOtherMessages.count))", action: #selector(handleAnalyzeLiveFullTranscript))
            btnRow.addArrangedSubview(earlierBtn)
        }
        stack.addArrangedSubview(btnRow)
        return card
    }

    private func makeActionTile(icon: String, title: String, subtitle: String, highlighted: Bool, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        btn.backgroundColor = highlighted ? theme.accentSoft : theme.cardBackground
        btn.layer.cornerRadius = 10
        btn.layer.borderWidth = 1
        btn.layer.borderColor = (highlighted ? theme.accent : theme.border).cgColor
        btn.contentHorizontalAlignment = .left
        btn.contentEdgeInsets = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        btn.titleLabel?.numberOfLines = 2
        btn.addTarget(self, action: action, for: .touchUpInside)

        let attr = NSMutableAttributedString(
            string: "\(icon) \(title)\n",
            attributes: [.font: UIFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: theme.primaryText]
        )
        attr.append(NSAttributedString(
            string: subtitle,
            attributes: [.font: UIFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: theme.secondaryText]
        ))
        btn.setAttributedTitle(attr, for: .normal)
        return btn
    }

    private func makeVoiceButton(title: String, subtitle: String, primary: Bool, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        btn.backgroundColor = primary ? theme.accent : theme.surface
        btn.layer.cornerRadius = 12
        btn.layer.borderWidth = primary ? 0 : 1
        btn.layer.borderColor = theme.border.cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        btn.titleLabel?.numberOfLines = 2
        btn.titleLabel?.textAlignment = .center
        btn.addTarget(self, action: action, for: .touchUpInside)

        let titleColor: UIColor = primary ? .white : theme.primaryText
        let subColor: UIColor = primary ? UIColor.white.withAlphaComponent(0.85) : theme.secondaryText
        let attr = NSMutableAttributedString(
            string: "\(title)\n",
            attributes: [.font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: titleColor]
        )
        attr.append(NSAttributedString(
            string: subtitle,
            attributes: [.font: UIFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: subColor]
        ))
        btn.setAttributedTitle(attr, for: .normal)
        return btn
    }

    private func makeLoadingRow(status: String) -> UIView {
        let container = UIView()
        container.backgroundColor = theme.cardBackground
        container.layer.cornerRadius = 10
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

    private func makeJudgeCard(_ judge: JudgeResult) -> UIView {
        let card = UIView()
        card.backgroundColor = theme.cardBackground
        card.layer.cornerRadius = 10
        card.layer.borderWidth = 1
        card.layer.borderColor = theme.border.cgColor

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        let header = UILabel()
        header.font = .systemFont(ofSize: 12, weight: .bold)
        header.textColor = theme.riskColor(for: judge.risk)
        let cacheBadge = judge.fromCache ? " · 缓存" : ""
        header.text = "🧭 \(judge.intent) · \(judge.riskLabel) \(judge.risk)/9（\(judge.riskLevelLabel)）· \(judge.pacing)\(cacheBadge)"
        header.numberOfLines = 0
        stack.addArrangedSubview(header)

        if CrossLingualResolver.shouldDisplayOriginalGist(
            detectedOtherLanguage: judge.detectedOtherLanguage,
            originalGistInUiLang: judge.originalGistInUiLang,
            uiLanguage: config.appLanguage
        ) {
            let gistLabel = UILabel()
            gistLabel.font = .systemFont(ofSize: 12, weight: .medium)
            gistLabel.textColor = theme.accent
            gistLabel.text = "\(strings.originalGistPrefix)\(judge.originalGistInUiLang)"
            gistLabel.numberOfLines = 0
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
        riskLabel.text = "⚠️ 雷区：\(judge.riskReason)"
        riskLabel.numberOfLines = 0
        stack.addArrangedSubview(riskLabel)

        if let caution = judge.cautionBanner, !caution.isEmpty {
            let cautionLabel = UILabel()
            cautionLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
            cautionLabel.textColor = theme.cautionText
            cautionLabel.backgroundColor = theme.cautionBg
            cautionLabel.layer.cornerRadius = 6
            cautionLabel.clipsToBounds = true
            cautionLabel.text = " 🛑 \(caution) "
            cautionLabel.numberOfLines = 0
            stack.addArrangedSubview(cautionLabel)
        }

        if let noReply = judge.optionalNoReplyHint, !noReply.isEmpty {
            let hintLabel = UILabel()
            hintLabel.font = .systemFont(ofSize: 11, weight: .medium)
            hintLabel.textColor = theme.riskLow
            hintLabel.text = "💡 \(noReply)"
            stack.addArrangedSubview(hintLabel)
        }

        return card
    }

    private func makeToneSwitcherRow(activeTone: String, recommended: [String]) -> UIView {
        let scroll = UIScrollView()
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
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 28)
        ])

        let tones = activePack.tones.isEmpty ? ToneStyle.defaults() : activePack.tones
        for tone in tones {
            let isSelected = tone.name == activeTone
            let isRec = recommended.contains(tone.name)
            let btn = UIButton(type: .system)
            btn.setTitle(isRec ? "★ \(tone.name)" : tone.name, for: .normal)
            btn.titleLabel?.font = .systemFont(ofSize: 11.5, weight: isSelected ? .semibold : .regular)
            btn.layer.cornerRadius = 12
            btn.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
            btn.backgroundColor = isSelected ? theme.accent : theme.surface
            btn.setTitleColor(isSelected ? .white : theme.primaryText, for: .normal)
            btn.accessibilityLabel = tone.name
            btn.addTarget(self, action: #selector(handleToneChipTap(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }

        let moreBtn = makeSmallButton(title: "🔄 \(strings.btnRefreshBatch)", action: #selector(handleRefreshBatch))
        stack.addArrangedSubview(moreBtn)
        return scroll
    }

    private func makeCandidateCard(candidate: ReplyCandidate, index: Int, response: PipelineResponse) -> UIView {
        let card = UIView()
        card.backgroundColor = theme.cardBackground
        card.layer.cornerRadius = 10
        card.layer.borderWidth = 1
        card.layer.borderColor = theme.border.cgColor

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        // Main tappable candidate text (strictly inserts target-language text only!)
        let textBtn = UIButton(type: .system)
        textBtn.contentHorizontalAlignment = .left
        textBtn.titleLabel?.numberOfLines = 0
        textBtn.tag = index
        textBtn.addTarget(self, action: #selector(handleInsertCandidate(_:)), for: .touchUpInside)

        let titleAttr = NSMutableAttributedString(
            string: candidate.text,
            attributes: [.font: UIFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: theme.primaryText]
        )
        if !candidate.backTranslation.isEmpty {
            titleAttr.append(NSAttributedString(
                string: "\n\(strings.backTransPrefix)\(candidate.backTranslation)",
                attributes: [.font: UIFont.systemFont(ofSize: 11.5), .foregroundColor: theme.secondaryText]
            ))
        }
        textBtn.setAttributedTitle(titleAttr, for: .normal)
        stack.addArrangedSubview(textBtn)

        // Metadata + split-two + refine expand row
        let metaRow = UIStackView()
        metaRow.axis = .horizontal
        metaRow.spacing = 6
        metaRow.alignment = .center

        let badge = UILabel()
        badge.font = .systemFont(ofSize: 10.5)
        badge.textColor = theme.secondaryText
        badge.text = candidate.angle.isEmpty ? "适配 \(candidate.fitScore)%" : "\(candidate.angle) · \(candidate.fitScore)%"
        metaRow.addArrangedSubview(badge)

        if candidate.segments.count == 2 {
            let p1 = makeSmallButton(title: strings.btnSendPart1, action: #selector(handleInsertSegment1(_:)))
            p1.tag = index
            let p2 = makeSmallButton(title: strings.btnSendPart2, action: #selector(handleInsertSegment2(_:)))
            p2.tag = index
            metaRow.addArrangedSubview(p1)
            metaRow.addArrangedSubview(p2)
        }

        let refineToggle = makeSmallButton(title: strings.btnExpandRefine, action: #selector(handleToggleRefineRow(_:)))
        refineToggle.tag = index
        metaRow.addArrangedSubview(refineToggle)
        stack.addArrangedSubview(metaRow)

        if expandedRefineIndex == index && !activePack.quickRefines.isEmpty {
            let refineScroll = UIScrollView()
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
                refineStack.trailingAnchor.constraint(equalTo: refineScroll.trailingAnchor),
                refineStack.heightAnchor.constraint(equalTo: refineScroll.heightAnchor),
                refineScroll.heightAnchor.constraint(equalToConstant: 26)
            ])
            for (rIdx, refine) in activePack.quickRefines.enumerated() {
                let chip = makeSmallButton(title: refine.label, action: #selector(handleQuickRefineTap(_:)))
                chip.tag = index * 100 + rIdx
                refineStack.addArrangedSubview(chip)
            }
            stack.addArrangedSubview(refineScroll)
        }

        return card
    }

    private func makeExtractedFactsCard(_ facts: [String]) -> UIView {
        let card = UIView()
        card.backgroundColor = theme.accentSoft
        card.layer.cornerRadius = 10

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])

        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 11.5, weight: .medium)
        lbl.textColor = theme.primaryText
        lbl.numberOfLines = 0
        lbl.text = "📝 发现「\(activePersona.name)」新信息：\(facts.joined(separator: "；"))"
        stack.addArrangedSubview(lbl)

        let row = UIStackView(arrangedSubviews: [
            makeSmallButton(title: "✅ \(strings.factSaveBtn)", action: #selector(handleSaveExtractedFacts)),
            makeSmallButton(title: strings.factIgnoreBtn, action: #selector(handleIgnoreExtractedFacts))
        ])
        row.axis = .horizontal
        row.spacing = 8
        stack.addArrangedSubview(row)
        return card
    }

    private func makeScenarioPersonaPickerCard() -> UIView {
        let card = UIView()
        card.backgroundColor = theme.cardBackground
        card.layer.cornerRadius = 10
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
                let btn = makeSmallButton(title: pack.shortTitle(), action: #selector(handleSelectScenarioPack(_:)))
                btn.tag = i
                if pack.id == activePack.id {
                    btn.backgroundColor = theme.accent
                    btn.setTitleColor(.white, for: .normal)
                }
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
            let btn = makeSmallButton(title: "\(p.name) · \(p.relationshipStage)", action: #selector(handleSelectPersona(_:)))
            btn.tag = idx
            btn.contentHorizontalAlignment = .left
            if p.id == activePersona.id {
                btn.backgroundColor = theme.accentSoft
                btn.setTitleColor(theme.accent, for: .normal)
            }
            stack.addArrangedSubview(btn)
        }

        return card
    }

    private func makeBannerCard(text: String, bg: UIColor, fg: UIColor) -> UIView {
        let card = UIView()
        card.backgroundColor = bg
        card.layer.cornerRadius = 10
        let lbl = UILabel()
        lbl.font = .systemFont(ofSize: 12)
        lbl.textColor = fg
        lbl.text = text
        lbl.numberOfLines = 0
        lbl.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            lbl.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8),
            lbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            lbl.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10)
        ])
        return card
    }

    private func makeSmallButton(title: String, action: Selector) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = .systemFont(ofSize: 11.5, weight: .medium)
        btn.backgroundColor = theme.surface
        btn.setTitleColor(theme.primaryText, for: .normal)
        btn.layer.cornerRadius = 8
        btn.layer.borderWidth = 0.8
        btn.layer.borderColor = theme.border.cgColor
        btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        btn.addTarget(self, action: action, for: .touchUpInside)
        return btn
    }

    // MARK: - Actions

    @objc private func handleModeChange() {
        currentTab = modeSegment.selectedSegmentIndex == 0 ? .reply : .askAi
        isPickerVisible = false
        renderPanel()
    }

    @objc private func handleTogglePicker() {
        isPickerVisible.toggle()
        renderPanel()
    }

    @objc private func handleSelectScenarioPack(_ sender: UIButton) {
        guard sender.tag < scenarioPacks.count else { return }
        activePack = scenarioPacks[sender.tag]
        sharedStore.saveActiveScenarioPackId(activePack.id)
        isPickerVisible = false
        applyThemeAndStrings()
        renderPanel()
    }

    @objc private func handleSelectPersona(_ sender: UIButton) {
        let all = [PersonaProfile.generic] + personas
        guard sender.tag < all.count else { return }
        activePersona = all[sender.tag]
        sharedStore.saveActivePersonaId(activePersona.id)
        isPickerVisible = false
        applyThemeAndStrings()
        renderPanel()
    }

    @objc private func handleCycleLanguage() {
        config.replyLanguage = config.replyLanguage.next()
        sharedStore.saveConfig(config)
        applyThemeAndStrings()
        if case .result(let resp) = panelState, !lastContextText.isEmpty {
            runReplyPipeline(mode: resp.mode, contextText: lastContextText, preferredTone: resp.activeTone)
        }
    }

    @objc private func handleClearPanel() {
        activeTask?.cancel()
        panelState = .idle
        expandedRefineIndex = nil
        pendingExtractedFacts = []
        if currentTab == .askAi {
            askAiSession.clear()
        }
        renderPanel()
    }

    @objc private func handleReadShortcutScreenshot() {
        guard let cache = sharedStore.loadScreenshotCache(), !cache.transcript.isEmpty else {
            panelState = .error("暂未读取到快捷指令截图缓存。请先触发「轻点背面 / 快捷指令 · CueKey 分析截图」，或改用「读剪贴板」。")
            renderPanel()
            return
        }
        applyContactAutoBinding(detectedName: cache.detectedContactName)
        runReplyPipeline(mode: .screenshotReply, contextText: cache.transcript)
    }

    @objc private func handleAnalyzeLiveLatest() {
        guard let snapshot = sharedStore.loadLiveScreenSnapshot(),
              let latest = snapshot.latestOtherMessage else { return }
        applyContactAutoBinding(detectedName: snapshot.detectedContactName)
        let context = snapshot.formattedTranscript.isEmpty ? "[对方] \(latest)" : snapshot.formattedTranscript
        runReplyPipeline(mode: .screenshotReply, contextText: context)
    }

    @objc private func handleAnalyzeLiveFullTranscript() {
        guard let snapshot = sharedStore.loadLiveScreenSnapshot(),
              !snapshot.recentOtherMessages.isEmpty else { return }
        applyContactAutoBinding(detectedName: snapshot.detectedContactName)
        let merged = snapshot.recentOtherMessages.map { "[对方] \($0)" }.joined(separator: "\n")
        runReplyPipeline(mode: .screenshotReply, contextText: merged)
    }

    @objc private func handleReadClipboard() {
        let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var combined = clipboardBuffer
        if !clip.isEmpty && combined.last != clip {
            combined.append(clip)
        }
        guard !combined.isEmpty else {
            panelState = .error("剪贴板为空，请先复制对方的聊天消息。")
            renderPanel()
            return
        }
        clipboardBuffer.removeAll()
        let text = combined.joined(separator: "\n")
        runReplyPipeline(mode: .clipboardReply, contextText: text)
    }

    @objc private func handleAppendClipboard() {
        let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !clip.isEmpty else {
            panelState = .error("剪贴板为空，无法追加。")
            renderPanel()
            return
        }
        if clipboardBuffer.last != clip {
            clipboardBuffer.append(clip)
        }
        renderPanel()
    }

    @objc private func handleClearClipboardBuffer() {
        clipboardBuffer.removeAll()
        renderPanel()
    }

    @objc private func handleDraftCheck() {
        let draft = readCurrentInputText()
        guard !draft.isEmpty else {
            panelState = .error("当前输入框为空，请先输入你的草稿再点「体检/润色草稿」。")
            renderPanel()
            return
        }
        runReplyPipeline(mode: .draftCheck, contextText: draft)
    }

    @objc private func handleIcebreaker() {
        let hint = readCurrentInputText()
        runReplyPipeline(mode: .icebreaker, contextText: hint)
    }

    @objc private func handleToneChipTap(_ sender: UIButton) {
        guard let toneName = sender.accessibilityLabel, case .result(let resp) = panelState else { return }
        runReplyPipeline(mode: resp.mode, contextText: lastContextText, preferredTone: toneName)
    }

    @objc private func handleRefreshBatch() {
        guard case .result(let resp) = panelState else { return }
        let avoid = resp.candidates.map(\.text)
        runReplyPipeline(mode: resp.mode, contextText: lastContextText, preferredTone: resp.activeTone, avoidReplies: avoid)
    }

    @objc private func handleToggleRefineRow(_ sender: UIButton) {
        expandedRefineIndex = (expandedRefineIndex == sender.tag) ? nil : sender.tag
        renderPanel()
    }

    @objc private func handleQuickRefineTap(_ sender: UIButton) {
        let candIdx = sender.tag / 100
        let refineIdx = sender.tag % 100
        guard case .result(let resp) = panelState,
              candIdx < resp.candidates.count,
              refineIdx < activePack.quickRefines.count else { return }
        let baseReply = resp.candidates[candIdx].text
        let action = activePack.quickRefines[refineIdx]

        let apiKey = secretStore.readPrimaryApiKey()
        guard !apiKey.isEmpty else {
            panelState = .error(strings.noApiKeyWarning)
            renderPanel()
            return
        }

        panelState = .loading(status: "正在按「\(action.label)」微调…", stagedJudge: resp.judge)
        renderPanel()

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let refined = try await self.pipeline.executeRefine(
                    baseReply: baseReply,
                    refineInstruction: action.instruction,
                    contextText: self.lastContextText,
                    existingJudge: resp.judge,
                    persona: self.activePersona,
                    tones: self.activePack.tones,
                    activeToneName: resp.activeTone,
                    config: self.config,
                    apiKey: apiKey,
                    selfProfile: self.selfProfile,
                    scenarioPack: self.activePack,
                    splitIntoTwo: action.splitIntoTwo
                )
                await MainActor.run {
                    self.expandedRefineIndex = nil
                    self.panelState = .result(refined)
                    self.renderPanel()
                }
            } catch {
                await MainActor.run {
                    self.panelState = .error(error.localizedDescription)
                    self.renderPanel()
                }
            }
        }
    }

    @objc private func handleInsertCandidate(_ sender: UIButton) {
        guard case .result(let resp) = panelState, sender.tag < resp.candidates.count else { return }
        let candidate = resp.candidates[sender.tag]
        // Strict cross-lingual safety invariant: NEVER insert backTranslation!
        insertTextTracked(CrossLingualResolver.commitPayloadFor(candidate))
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
        guard !pendingExtractedFacts.isEmpty, !activePersona.isGeneric else { return }
        var updatedPersonas = personas
        if let idx = updatedPersonas.firstIndex(where: { $0.id == activePersona.id }) {
            let joined = pendingExtractedFacts.joined(separator: "；")
            let current = updatedPersonas[idx].preferencesAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines)
            updatedPersonas[idx].preferencesAndTaboos = current.isEmpty ? joined : "\(current)；\(joined)"
            activePersona = updatedPersonas[idx]
            personas = updatedPersonas
            sharedStore.savePersonas(updatedPersonas)
        }
        pendingExtractedFacts = []
        renderPanel()
    }

    @objc private func handleIgnoreExtractedFacts() {
        pendingExtractedFacts = []
        renderPanel()
    }

    // MARK: - Voice Relay Handoff

    @objc private func handleVoiceDirect() {
        openContainingAppURL("cuekey://voice?mode=direct")
    }

    @objc private func handleVoicePolish() {
        openContainingAppURL("cuekey://voice?mode=polish")
    }

    @objc private func handleOpenSettings() {
        openContainingAppURL("cuekey://settings")
    }

    private func consumePendingVoiceRelayIfAvailable() {
        guard let payload = sharedStore.loadVoiceRelayPayload(), payload.isFresh() else { return }
        sharedStore.markVoiceRelayConsumed(id: payload.id)
        switch payload.mode {
        case .direct:
            if !payload.rawTranscript.isEmpty {
                insertTextTracked(payload.rawTranscript)
            }
        case .polish:
            if !payload.candidates.isEmpty {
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
                    contextSummary: "语音润色：\(payload.rawTranscript)",
                    judge: judge,
                    activeTone: activePack.tones.first?.name ?? "自然接话",
                    candidates: payload.candidates,
                    scenarioPackId: activePack.id
                )
                lastContextText = payload.rawTranscript
                panelState = .result(resp)
            } else if !payload.rawTranscript.isEmpty {
                insertTextTracked(payload.rawTranscript)
            }
        }
    }

    // MARK: - Ask AI Actions

    @objc private func handleAskFromInput() {
        let q = readCurrentInputText()
        guard !q.isEmpty else {
            panelState = .error("输入框为空，请先输入要问 AI 的问题。")
            renderPanel()
            return
        }
        runAskAiTurn(question: q, sourceTag: "输入框")
    }

    @objc private func handleAskFromClipboard() {
        let q = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !q.isEmpty else {
            panelState = .error("剪贴板为空，请先复制内容再问 AI。")
            renderPanel()
            return
        }
        runAskAiTurn(question: q, sourceTag: "剪贴板")
    }

    @objc private func handleAskFromScreenshot() {
        guard let cache = sharedStore.loadScreenshotCache(), !cache.transcript.isEmpty else {
            panelState = .error("暂未找到最新快捷指令截图，请先触发背面轻点截屏。")
            renderPanel()
            return
        }
        runAskAiTurn(question: "请分析以下截图内容并给出清晰结论：\n\(cache.transcript)", sourceTag: "截图")
    }

    @objc private func handleInsertLastAskAiReply() {
        guard let reply = askAiSession.lastAssistantReply() else { return }
        insertTextTracked(reply)
    }

    private func runAskAiTurn(question: String, sourceTag: String) {
        let apiKey = secretStore.readPrimaryApiKey()
        guard !apiKey.isEmpty else {
            panelState = .error(strings.noApiKeyWarning)
            renderPanel()
            return
        }
        askAiSession.addUserTurn(question, sourceTag: sourceTag)
        panelState = .loading(status: "AI 思考中…", stagedJudge: nil)
        renderPanel()

        let messages = askAiSession.buildRequestMessages(selfProfile: selfProfile, replyLanguage: config.replyLanguage)
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let answer = try await self.apiClient.chatCompletionMessages(
                    config: self.config,
                    apiKey: apiKey,
                    messages: messages,
                    temperature: 0.4,
                    maxTokens: 700
                )
                self.askAiSession.addAssistantTurn(answer)
                await MainActor.run {
                    self.panelState = .idle
                    self.renderPanel()
                }
            } catch {
                await MainActor.run {
                    self.panelState = .error(error.localizedDescription)
                    self.renderPanel()
                }
            }
        }
    }

    // MARK: - Bottom Bar Actions

    @objc private func handleUndo() {
        guard let count = undoInsertedLengths.popLast(), count > 0 else { return }
        for _ in 0..<count {
            textDocumentProxy.deleteBackward()
        }
    }

    @objc private func handleBackspace() {
        textDocumentProxy.deleteBackward()
    }

    @objc private func handleClearInput() {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        for _ in 0..<before.count {
            textDocumentProxy.deleteBackward()
        }
    }

    @objc private func handleNextKeyboardTap() {
        advanceToNextInputMode()
    }

    // MARK: - Core Pipeline Execution

    private func runReplyPipeline(
        mode: AssistMode,
        contextText: String,
        preferredTone: String? = nil,
        avoidReplies: [String] = []
    ) {
        let apiKey = secretStore.readPrimaryApiKey()
        guard !apiKey.isEmpty else {
            panelState = .error(strings.noApiKeyWarning)
            renderPanel()
            return
        }
        let jevApiKey = secretStore.readJevApiKey()
        lastContextText = contextText
        expandedRefineIndex = nil
        panelState = .loading(status: strings.loadingJudging, stagedJudge: nil)
        renderPanel()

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
                        guard let self else { return }
                        await MainActor.run {
                            self.panelState = .loading(status: self.strings.loadingDrafting, stagedJudge: stagedJudge)
                            self.renderPanel()
                        }
                    }
                )
                await MainActor.run {
                    self.pendingExtractedFacts = response.judge.extractedFacts
                    self.panelState = .result(response)
                    self.renderPanel()
                }
            } catch {
                await MainActor.run {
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
        if resolution.action == .switchToMatched || resolution.action == .unbindToGeneric {
            activePersona = resolution.targetPersona
            sharedStore.saveActivePersonaId(activePersona.id)
            if !activePersona.scenarioId.isEmpty,
               let matchedPack = scenarioPacks.first(where: { $0.id == activePersona.scenarioId }) {
                activePack = matchedPack
                sharedStore.saveActiveScenarioPackId(matchedPack.id)
            }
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
        // Fallback via extensionContext if responder walk did not find UIApplication
        extensionContext?.open(url, completionHandler: nil)
    }
}
