import SwiftUI
import UIKit
import CueKeyCore

struct ProfilesTabView: View {
    @EnvironmentObject private var appState: AppStateStore

    private enum MainField: Hashable {
        case displayName
        case facts
        case styleAndTaboos
    }

    private enum SheetField: Hashable {
        case personaName
        case personaStage
        case personaTaboos
        case personaPositioning
        case packImportJson
    }

    @FocusState private var focusedMainField: MainField?
    @FocusState private var focusedSheetField: SheetField?

    @State private var showingAddPersona = false
    @State private var newPersonaName = ""
    @State private var newPersonaStage = ""
    @State private var newPersonaTaboos = ""
    @State private var newPersonaPositioning = ""
    @State private var newPersonaScenarioId = BuiltInScenarioPacks.idFriends

    @State private var showingPackImport = false
    @State private var packImportJson = ""
    @State private var feedbackMessage: String?

    private func dismissKeyboard() {
        focusedMainField = nil
        focusedSheetField = nil
        CueKeyKeyboardDismisser.dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                selfProfileSection
                personasSection
                scenarioPacksSection
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(appState.strings.tabProfiles)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedMainField != nil {
                        Spacer()
                        Button(CueKeyFormatter.keyboardDoneTitle(for: appState.config.appLanguage)) {
                            appState.saveSelfProfile()
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("cuekey_profiles_keyboard_done_btn")
                    }
                }
            }
            .onDisappear {
                dismissKeyboard()
            }
            .sheet(isPresented: $showingAddPersona) {
                addPersonaSheet
            }
            .sheet(isPresented: $showingPackImport) {
                importScenarioPackSheet
            }
            .alert("提示", isPresented: Binding(
                get: { feedbackMessage != nil },
                set: { if !$0 { feedbackMessage = nil } }
            )) {
                Button("好的", role: .cancel) {
                    dismissKeyboard()
                }
            } message: {
                Text(feedbackMessage ?? "")
            }
        }
    }

    private var selfProfileSection: some View {
        Section {
            Toggle("严禁捏造个人事实（防幻觉硬约束）", isOn: $appState.selfProfile.strictNoFabrication)
                .onChange(of: appState.selfProfile.strictNoFabrication) { _, _ in appState.saveSelfProfile() }
                .accessibilityIdentifier("cuekey_self_no_fabrication_toggle")

            VStack(alignment: .leading, spacing: 4) {
                Text("我的常用昵称 / 群名片（防群聊或引用误判为他人）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("如 Jiaqi / 小明（可选，仅本地存储）", text: $appState.selfProfile.displayName)
                    .focused($focusedMainField, equals: .displayName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit {
                        appState.saveSelfProfile()
                        dismissKeyboard()
                    }
                    .onChange(of: appState.selfProfile.displayName) { _, _ in appState.saveSelfProfile() }
                    .accessibilityIdentifier("cuekey_self_display_name")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("我的真实情况（仅本地存储）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ZStack(alignment: .topLeading) {
                    if appState.selfProfile.facts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("例如：在上海做产品、周末常去打球、不喝酒（仅作防捏造依据）")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $appState.selfProfile.facts)
                        .focused($focusedMainField, equals: .facts)
                        .frame(minHeight: 64)
                        .onChange(of: appState.selfProfile.facts) { _, _ in appState.saveSelfProfile() }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("表达习惯与禁用词")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["不用感叹号", "少用 Emoji", "简短直接", "不用「咱们」"], id: \.self) { tag in
                            Button("+ \(tag)") {
                                let cur = appState.selfProfile.styleAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !cur.contains(tag) {
                                    appState.selfProfile.styleAndTaboos = cur.isEmpty ? tag : "\(cur)，\(tag)"
                                    appState.saveSelfProfile()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
                ZStack(alignment: .topLeading) {
                    if appState.selfProfile.styleAndTaboos.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("点击上方标签快速填入，或写下你反感的语气词…")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $appState.selfProfile.styleAndTaboos)
                        .focused($focusedMainField, equals: .styleAndTaboos)
                        .frame(minHeight: 54)
                        .onChange(of: appState.selfProfile.styleAndTaboos) { _, _ in appState.saveSelfProfile() }
                }
            }
        } header: {
            Text("全局我的档案（防捏造）")
        } footer: {
            Text("模型仅允许引用此处明确写明的事实；未写明的宠物、日程、城市等细节将严格留白或自然反问，绝不替你编造。")
        }
    }

    private var personasSection: some View {
        Section {
            Button {
                dismissKeyboard()
                appState.activePersonaId = PersonaProfile.genericId
                appState.savePersonas()
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(PersonaProfile.generic.name)
                            .foregroundStyle(.primary)
                        Text(PersonaProfile.generic.relationshipStage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if appState.activePersonaId == PersonaProfile.genericId {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }

            ForEach(appState.personas) { persona in
                Button {
                    dismissKeyboard()
                    appState.activePersonaId = persona.id
                    if !persona.scenarioId.isEmpty {
                        appState.activeScenarioPackId = persona.scenarioId
                        appState.saveScenarioPacks()
                    }
                    appState.savePersonas()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(persona.name)
                                .foregroundStyle(.primary)
                                .font(.body.weight(.medium))
                            Text("\(persona.relationshipStage) · \(persona.preferencesAndTaboos)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        if appState.activePersonaId == persona.id {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
            }
            .onDelete { offsets in
                appState.personas.remove(atOffsets: offsets)
                if !appState.personas.contains(where: { $0.id == appState.activePersonaId }) {
                    appState.activePersonaId = PersonaProfile.genericId
                }
                appState.savePersonas()
            }

            Button {
                dismissKeyboard()
                showingAddPersona = true
            } label: {
                Label("新增对象档案", systemImage: "plus.circle")
            }
        } header: {
            Text("对象档案（截图自动识别顶栏备注匹配）")
        }
    }

    private var scenarioPacksSection: some View {
        Section {
            ForEach(appState.scenarioPacks) { pack in
                HStack {
                    Button {
                        dismissKeyboard()
                        appState.activeScenarioPackId = pack.id
                        appState.saveScenarioPacks()
                    } label: {
                        HStack {
                            Text(pack.icon)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pack.name)
                                    .foregroundStyle(.primary)
                                    .font(.body.weight(.medium))
                                Text(pack.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            if appState.activeScenarioPackId == pack.id {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }

                    Button {
                        dismissKeyboard()
                        if let json = try? ScenarioPackCodec.exportToJson(pack) {
                            UIPasteboard.general.string = json
                            feedbackMessage = "已复制「\(pack.name)」场景包 JSON 到剪贴板。"
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderless)
                }
            }

            Button {
                dismissKeyboard()
                showingPackImport = true
            } label: {
                Label("从 JSON 导入自定义场景包", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("6 套内置场景能力包（支持 JSON 导入/导出）")
        }
    }

    private var addPersonaSheet: some View {
        NavigationStack {
            Form {
                TextField("昵称/备注（与聊天顶栏一致可自动匹配）", text: $newPersonaName)
                    .focused($focusedSheetField, equals: .personaName)
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }
                TextField("关系阶段（如：好感期、甲方PM）", text: $newPersonaStage)
                    .focused($focusedSheetField, equals: .personaStage)
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }
                TextField("偏好与雷区", text: $newPersonaTaboos)
                    .focused($focusedSheetField, equals: .personaTaboos)
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }
                TextField("我的定位", text: $newPersonaPositioning)
                    .focused($focusedSheetField, equals: .personaPositioning)
                    .submitLabel(.done)
                    .onSubmit { dismissKeyboard() }
                Picker("默认绑定场景", selection: $newPersonaScenarioId) {
                    ForEach(appState.scenarioPacks) { pack in
                        Text(pack.shortTitle()).tag(pack.id)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("新增对象档案")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismissKeyboard()
                        showingAddPersona = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        dismissKeyboard()
                        let name = newPersonaName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        let created = PersonaProfile(
                            id: "persona_\(Int(Date().timeIntervalSince1970))",
                            name: name,
                            relationshipStage: newPersonaStage.isEmpty ? "熟人" : newPersonaStage,
                            preferencesAndTaboos: newPersonaTaboos.isEmpty ? "自然礼貌" : newPersonaTaboos,
                            myPositioning: newPersonaPositioning.isEmpty ? "真诚松弛" : newPersonaPositioning,
                            scenarioId: newPersonaScenarioId
                        )
                        appState.personas.append(created)
                        appState.activePersonaId = created.id
                        appState.savePersonas()
                        newPersonaName = ""
                        newPersonaStage = ""
                        newPersonaTaboos = ""
                        newPersonaPositioning = ""
                        showingAddPersona = false
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedSheetField != nil {
                        Spacer()
                        Button(CueKeyFormatter.keyboardDoneTitle(for: appState.config.appLanguage)) {
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }

    private var importScenarioPackSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("粘贴 ScenarioPack JSON（标准 CueKey 场景包格式）：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $packImportJson)
                    .focused($focusedSheetField, equals: .packImportJson)
                    .font(.system(.caption, design: .monospaced))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                Button("从剪贴板粘贴") {
                    packImportJson = UIPasteboard.general.string ?? ""
                    dismissKeyboard()
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .navigationTitle("导入场景能力包")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismissKeyboard()
                        showingPackImport = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        dismissKeyboard()
                        switch ScenarioPackCodec.parseFromJson(packImportJson) {
                        case .success(let pack):
                            if let idx = appState.scenarioPacks.firstIndex(where: { $0.id == pack.id }) {
                                appState.scenarioPacks[idx] = pack
                            } else {
                                appState.scenarioPacks.append(pack)
                            }
                            appState.activeScenarioPackId = pack.id
                            appState.saveScenarioPacks()
                            showingPackImport = false
                            feedbackMessage = "已成功导入场景包「\(pack.name)」。"
                        case .failure(let err):
                            feedbackMessage = err.localizedDescription
                        }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedSheetField != nil {
                        Spacer()
                        Button(CueKeyFormatter.keyboardDoneTitle(for: appState.config.appLanguage)) {
                            dismissKeyboard()
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
        }
    }
}
