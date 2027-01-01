import SwiftUI
import UniformTypeIdentifiers
import UIKit
import CueKeyCore

struct AppearanceSystemTabView: View {
    @EnvironmentObject private var appState: AppStateStore

    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var backupDocument = CueKeyBackupDocument(json: "")
    @State private var statusAlert: String?
    @State private var showDiagnostics = false

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                languageSection
                keyboardHeightSection
                backupSection
                diagnosticsSection
                aboutAndSupportSection
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(appState.strings.tabSystem)
            .fileExporter(
                isPresented: $showingExporter,
                document: backupDocument,
                contentType: .json,
                defaultFilename: "cuekey-backup.json"
            ) { result in
                switch result {
                case .success:
                    statusAlert = "已导出 cuekey-backup.json（已严格剥离所有 API Key，可直接与 Android 版互导）。"
                case .failure(let err):
                    statusAlert = "导出失败：\(err.localizedDescription)"
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json]
            ) { result in
                switch result {
                case .success(let url):
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let raw = String(data: data, encoding: .utf8) {
                        handleImportResult(appState.importBackupJson(raw))
                    } else {
                        statusAlert = "无法读取所选 JSON 文件。"
                    }
                case .failure(let err):
                    statusAlert = "导入取消或失败：\(err.localizedDescription)"
                }
            }
            .alert("系统提示", isPresented: Binding(
                get: { statusAlert != nil },
                set: { if !$0 { statusAlert = nil } }
            )) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(statusAlert ?? "")
            }
        }
    }

    private var appearanceSection: some View {
        Section("外观与昼夜模式") {
            Picker("主题模式", selection: $appState.config.themeMode) {
                Text("跟随系统").tag(ThemeMode.system)
                Text("浅色").tag(ThemeMode.light)
                Text("深色").tag(ThemeMode.dark)
            }
            .pickerStyle(.segmented)
            .onChange(of: appState.config.themeMode) { _, _ in appState.saveConfig() }
            .accessibilityIdentifier("cuekey_theme_mode_picker")

            Picker("配色风格", selection: $appState.config.colorPalette) {
                Text("灵动青蓝").tag(ColorPalette.dynamic)
                Text("静谧岩蓝").tag(ColorPalette.slateBlue)
                Text("暖纸书香").tag(ColorPalette.warmPaper)
            }
            .onChange(of: appState.config.colorPalette) { _, _ in appState.saveConfig() }
        }
    }

    private var languageSection: some View {
        Section {
            Picker("界面与母语研判语言", selection: $appState.config.appLanguage) {
                ForEach(AppLanguage.allCases, id: \.self) { lang in
                    Text(lang.nativeDisplayName).tag(lang)
                }
            }
            .onChange(of: appState.config.appLanguage) { _, _ in appState.saveConfig() }

            Picker("默认回复目标语言", selection: $appState.config.replyLanguage) {
                ForEach(ReplyLanguage.allCases, id: \.self) { lang in
                    Text(lang.label).tag(lang)
                }
            }
            .onChange(of: appState.config.replyLanguage) { _, _ in appState.saveConfig() }
        } header: {
            Text("三语独立切换（无需改 iOS 系统语言）")
        } footer: {
            Text("切换后主 App 与 CueKey 键盘界面、研判潜台词及跨语言母语回译将实时同步。")
        }
    }

    private var keyboardHeightSection: some View {
        Section("键盘高度（\(appState.config.normalizedKeyboardHeightPercent())%）") {
            Slider(
                value: Binding(
                    get: { Double(appState.config.normalizedKeyboardHeightPercent()) },
                    set: {
                        appState.config.keyboardHeightPercent = Int($0.rounded())
                        appState.saveConfig()
                    }
                ),
                in: Double(AiConfig.minKeyboardHeightPercent)...Double(AiConfig.maxKeyboardHeightPercent),
                step: 1
            )
            HStack {
                Button("紧凑 38%") {
                    appState.config.keyboardHeightPercent = AiConfig.compactKeyboardHeightPercent
                    appState.saveConfig()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("标准 46%") {
                    appState.config.keyboardHeightPercent = AiConfig.defaultKeyboardHeightPercent
                    appState.saveConfig()
                }
                .buttonStyle(.bordered)
                Spacer()
                Button("舒展 56%") {
                    appState.config.keyboardHeightPercent = AiConfig.spaciousKeyboardHeightPercent
                    appState.saveConfig()
                }
                .buttonStyle(.bordered)
            }
            .font(.caption)
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                backupDocument = CueKeyBackupDocument(json: appState.exportBackupJson())
                showingExporter = true
            } label: {
                Label("导出 cuekey-backup.json 文件", systemImage: "square.and.arrow.up")
            }

            Button {
                showingImporter = true
            } label: {
                Label("从文件导入 cuekey-backup.json", systemImage: "square.and.arrow.down")
            }

            Button {
                UIPasteboard.general.string = appState.exportBackupJson()
                statusAlert = "已将无密钥备份 JSON 复制到剪贴板。"
            } label: {
                Label("复制备份 JSON 到剪贴板", systemImage: "doc.on.doc")
            }

            Button {
                let raw = UIPasteboard.general.string ?? ""
                handleImportResult(appState.importBackupJson(raw))
            } label: {
                Label("从剪贴板导入备份 JSON", systemImage: "doc.on.clipboard")
            }
        } header: {
            Text("配置备份与跨设备迁移")
        } footer: {
            Text("导出的 JSON 严格剥离所有 API Key，支持跨设备无缝迁移我的档案、对象档案与场景能力包。")
        }
    }

    private var diagnosticsSection: some View {
        let store = appState.sharedStore
        let diag = store.loadIpcDiagnostics()
        let groupText = store.isAppGroupAvailable ? "正常" : "降级（请检查签名）"
        let shotText: String = {
            if let cache = appState.latestScreenshotCache {
                let age = max(0, Int(Date().timeIntervalSince1970 - Double(cache.capturedAtEpochMs) / 1000.0))
                return "\(age)秒前（\(cache.totalCharCount)字）"
            }
            return diag.lastShortcutRunEpochMs > 0 ? diag.lastShortcutStatus : "暂无记录"
        }()
        let liveText: String = {
            if let snap = appState.liveScreenSnapshot, snap.isHeartbeatAlive() {
                return "监听中（已捕获 \(snap.recentOtherMessages.count) 条）"
            }
            return diag.lastLiveStatus.isEmpty ? "未开启" : diag.lastLiveStatus
        }()
        let voiceText = appState.backgroundVoiceBridge.isChannelActive ? "免跳转通道就绪" : "待机（未占麦）"

        return Section {
            DisclosureGroup("系统运行状态与 IPC 诊断", isExpanded: $showDiagnostics) {
                LabeledContent("共享存储 (App Group)", value: groupText)
                LabeledContent("最近捷径读屏", value: shotText)
                LabeledContent("直播读屏状态", value: liveText)
                LabeledContent("语音通道状态", value: voiceText)
                Button {
                    appState.refreshDiagnostics()
                } label: {
                    Label("刷新诊断状态", systemImage: CueKeySymbols.refresh)
                }
            }
        } header: {
            Text("诊断与排障")
        }
    }

    private var aboutAndSupportSection: some View {
        Section("隐私边界、开源致谢与反馈支持") {
            VStack(alignment: .leading, spacing: 6) {
                Text("• 零第三方 App 注入：仅通过 iOS 官方键盘扩展、Shortcuts AppIntent 与可选 ReplayKit 协作。")
                Text("• 绝不上传相册：快捷指令截图与 ReplayKit 抽帧均在端侧 Apple Vision 离线识别，原始画面不落盘相册。")
                Text("• 密钥隔离：所有 API Key 仅存在本机 iOS Keychain，开源代码零内置密钥。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Link(destination: URL(string: "https://github.com/shaojiaqi/CueKey-iOS")!) {
                Label("GitHub 开源仓库 & 问题反馈（shaojiaqi/CueKey-iOS）", systemImage: "chevron.left.forwardslash.chevron.right")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("MIT License · Copyright (c) 2026 Jiaqi Shao")
                    .font(.caption.bold())
                Text("致谢：键盘交互与 ReplayKit 低内存直播读屏思路受开源项目 jev-chat / jev-chat-jarvis-ios（MIT）启发；如觉得好用欢迎到 GitHub 点亮 Star 或请作者喝杯咖啡 ☕")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func handleImportResult(_ result: Result<String, Error>) {
        switch result {
        case .success(let msg):
            statusAlert = msg
        case .failure(let err):
            statusAlert = err.localizedDescription
        }
    }
}

private struct CueKeyBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var json: String

    init(json: String) {
        self.json = json
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents,
           let str = String(data: data, encoding: .utf8) {
            self.json = str
        } else {
            self.json = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(json.utf8))
    }
}
