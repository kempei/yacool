import SwiftUI

@main
struct YakuApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                #if os(macOS)
                .frame(minWidth: 720, minHeight: 460)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1000, height: 620)
        .commands {
            CommandGroup(after: .pasteboard) {
                Button("訳文をコピー") { model.copyTranslation() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("言語を入れ替え") { model.swapLanguages() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
        }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
                .frame(width: 560, height: 520)
        }
        #endif
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.needsSetup {
                SetupView()
            } else {
                TranslatorView()
            }
        }
        .onAppear { model.loadSelectedModel() }
        .onChange(of: model.store.selectedModelID) { model.loadSelectedModel() }
        .onChange(of: model.needsSetup) { model.loadSelectedModel() }
    }
}
