import SwiftUI
import ReplayKit
import UIKit
import CueKeyCore

struct HomeTabView: View {
    @EnvironmentObject private var appState: AppStateStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var sandboxInput: String = ""
    @State private var copiedHint: String?
    @State private var shortcutShareItem: ShortcutShareItem?
    @State private var shortcutImportError: String?
    @State private var showAllBroadcastExtensions: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: CueKeyMetrics.appSectionSpacing) {
                    heroHeader
                    ipcDiagnosticStrip
                    backgroundVoiceCard
                    keyboardStatusCard
                    shortcutsGuideCard
                    liveBroadcastCard
                    sandboxCard
                }
                .padding()
            }
            .navigationTitle(appState.strings.appName)
            .onAppear {
                appState.refreshDiagnostics()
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

    private var ipcDiagnosticStrip: some View {
        let store = appState.sharedStore
        let diag = store.loadIpcDiagnostics()
        let groupText = store.isAppGroupAvailable ? "正常" : "降级"

        let shotText: String = {
            if let cache = appState.latestScreenshotCache {
                let age = max(0, Int(Date().timeIntervalSince1970 - Double(cache.capturedAtEpochMs) / 1000.0))
                return "\(age)秒前(\(cache.totalCharCount)字)"
            }
            return diag.lastShortcutRunEpochMs > 0 ? diag.lastShortcutStatus : "无"
        }()

        let liveText: String = {
            if let snap = appState.liveScreenSnapshot, snap.isHeartbeatAlive() {
                return "监听中(\(snap.recentOtherMessages.count)条)"
            }
            return diag.lastLiveStatus.isEmpty ? "未开启" : diag.lastLiveStatus
        }()

        let voiceText: String = {
            if appState.backgroundVoiceBridge.isChannelActive {
                if let err = diag.lastVoiceError, !err.isEmpty {
                    return "就绪(上次:\(String(err.prefix(12))))"
                }
                return "就绪"
            }
            return diag.lastVoiceError.map { "未激活(\(String($0.prefix(12))))" } ?? "未激活"
        }()

        return HStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Text("App Group: \(groupText) · 捷径: \(shotText) · 直播: \(liveText) · 语音: \(voiceText)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                appState.refreshDiagnostics()
            } label: {
                Image(systemName: CueKeySymbols.refresh)
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private var heroHeader: some View {
        HStack(spacing: 12) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.system(size: 30))
                .foregroundStyle(.tint)
                .frame(width: 48, height: 48)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(appState.strings.appName)
                    .font(.headline)
                Text(appState.strings.appTagline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("cuekey_home_hero")
    }

    private var keyboardStatusCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                statusRow(
                    title: "已添加 CueKey 系统键盘",
                    ok: appState.isKeyboardEnabled,
                    hint: "系统设置 → 通用 → 键盘 → 键盘 → 添加新键盘"
                )
                statusRow(
                    title: "已开启「允许完全访问」",
                    ok: appState.keyboardHasFullAccess,
                    hint: "打开一次 CueKey 键盘后自动同步状态"
                )
                statusRow(
                    title: "已配置模型 API Key（Keychain 加密）",
                    ok: !appState.primaryApiKey.isEmpty,
                    hint: "前往「模型与语音」Tab 配置硅基流动或 OpenAI 兼容密钥"
                )

                HStack {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label(appState.strings.openIosSettings, systemImage: "gear")
                    }
                    .buttonStyle(.borderedProminent)

                    Button("刷新自检") {
                        appState.refreshDiagnostics()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("cuekey_home_refresh")
                }
                .padding(.top, 4)
            }
        } label: {
            Label(appState.strings.homeKeyboardStatusTitle, systemImage: "checkmark.shield")
                .font(.subheadline.bold())
        }
    }

    private var shortcutsGuideCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("通过原生「快捷指令 + 轻点背面 / 操作按钮」，可在微信/WhatsApp 内静默截屏并离线 OCR，绝不污染系统相册：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    importBundledShortcut()
                } label: {
                    Label("一键导入快捷指令（已预连截屏 · 静默运行）", systemImage: "square.and.arrow.down.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Text("1. 若曾导入旧版「CueKey 静默读屏」，请先在「快捷指令」App 长按删除旧版，再点上方按钮重新导入（选「快捷指令」→「添加快捷指令」）。\n2. 首次导入后请先在「快捷指令」App 内点一次该卡片并选「始终允许」，再去「系统设置 → 辅助功能 → 触控 → 轻点背面」绑定「CueKey 静默读屏」。")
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("最近缓存：\(cache.detectedContactName ?? "未识别昵称") · \(cache.totalCharCount) 字（\(cache.isFresh() ? "\(ageSec)秒前 · 新鲜可用" : "已过期")）")
                            .font(.caption.bold())
                            .foregroundStyle(cache.isFresh() ? .green : .secondary)
                        Text(cache.transcript.prefix(100))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } else if shortcutDiag.lastShortcutRunEpochMs > 0 {
                    Divider()
                    Text("最近执行状态：\(shortcutDiag.lastShortcutStatus)")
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
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
                Text("开启后每 2 秒在本地离线 OCR 抽帧（640px 灰度，严格双侧气泡会话门控，扩展内零网络请求），键盘待机区会直接亮出「读屏幕分析：最新对方消息」。")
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
                            Text("支持记住最近 6 条去重对方消息，方便回溯回复")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }

                Toggle(isOn: $showAllBroadcastExtensions) {
                    Text("显示系统全部直播列表（首次安装若点击空白可开启此项，或在控制中心长按「屏幕录制」选 CueKey 直播读屏激活一次）")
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
                Text("先复制一条示例消息，再点击下方输入框切换至 CueKey 键盘即可现场体验研判与上屏：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("复制示例 · 约会") {
                        UIPasteboard.general.string = "[时间: 昨天 23:40]\n[对方] 这周想去看新开的展，但怕人太多"
                        copiedHint = "已复制约会示例消息"
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)

                    Button("复制示例 · 英文") {
                        UIPasteboard.general.string = "[对方] Hey, wanna grab coffee Thursday evening?"
                        copiedHint = "已复制英文跨语言示例"
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)

                    Button("填入直白草稿") {
                        sandboxInput = "你明天到底几点有空啊，怎么一直不回我消息"
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                    .accessibilityIdentifier("cuekey_sandbox_fill_draft")
                }

                if let copiedHint {
                    Text(copiedHint)
                        .font(.caption2)
                        .foregroundStyle(.green)
                }

                TextField("沙盒输入框：点击这里切出 CueKey 键盘测试…", text: $sandboxInput, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("cuekey_sandbox_input")
            }
        } label: {
            Label(appState.strings.homeSandboxTitle, systemImage: "text.bubble")
                .font(.subheadline.bold())
        }
    }

    private func statusRow(title: String, ok: Bool, hint: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if !ok {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
                        Text("免跳转按住说话已就绪 · 请点左上角返回微信")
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

                    Text("日常待机与快捷指令 100% 不碰麦克风；语音录完即刻销毁音频引擎并释放麦克风，顶部绝不常驻橙色条。如需微信内按住说话免跳转，可在「模型与语音」开启。")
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
                    Text("默认支持微信内「按住说话 · 松开即停 · 上滑取消」免跳转闭环：App 启动绝不摸麦，激活后空闲 \(timeoutLabel) 或收起键盘 10 秒自动彻底释放麦克风。")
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
