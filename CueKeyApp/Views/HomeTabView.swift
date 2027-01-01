import SwiftUI
import ReplayKit
import UIKit
import CueKeyCore

struct HomeTabView: View {
    @EnvironmentObject private var appState: AppStateStore
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isSandboxFocused: Bool
    @State private var sandboxInput: String = ""
    @State private var copiedHint: String?
    @State private var shortcutShareItem: ShortcutShareItem?
    @State private var shortcutImportError: String?
    @State private var showAllBroadcastExtensions: Bool = false
    @State private var showDemoPreview: Bool = false
    @State private var demoSelectedTone: Int = 0
    @State private var revealRecentCacheTranscript: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: CueKeyMetrics.appSectionSpacing) {
                    keyboardStatusCard
                    sandboxCard
                    shortcutsGuideCard
                    backgroundVoiceCard
                    liveBroadcastCard
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(appState.strings.appName)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if isSandboxFocused {
                        Spacer()
                        Button(CueKeyFormatter.keyboardDoneTitle(for: appState.config.appLanguage)) {
                            isSandboxFocused = false
                            CueKeyKeyboardDismisser.dismiss()
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("cuekey_home_keyboard_done_btn")
                    }
                }
            }
            .onAppear {
                appState.refreshDiagnostics()
            }
            .onDisappear {
                isSandboxFocused = false
                CueKeyKeyboardDismisser.dismiss()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    appState.refreshDiagnostics()
                }
            }
            .sheet(item: $shortcutShareItem) { item in
                ShortcutActivitySheet(fileURL: item.url)
                    .ignoresSafeArea()
            }
        }
    }

    private var backgroundVoiceCard: some View {
        BackgroundVoiceStatusCard(
            bridge: appState.backgroundVoiceBridge,
            keepAliveEnabled: appState.config.enableBackgroundVoiceKeepAlive,
            idleTimeoutSeconds: appState.config.normalizedVoiceIdleTimeoutSeconds(),
            onOpenVoiceSettings: { appState.selectedTab = 2 },
            onStartSingleShotVoice: { appState.activeVoiceRelayMode = .polish }
        )
    }

    private var completedOnboardingSteps: Int {
        (appState.isKeyboardEnabled ? 1 : 0)
            + (appState.keyboardHasFullAccess ? 1 : 0)
            + (!appState.primaryApiKey.isEmpty ? 1 : 0)
    }

    private var keyboardStatusCard: some View {
        let readyCount = completedOnboardingSteps
        return GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(readyCount == 3 ? "全部就绪 · 可直接在聊天 App 切出 CueKey" : "3 步完成 2 分钟配置（已完成 \(readyCount)/3）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(readyCount == 3 ? .green : .secondary)
                    Spacer()
                    ProgressView(value: Double(readyCount), total: 3.0)
                        .frame(width: 68)
                        .tint(readyCount == 3 ? .green : .accentColor)
                }

                interactiveStatusRow(
                    doneTitle: "已添加 CueKey 系统键盘",
                    pendingTitle: "添加 CueKey 系统键盘",
                    ok: appState.isKeyboardEnabled,
                    hint: "系统设置 → 通用 → 键盘 → 键盘 → 添加新键盘",
                    actionLabel: "去设置"
                ) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }

                interactiveStatusRow(
                    doneTitle: "已开启「允许完全访问」",
                    pendingTitle: "开启「允许完全访问」",
                    ok: appState.keyboardHasFullAccess,
                    hint: "切出一次 CueKey 键盘后状态自动同步",
                    actionLabel: "去开启"
                ) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }

                interactiveStatusRow(
                    doneTitle: "已配置模型 API Key（Keychain 加密）",
                    pendingTitle: "配置模型 API Key",
                    ok: !appState.primaryApiKey.isEmpty,
                    hint: "支持硅基流动或 OpenAI 兼容接口，密钥仅存本机 Keychain",
                    actionLabel: "去配置"
                ) {
                    appState.selectedTab = 2
                }

                HStack(spacing: 8) {
                    if readyCount < 3 {
                        Button {
                            if !appState.isKeyboardEnabled || !appState.keyboardHasFullAccess {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } else {
                                appState.selectedTab = 2
                            }
                        } label: {
                            Label(
                                (!appState.isKeyboardEnabled || !appState.keyboardHasFullAccess) ? appState.strings.openIosSettings : "前往配置 API Key",
                                systemImage: (!appState.isKeyboardEnabled || !appState.keyboardHasFullAccess) ? "gear" : "key.fill"
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button("刷新自检") {
                        appState.refreshDiagnostics()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("cuekey_home_refresh")
                }
                .padding(.top, 2)
            }
        } label: {
            Label(appState.strings.homeKeyboardStatusTitle, systemImage: readyCount == 3 ? "checkmark.seal.fill" : "checkmark.shield")
                .font(.subheadline.bold())
        }
        .accessibilityIdentifier("cuekey_home_hero")
    }

    private var shortcutsGuideCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("通过原生「快捷指令 + 轻点背面 / 操作按钮」，在任意聊天 App 内静默截屏并端侧离线 OCR，绝不写入系统相册：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    importBundledShortcut()
                } label: {
                    Label("一键导入快捷指令（已预连截屏 · 静默运行）", systemImage: "square.and.arrow.down.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Text("首次导入后请在「快捷指令」App 内先点一次卡片选「始终允许」，再到「系统设置 → 辅助功能 → 触控 → 轻点背面」绑定「CueKey 静默读屏」。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if let shortcutImportError {
                    Text(shortcutImportError)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }

                DisclosureGroup("手动创建步骤（备用）") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("1. 打开系统「快捷指令」App → 右上角 + 新建")
                        Text("2. 添加动作「截屏」(Take Screenshot)")
                        Text("3. 添加动作「CueKey 分析截图」（自动衔接上一步截屏且静默运行）")
                        Text("4. 先点一次运行并选「始终允许」，再去轻点背面绑定该指令")
                    }
                    .font(.caption)
                    .padding(.top, 4)
                }
                .font(.caption)

                let shortcutDiag = appState.sharedStore.loadIpcDiagnostics()
                if let cache = appState.latestScreenshotCache {
                    let ageSec = max(0, Int(Date().timeIntervalSince1970 - Double(cache.capturedAtEpochMs) / 1000.0))
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("捷径: \(ageSec)秒前(\(cache.totalCharCount)字) · \(cache.detectedContactName ?? "聊天截图")")
                                .font(.caption.bold())
                                .foregroundStyle(cache.isFresh(maxAgeSeconds: ScreenshotCacheGuard.activeMaxAgeSeconds) ? .green : .secondary)
                            Spacer()
                            Button(revealRecentCacheTranscript ? "隐藏内容" : "查看摘要") {
                                revealRecentCacheTranscript.toggle()
                            }
                            .font(.caption2)
                            .buttonStyle(.borderless)
                        }
                        if revealRecentCacheTranscript {
                            Text(cache.transcript.prefix(120))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text("内容已隐私脱敏保护，仅在键盘研判时读取")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else if shortcutDiag.lastShortcutRunEpochMs > 0 {
                    Divider()
                    Text("捷径: \(shortcutDiag.lastShortcutStatus)")
                        .font(.caption2)
                        .foregroundStyle(shortcutDiag.lastShortcutStatus.hasPrefix("失败") ? .orange : .secondary)
                }
            }
        } label: {
            Label(appState.strings.homeShortcutsGuideTitle, systemImage: "hand.tap")
                .font(.subheadline.bold())
        }
    }

    private func importBundledShortcut() {
        shortcutImportError = nil
        isSandboxFocused = false
        CueKeyKeyboardDismisser.dismiss()
        guard let bundledURL = Bundle.main.url(forResource: "CueKeyAnalyzeScreenshot", withExtension: "shortcut") else {
            shortcutImportError = "未找到内置快捷指令文件，请展开下方手动步骤创建。"
            return
        }
        let targetURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CueKey 静默读屏.shortcut")
        do {
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.copyItem(at: bundledURL, to: targetURL)
            shortcutShareItem = ShortcutShareItem(url: targetURL)
        } catch {
            shortcutShareItem = ShortcutShareItem(url: bundledURL)
        }
    }

    private var liveBroadcastCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("本地离线识别当前聊天画面，原始截图绝不上传云端。开启后在聊天界面切出 CueKey，待机区会直接浮现最新对方消息一键分析。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    BroadcastPickerControllerRepresentable(
                        preferredExtension: showAllBroadcastExtensions
                            ? nil
                            : CueKeyConstants.broadcastExtensionBundleId()
                    )
                    .frame(width: 60, height: 60)

                    VStack(alignment: .leading, spacing: 4) {
                        let alive = appState.liveScreenSnapshot?.isHeartbeatAlive() == true
                        Label(
                            alive ? "直播读屏运行中" : "点击左侧圆标开启 / 停止直播读屏",
                            systemImage: alive ? "record.circle.fill" : "record.circle"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(alive ? .red : .primary)
                        if let latest = appState.liveScreenSnapshot?.latestOtherMessage {
                            Text("最新对方消息：「\(latest)」")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text("自动记忆最近 6 条去重对方消息，方便回溯回复")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }

                Toggle(isOn: $showAllBroadcastExtensions) {
                    Text("显示系统全部直播列表（首次安装若点击空白可开启此项）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .tint(.accentColor)
            }
        } label: {
            Label(appState.strings.homeLiveBroadcastTitle, systemImage: "record.circle")
                .font(.subheadline.bold())
        }
    }

    private var sandboxCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("无需先切出 App，点下方按钮即可在本地沙盒体验分寸研判与键盘上屏：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Button {
                        UIPasteboard.general.string = "[时间: 昨天 23:40]\n[对方] 这周想去看新开的展，但怕人太多"
                        copiedHint = "已复制约会示例，切出 CueKey 点「读剪贴板」即可体验"
                    } label: {
                        Text("约会示例")
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)

                    Button {
                        UIPasteboard.general.string = "[对方] Hey, wanna grab coffee Thursday evening?"
                        copiedHint = "已复制英文示例，支持自动跨语言回复与中文回译"
                    } label: {
                        Text("英文示例")
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)

                    Button {
                        sandboxInput = "你明天到底几点有空啊，怎么一直不回我消息"
                    } label: {
                        Text("填入直白草稿")
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                    .accessibilityIdentifier("cuekey_sandbox_fill_draft")
                }

                // Zero-Key 10-Second Interactive Demo Preview
                DisclosureGroup("免密钥 · 10 秒预览真实研判效果", isExpanded: $showDemoPreview) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("对方：「这周想去看新开的展，但怕人太多」")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.green)
                                .frame(width: 3, height: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("约见试探 · 2/9 低风险 · 轻快接球")
                                    .font(.caption.weight(.semibold))
                                Text("潜台词：在抛兴趣钩子，想看你愿不愿意顺势约")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))

                        Picker("风格", selection: $demoSelectedTone) {
                            Text("自然松弛").tag(0)
                            Text("幽默化解").tag(1)
                            Text("推进邀约").tag(2)
                        }
                        .pickerStyle(.segmented)

                        let demoReplies = [
                            "工作日傍晚人会少一点，你想看哪个展",
                            "挑个工作日下班顺路去逛逛，基本不用排队",
                            "你要是这周想去可以叫我，正好避开周末人流"
                        ]
                        Button {
                            sandboxInput = demoReplies[demoSelectedTone]
                            copiedHint = "已将模拟候选填入下方沙盒输入框"
                        } label: {
                            HStack {
                                Text(demoReplies[demoSelectedTone])
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Text("点此上屏")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tint)
                            }
                            .padding(8)
                            .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.medium))

                if let copiedHint {
                    Text(copiedHint)
                        .font(.caption2)
                        .foregroundStyle(.green)
                }

                TextField("沙盒输入框：点击这里切出 CueKey 键盘测试…", text: $sandboxInput, axis: .vertical)
                    .focused($isSandboxFocused)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("cuekey_sandbox_input")
            }
        } label: {
            Label(appState.strings.homeSandboxTitle, systemImage: "text.bubble")
                .font(.subheadline.bold())
        }
    }

    private func interactiveStatusRow(
        doneTitle: String,
        pendingTitle: String,
        ok: Bool,
        hint: String,
        actionLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(ok ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ok ? doneTitle : pendingTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if !ok {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if !ok {
                    HStack(spacing: 2) {
                        Text(actionLabel)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(ok)
    }
}

private struct BackgroundVoiceStatusCard: View {
    @ObservedObject var bridge: BackgroundVoiceBridge
    let keepAliveEnabled: Bool
    let idleTimeoutSeconds: Int
    let onOpenVoiceSettings: () -> Void
    let onStartSingleShotVoice: () -> Void

    private var timeoutLabel: String {
        idleTimeoutSeconds >= 180 ? "3 分钟" : "\(idleTimeoutSeconds) 秒"
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if bridge.isChannelActive {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("免跳转按住说话已就绪 · 请点左上角返回聊天 App")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }

                    Text("剩余约 \(max(1, bridge.idleRemainingSeconds)) 秒（最长 \(timeoutLabel)，或收起键盘 10 秒自动关麦灭橙点），也可点下方按钮或键盘内「关麦」立即释放。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !bridge.statusBannerMessage.isEmpty {
                        Text("当前状态：\(bridge.statusBannerMessage)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Button(role: .destructive) {
                        bridge.deactivateChannel(reason: "已手动立即释放麦克风")
                    } label: {
                        Label("立即释放麦克风", systemImage: CueKeySymbols.micSlash)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else if !keepAliveEnabled {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                        Text("单次录音零占麦模式")
                            .font(.subheadline.weight(.semibold))
                    }

                    Text("日常待机与快捷指令 100% 不碰麦克风；语音录完即刻销毁音频引擎并释放麦克风，顶部绝不常驻橙色条。如需在聊天 App 内按住说话免跳转，可在「模型与语音」开启。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !bridge.statusBannerMessage.isEmpty {
                        Text(bridge.statusBannerMessage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        Button {
                            onStartSingleShotVoice()
                        } label: {
                            Label("单次语音润色", systemImage: CueKeySymbols.mic)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            onOpenVoiceSettings()
                        } label: {
                            Label("语音设置", systemImage: CueKeySymbols.settings)
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Text("默认支持聊天 App 内「按住说话 · 松开即停 · 上滑取消」免跳转闭环：App 启动绝不摸麦，激活后空闲 \(timeoutLabel) 或收起键盘 10 秒自动彻底释放麦克风。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if !bridge.statusBannerMessage.isEmpty {
                        Text(bridge.statusBannerMessage)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    HStack(spacing: 8) {
                        Button {
                            bridge.activateChannel(preferredMode: .polish)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: CueKeySymbols.mic)
                                Text("激活语音通道")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(role: .destructive) {
                            bridge.deactivateChannel(reason: "已手动立即释放麦克风")
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: CueKeySymbols.micSlash)
                                Text("立即关麦")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        } label: {
            Label("按住说话与麦克风释放", systemImage: CueKeySymbols.waveform)
                .font(.subheadline.bold())
        }
    }
}

private struct ShortcutShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShortcutActivitySheet: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Hosts `RPSystemBroadcastPickerView` inside a dedicated UIKit `UIViewController` so ReplayKit's
/// system broadcast modal presents cleanly from its own UIKit view controller rather than colliding
/// with SwiftUI's hosting controller / sheet hierarchy, while keeping an explicit 60x60 frame.
private final class BroadcastPickerHostViewController: UIViewController {
    let pickerView: RPSystemBroadcastPickerView

    init(preferredExtension: String?) {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        picker.backgroundColor = .clear
        self.pickerView = picker
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.tintColor.withAlphaComponent(0.14)
        view.layer.cornerRadius = 30
        view.clipsToBounds = true

        pickerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pickerView)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        view.layer.cornerRadius = min(bounds.width, bounds.height) / 2
        pickerView.frame = bounds
        for subview in pickerView.subviews {
            subview.frame = pickerView.bounds
        }
    }

    func updatePreferredExtension(_ newExtension: String?) {
        if pickerView.preferredExtension != newExtension {
            pickerView.preferredExtension = newExtension
        }
    }
}

private struct BroadcastPickerControllerRepresentable: UIViewControllerRepresentable {
    let preferredExtension: String?

    func makeUIViewController(context: Context) -> BroadcastPickerHostViewController {
        BroadcastPickerHostViewController(preferredExtension: preferredExtension)
    }

    func updateUIViewController(_ uiViewController: BroadcastPickerHostViewController, context: Context) {
        uiViewController.updatePreferredExtension(preferredExtension)
    }
}
