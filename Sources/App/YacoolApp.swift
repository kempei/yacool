import SwiftUI

@main
struct YacoolApp: App {
    @State private var model: AppModel
    #if os(macOS)
    /// ショートカットキーで前面のアプリの文章を翻訳する (アプリの起動中ずっと有効)
    @State private var quick: QuickTranslator
    @State private var updater = AppUpdater()
    #endif

    init() {
        let model = AppModel()
        AppModel.shared = model
        _model = State(initialValue: model)
        #if os(macOS)
        _quick = State(initialValue: QuickTranslator(model: model))
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                #if os(macOS)
                .environment(quick)
                .frame(minWidth: 720, minHeight: 460)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1000, height: 620)
        .commands {
            CommandGroup(after: .appInfo) {
                if AppUpdater.isAvailable {
                    Button("アップデートを確認…") { updater.check() }
                        .disabled(!updater.canCheck)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("ファイルを翻訳…") {
                    if let url = FileTranslation.chooseFile() { model.translateFile(url) }
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .pasteboard) {
                Button("訳文をコピー") { model.copyTranslation() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("言語を入れ替え") { model.swapLanguages() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                Button("前面のアプリの文章を翻訳 (\(quick.shortcut.displayName))") { quick.trigger() }
                Button("画面の範囲を囲んで翻訳 (\(quick.captureShortcut.displayName))") {
                    // メニューが消えてから画面を撮る
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        quick.capture()
                    }
                }
            }
        }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(model)
                .environment(quick)
                .environment(updater)
                .frame(width: 560, height: 520)
        }
        #endif
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    #if os(macOS) && DEBUG
    @Environment(QuickTranslator.self) private var quick
    #endif

    var body: some View {
        Group {
            if model.needsSetup {
                SetupView()
            } else {
                TranslatorView()
            }
        }
        .onAppear {
            model.loadSelectedModel()
            #if DEBUG
            // App Store のスクリーンショット用: `-YacoolDemoTextFile <path>` で、その文章を訳す
            if let path = UserDefaults.standard.string(forKey: "YacoolDemoTextFile"),
               let text = try? String(contentsOfFile: path, encoding: .utf8) {
                model.translateExternal(text)
            }
            #if os(macOS)
            if UserDefaults.standard.bool(forKey: "YacoolDemoDark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            // クイック翻訳の画面を撮る用: `-YacoolDemoQuickTextFile <path>` で、その文章の訳文をパネルに出す
            if let path = UserDefaults.standard.string(forKey: "YacoolDemoQuickTextFile"),
               let text = try? String(contentsOfFile: path, encoding: .utf8) {
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    quick.showDemo(text, at: CGRect(x: 200, y: 640, width: 100, height: 40))
                }
            }
            #endif
            #endif
        }
        .onOpenURL { model.handle($0) }
        .onChange(of: model.store.selectedModelID) { model.loadSelectedModel() }
        .onChange(of: model.needsSetup) { model.loadSelectedModel() }
    }
}
