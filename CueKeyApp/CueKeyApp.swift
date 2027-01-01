import SwiftUI
import AppIntents
import CueKeyCore

@main
struct CueKeyApp: App {
    @StateObject private var appState = AppStateStore()

    init() {
        CueKeyShortcutsProvider.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $appState.selectedTab) {
                HomeTabView()
                    .tabItem {
                        Label(appState.strings.tabHome, systemImage: "house.fill")
                    }
                    .tag(0)

                ProfilesTabView()
                    .tabItem {
                        Label(appState.strings.tabProfiles, systemImage: "person.2.fill")
                    }
                    .tag(1)

                ModelsVoiceTabView()
                    .tabItem {
                        Label(appState.strings.tabModelsVoice, systemImage: "cpu")
                    }
                    .tag(2)

                AppearanceSystemTabView()
                    .tabItem {
                        Label(appState.strings.tabSystem, systemImage: "slider.horizontal.3")
                    }
                    .tag(3)
            }
            .environmentObject(appState)
            .preferredColorScheme(appState.preferredColorScheme)
            .onChange(of: appState.selectedTab) { _, _ in
                CueKeyKeyboardDismisser.dismiss()
            }
            .onOpenURL { url in
                appState.handleIncomingURL(url)
            }
            .sheet(item: Binding(
                get: { appState.activeVoiceRelayMode.map(VoiceRelaySheetItem.init) },
                set: { appState.activeVoiceRelayMode = $0?.mode }
            )) { item in
                VoiceRelaySheetView(mode: item.mode)
                    .environmentObject(appState)
            }
        }
    }
}

private struct VoiceRelaySheetItem: Identifiable {
    let mode: VoiceRelayMode
    var id: String { mode.rawValue }
}
