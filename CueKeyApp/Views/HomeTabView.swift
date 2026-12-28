import SwiftUI
import ReplayKit
import UIKit
import CueKeyCore

struct HomeTabView: View {
    @EnvironmentObject private var appState: AppStateStore
    @State private var sandboxInput: String = ""
    @State private var copiedHint: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroHeader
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
        }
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
            VStack(alignment: .leading, spacing: 8) {
                Text("通过苹果原生「快捷指令 + 轻点背面 / 操作按钮」，可在微信/WhatsApp 内静默截屏并离线 OCR，绝不污染系统相册：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("1. 打开系统「快捷指令」App → 右上角 + 新建")
                    Text("2. 添加动作「截屏」(Take Screenshot)")
                    Text("3. 添加动作「CueKey 分析截图」并传入上一步截屏")
                    Text("4. 系统设置 → 辅助功能 → 触控 → 轻点背面（轻点两下）绑定该指令")
                }
                .font(.caption)

                if let cache = appState.latestScreenshotCache {
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("最近缓存：\(cache.detectedContactName ?? "未识别昵称") · \(cache.totalCharCount) 字（\(cache.isFresh() ? "新鲜可用" : "已过期")）")
                            .font(.caption.bold())
                            .foregroundStyle(cache.isFresh() ? .green : .secondary)
                        Text(cache.transcript.prefix(100))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        } label: {
            Label(appState.strings.homeShortcutsGuideTitle, systemImage: "hand.tap")
                .font(.subheadline.bold())
        }
    }

    private var liveBroadcastCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("开启后每 2 秒在本地离线 OCR 抽帧（720px 灰度，严格双侧气泡会话门控，扩展内零网络请求），键盘待机区会直接亮出「读屏幕分析：最新对方消息」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    BroadcastPickerRepresentable(preferredExtension: CueKeyConstants.broadcastExtensionBundleId())
                        .frame(width: 48, height: 48)
                        .background(Color.accentColor.opacity(0.14), in: Circle())

                    VStack(alignment: .leading, spacing: 4) {
                        let alive = appState.liveScreenSnapshot?.isHeartbeatAlive() == true
                        Text(alive ? "🔴 直播读屏运行中" : "⚪ 点击左侧圆标开启/停止直播读屏")
                            .font(.subheadline.weight(.semibold))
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
                }

                if let copiedHint {
                    Text(copiedHint)
                        .font(.caption2)
                        .foregroundStyle(.green)
                }

                TextField("沙盒输入框：点击这里切出 CueKey 键盘测试…", text: $sandboxInput, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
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

private struct BroadcastPickerRepresentable: UIViewRepresentable {
    let preferredExtension: String

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 48, height: 48))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = preferredExtension
    }
}
