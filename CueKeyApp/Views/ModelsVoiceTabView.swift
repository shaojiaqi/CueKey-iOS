import SwiftUI
import CueKeyCore

struct ModelsVoiceTabView: View {
    @EnvironmentObject private var appState: AppStateStore

    @State private var testingConnection = false
    @State private var connectionResult: ConnectionTestResult?
    @State private var savedBanner = false
    @State private var showAdvancedModels = false
    @State private var pastedKeyHint: String?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    providerPresetSection
                    voiceEngineSection
                    advancedModelsSection
                }
                .onAppear {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-cuekey-qa-scroll-voice") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            proxy.scrollTo("voiceEngineBottomRow", anchor: .bottom)
                        }
                    }
                    #endif
                }
            }
            .navigationTitle(appState.strings.tabModelsVoice)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        appState.saveConfig()
                        appState.saveSecrets()
                        savedBanner = true
                    }
                    .accessibilityIdentifier("cuekey_models_save_btn")
                }
            }
            .alert("已保存", isPresented: $savedBanner) {
                Button("好的", role: .cancel) {}
            } message: {
                Text("模型配置已同步至 App Group，API Key 已加密存入 Keychain。")
            }
        }
    }

    private var providerPresetSection: some View {
        Section {
            Button {
                appState.applySiliconFlowPreset()
            } label: {
                Label("一键填入硅基流动推荐配置", systemImage: "bolt.fill")
            }

            HStack(spacing: 8) {
                SecureField("API Key（sk-...）", text: $appState.primaryApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if appState.primaryApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("粘贴") {
                        let pasted = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !pasted.isEmpty {
                            appState.primaryApiKey = pasted
                            appState.saveSecrets()
                            pastedKeyHint = pasted.hasPrefix("sk-") ? "已粘贴并加密保存" : "已粘贴密钥，建议点下方测试连通性"
                        } else {
                            pastedKeyHint = "剪贴板为空，请先复制 API Key"
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }

            if appState.primaryApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Link(destination: URL(string: "https://cloud.siliconflow.cn/account/ak")!) {
                    Label("30 秒免费领取硅基流动 API Key", systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
            }

            if let pastedKeyHint {
                Text(pastedKeyHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button {
                    appState.saveConfig()
                    appState.saveSecrets()
                    testingConnection = true
                    connectionResult = nil
                    Task {
                        let res = await appState.apiClient.testConnection(
                            config: appState.config,
                            apiKey: appState.primaryApiKey
                        )
                        connectionResult = res
                        testingConnection = false
                        if res.success {
                            appState.saveConfig()
                            appState.saveSecrets()
                        }
                    }
                } label: {
                    if testingConnection {
                        ProgressView()
                    } else {
                        Label("测试连通性并自动保存", systemImage: "network")
                    }
                }
                .disabled(testingConnection || appState.primaryApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let res = connectionResult {
                    Spacer()
                    Text(res.message)
                        .font(.caption)
                        .foregroundStyle(res.success ? .green : .red)
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("快速接入 AI 模型（Keychain 加密）")
        } footer: {
            Text("默认主模型 DeepSeek + 高速备用自动容灾。API Key 仅存本机 Keychain，绝不写入备份或日志。")
        }
    }

    private var advancedModelsSection: some View {
        Section {
            DisclosureGroup("高级模型参数与双轨研判", isExpanded: $showAdvancedModels) {
                TextField("Base URL", text: $appState.config.baseUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("主文本模型", text: $appState.config.textModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("备用文本模型（429/5xx 自动降级）", text: $appState.config.fallbackTextModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("云端视觉兜底模型（VL）", text: $appState.config.visionModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("云端 ASR 模型", text: $appState.config.asrModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Toggle("关闭推理思考链（enable_thinking = false，加速出词）", isOn: $appState.config.disableThinking)

                Toggle("启用 Track B · Jev /v1/systemone 研判", isOn: $appState.config.enableJevTrackB)
                if appState.config.enableJevTrackB {
                    TextField("Jev Base URL", text: $appState.config.jevBaseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Jev Model", text: $appState.config.jevModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Jev API Key（存入 Keychain）", text: $appState.jevApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
        } header: {
            Text("进阶配置（可选）")
        }
    }

    private var voiceEngineSection: some View {
        Section {
            Picker("语音识别引擎", selection: $appState.config.voiceEngineType) {
                Text("硅基流动云端 ASR（推荐）").tag(VoiceEngineType.cloudASR)
                Text("Apple SFSpeechRecognizer 端侧离线").tag(VoiceEngineType.systemOnDevice)
            }

            Toggle("自动去除语气口癖（嗯、呃、那个…）", isOn: $appState.config.voiceAutoCleanFillers)

            Toggle(appState.strings.voiceSettingsKeepAliveToggle, isOn: $appState.config.enableBackgroundVoiceKeepAlive)
                .onChange(of: appState.config.enableBackgroundVoiceKeepAlive) { _, enabled in
                    appState.saveConfig()
                    if !enabled {
                        appState.backgroundVoiceBridge.deactivateChannel(reason: "已关闭免跳转保活并立即释放麦克风")
                    }
                }
                .accessibilityIdentifier("cuekey_voice_keep_alive_toggle")

            if appState.config.enableBackgroundVoiceKeepAlive {
                Picker(appState.strings.voiceSettingsIdleTimeoutLabel, selection: $appState.config.voiceIdleTimeoutSeconds) {
                    Text("30秒").tag(30)
                    Text("60秒").tag(60)
                    Text("3分钟").tag(180)
                }
                .pickerStyle(.segmented)
                .onChange(of: appState.config.voiceIdleTimeoutSeconds) { _, _ in
                    appState.saveConfig()
                }
                .accessibilityIdentifier("cuekey_voice_timeout_picker")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("个人常用词与同音纠错表（如：分词=分寸, CueKey）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $appState.config.voiceHotwordsAndReplacements)
                    .frame(minHeight: 54)
                    .accessibilityIdentifier("cuekey_voice_hotwords_editor")
            }

            HStack(spacing: 12) {
                Button {
                    appState.saveConfig()
                    appState.saveSecrets()
                    appState.activeVoiceRelayMode = .direct
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: CueKeySymbols.mic)
                        Text("试录直出")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, minHeight: CueKeyMetrics.appButtonHeight, maxHeight: CueKeyMetrics.appButtonHeight)
                .accessibilityIdentifier("cuekey_voice_test_direct_btn")

                Button {
                    appState.saveConfig()
                    appState.saveSecrets()
                    appState.activeVoiceRelayMode = .polish
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: CueKeySymbols.icebreaker)
                        Text("试录润色")
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, minHeight: CueKeyMetrics.appButtonHeight, maxHeight: CueKeyMetrics.appButtonHeight)
                .accessibilityIdentifier("cuekey_voice_test_polish_btn")
            }
            .id("voiceEngineBottomRow")
        } header: {
            Text("语音输入与免跳转通道")
        }
    }
}
