import SwiftUI
import UIKit
import CueKeyCore

struct ModelsVoiceTabView: View {
    @EnvironmentObject private var appState: AppStateStore

    private enum Field: Hashable {
        case primaryApiKey
        case voiceHotwords
        case baseUrl
        case textModel
        case fallbackTextModel
        case visionModel
        case asrModel
        case jevBaseUrl
        case jevModel
        case jevApiKey
    }

    @FocusState private var focusedField: Field?
    @State private var testingConnection = false
    @State private var connectionResult: ConnectionTestResult?
    @State private var savedBanner = false
    @State private var showAdvancedModels = false
    @State private var pastedKeyHint: String?
    @State private var showPrimaryApiKey = false
    @State private var showJevApiKey = false
    @State private var isEditingPrimaryApiKey = false
    @State private var isEditingJevApiKey = false
    @State private var pendingFocusField: Field?

    private func dismissKeyboard() {
        pendingFocusField = nil
        focusedField = nil
        isEditingPrimaryApiKey = false
        isEditingJevApiKey = false
        CueKeyKeyboardDismisser.dismiss()
    }

    private func requestApiKeyFocus(_ field: Field) {
        pendingFocusField = field
        if field == .primaryApiKey {
            isEditingPrimaryApiKey = true
        } else if field == .jevApiKey {
            isEditingJevApiKey = true
        }
        DispatchQueue.main.async {
            guard pendingFocusField == field else { return }
            focusedField = field
            DispatchQueue.main.async {
                if pendingFocusField == field {
                    pendingFocusField = nil
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    providerPresetSection
                    voiceEngineSection
                    advancedModelsSection
                }
                .scrollDismissesKeyboard(.interactively)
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
                        dismissKeyboard()
                        appState.saveConfig()
                        appState.saveSecrets()
                        savedBanner = true
                    }
                    .accessibilityIdentifier("cuekey_models_save_btn")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedField != nil {
                        Spacer()
                        Button(CueKeyFormatter.keyboardDoneTitle(for: appState.config.appLanguage)) {
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("cuekey_models_keyboard_done_btn")
                    }
                }
            }
            .onChange(of: focusedField) { _, newValue in
                if newValue == pendingFocusField {
                    pendingFocusField = nil
                }
                if newValue != .primaryApiKey && pendingFocusField != .primaryApiKey {
                    isEditingPrimaryApiKey = false
                }
                if newValue != .jevApiKey && pendingFocusField != .jevApiKey {
                    isEditingJevApiKey = false
                }
            }
            .onChange(of: savedBanner) { _, isPresented in
                if !isPresented {
                    dismissKeyboard()
                    DispatchQueue.main.async {
                        if focusedField == nil && pendingFocusField == nil {
                            CueKeyKeyboardDismisser.dismiss()
                        }
                    }
                }
            }
            .onDisappear {
                dismissKeyboard()
            }
            .alert("已保存", isPresented: $savedBanner) {
                Button("好的", role: .cancel) {
                    dismissKeyboard()
                }
            } message: {
                Text("模型配置已同步至 App Group，API Key 已加密存入 Keychain。")
            }
        }
    }

    private var providerPresetSection: some View {
        let trimmedPrimaryKey = appState.primaryApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasPrimaryKey = !trimmedPrimaryKey.isEmpty
        let showMaskedPrimaryKey = CueKeyFormatter.shouldShowMaskedApiKeyOverlay(
            rawKey: appState.primaryApiKey,
            isRevealed: showPrimaryApiKey,
            isFocused: isEditingPrimaryApiKey || focusedField == .primaryApiKey
        )

        return Section {
            Button {
                dismissKeyboard()
                appState.applySiliconFlowPreset()
            } label: {
                Label("一键填入硅基流动推荐配置", systemImage: "bolt.fill")
            }

            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.subheadline)
                    .foregroundStyle(hasPrimaryKey ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)

                Group {
                    if showPrimaryApiKey {
                        TextField(
                            "API Key（sk-...）",
                            text: $appState.primaryApiKey,
                            prompt: Text("API Key（sk-...）").foregroundStyle(.secondary)
                        )
                        .focused($focusedField, equals: .primaryApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        .foregroundStyle(.primary)
                        .submitLabel(.done)
                        .onSubmit { dismissKeyboard() }
                        .accessibilityIdentifier("cuekey_primary_api_key_plain_field")
                    } else if showMaskedPrimaryKey {
                        Button {
                            requestApiKeyFocus(.primaryApiKey)
                        } label: {
                            HStack(spacing: 6) {
                                Text(CueKeyFormatter.maskedApiKeyDisplay(appState.primaryApiKey))
                                    .font(.body.monospaced())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("API Key 已填写，点按编辑")
                        .accessibilityIdentifier("cuekey_primary_api_key_masked_display")
                    } else {
                        SecureField(
                            "API Key（sk-...）",
                            text: $appState.primaryApiKey,
                            prompt: Text("API Key（sk-...）").foregroundStyle(.secondary)
                        )
                        .focused($focusedField, equals: .primaryApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(.primary)
                        .submitLabel(.done)
                        .onSubmit { dismissKeyboard() }
                        .accessibilityIdentifier("cuekey_primary_api_key_secure_field")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)

                if !hasPrimaryKey {
                    Button("粘贴") {
                        let pasted = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !pasted.isEmpty {
                            appState.primaryApiKey = pasted
                            appState.saveSecrets()
                            pastedKeyHint = pasted.hasPrefix("sk-") ? "已粘贴并加密保存" : "已粘贴密钥，建议点下方测试连通性"
                        } else {
                            pastedKeyHint = "剪贴板为空，请先复制 API Key"
                        }
                        dismissKeyboard()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                } else {
                    Button {
                        let wasFocused = (focusedField == .primaryApiKey || pendingFocusField == .primaryApiKey)
                        if wasFocused {
                            pendingFocusField = .primaryApiKey
                            isEditingPrimaryApiKey = true
                        }
                        showPrimaryApiKey.toggle()
                        if wasFocused {
                            requestApiKeyFocus(.primaryApiKey)
                        } else {
                            isEditingPrimaryApiKey = false
                        }
                    } label: {
                        Image(systemName: showPrimaryApiKey ? "eye.slash" : "eye")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(showPrimaryApiKey ? "隐藏 API Key" : "显示 API Key")
                    .accessibilityIdentifier("cuekey_primary_api_key_toggle_visibility")

                    Button {
                        appState.primaryApiKey = ""
                        appState.saveSecrets()
                        pastedKeyHint = nil
                        showPrimaryApiKey = false
                        dismissKeyboard()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("清空 API Key")
                    .accessibilityIdentifier("cuekey_primary_api_key_clear")
                }
            }
            .frame(minHeight: 36)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }

            if !hasPrimaryKey {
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
                    dismissKeyboard()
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
                .disabled(testingConnection || !hasPrimaryKey)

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
        let hasJevKey = !appState.jevApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showMaskedJevKey = CueKeyFormatter.shouldShowMaskedApiKeyOverlay(
            rawKey: appState.jevApiKey,
            isRevealed: showJevApiKey,
            isFocused: isEditingJevApiKey || focusedField == .jevApiKey
        )

        return Section {
            DisclosureGroup("高级模型参数与双轨研判", isExpanded: $showAdvancedModels) {
                TextField("Base URL", text: $appState.config.baseUrl)
                    .focused($focusedField, equals: .baseUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }

                TextField("主文本模型", text: $appState.config.textModel)
                    .focused($focusedField, equals: .textModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }

                TextField("备用文本模型（429/5xx 自动降级）", text: $appState.config.fallbackTextModel)
                    .focused($focusedField, equals: .fallbackTextModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }

                TextField("云端视觉兜底模型（VL）", text: $appState.config.visionModel)
                    .focused($focusedField, equals: .visionModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }

                TextField("云端 ASR 模型", text: $appState.config.asrModel)
                    .focused($focusedField, equals: .asrModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }

                Toggle("关闭推理思考链（enable_thinking = false，加速出词）", isOn: $appState.config.disableThinking)

                Toggle("启用 Track B · Jev /v1/systemone 研判", isOn: $appState.config.enableJevTrackB)
                if appState.config.enableJevTrackB {
                    TextField("Jev Base URL", text: $appState.config.jevBaseUrl)
                        .focused($focusedField, equals: .jevBaseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { dismissKeyboard() }
                    TextField("Jev Model", text: $appState.config.jevModel)
                        .focused($focusedField, equals: .jevModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { dismissKeyboard() }
                    HStack(spacing: 8) {
                        Group {
                            if showJevApiKey {
                                TextField(
                                    "Jev API Key（存入 Keychain）",
                                    text: $appState.jevApiKey,
                                    prompt: Text("Jev API Key（存入 Keychain）").foregroundStyle(.secondary)
                                )
                                .focused($focusedField, equals: .jevApiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.body.monospaced())
                                .foregroundStyle(.primary)
                                .submitLabel(.done)
                                .onSubmit { dismissKeyboard() }
                            } else if showMaskedJevKey {
                                Button {
                                    requestApiKeyFocus(.jevApiKey)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(CueKeyFormatter.maskedApiKeyDisplay(appState.jevApiKey))
                                            .font(.body.monospaced())
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                            } else {
                                SecureField(
                                    "Jev API Key（存入 Keychain）",
                                    text: $appState.jevApiKey,
                                    prompt: Text("Jev API Key（存入 Keychain）").foregroundStyle(.secondary)
                                )
                                .focused($focusedField, equals: .jevApiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .foregroundStyle(.primary)
                                .submitLabel(.done)
                                .onSubmit { dismissKeyboard() }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)

                        if hasJevKey {
                            Button {
                                let wasFocused = (focusedField == .jevApiKey || pendingFocusField == .jevApiKey)
                                if wasFocused {
                                    pendingFocusField = .jevApiKey
                                    isEditingJevApiKey = true
                                }
                                showJevApiKey.toggle()
                                if wasFocused {
                                    requestApiKeyFocus(.jevApiKey)
                                } else {
                                    isEditingJevApiKey = false
                                }
                            } label: {
                                Image(systemName: showJevApiKey ? "eye.slash" : "eye")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(showJevApiKey ? "隐藏 Jev API Key" : "显示 Jev API Key")

                            Button {
                                appState.jevApiKey = ""
                                appState.saveSecrets()
                                showJevApiKey = false
                                dismissKeyboard()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("清空 Jev API Key")
                        }
                    }
                    .frame(minHeight: 36)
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
                    .focused($focusedField, equals: .voiceHotwords)
                    .frame(minHeight: 54)
                    .accessibilityIdentifier("cuekey_voice_hotwords_editor")
            }

            HStack(spacing: 12) {
                Button {
                    dismissKeyboard()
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
                    dismissKeyboard()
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
