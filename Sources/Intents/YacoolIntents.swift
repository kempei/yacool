import AppIntents
import Foundation

/// ショートカット・Siri・アクションボタンから使う操作。どれも Yacool を開いて翻訳画面に文章を入れる。
/// 翻訳そのものはアプリの中で行う (端末内のモデルはアプリのプロセスでしか動かせないため)。

/// 受け取った文章を Yacool で訳す
struct TranslateTextIntent: AppIntent {
    static let title: LocalizedStringResource = "テキストを翻訳"
    static let description = IntentDescription("文章を Yacool の翻訳画面に入れて訳します。")
    static let openAppWhenRun = true

    @Parameter(title: "テキスト", inputOptions: String.IntentInputOptions(multiline: true))
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$text) を翻訳")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared?.translateExternal(text)
        return .result()
    }
}

/// クリップボードの文章を Yacool で訳す
struct TranslateClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "クリップボードを翻訳"
    static let description = IntentDescription("クリップボードの文章を Yacool の翻訳画面に貼り付けて訳します。")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared?.pasteSource()
        return .result()
    }
}

/// ショートカット App に最初から並ぶ操作と、Siri に話しかける言い方
struct YacoolShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TranslateClipboardIntent(),
            phrases: [
                "\(.applicationName) でクリップボードを翻訳",
                "\(.applicationName) で翻訳",
            ],
            shortTitle: "クリップボードを翻訳",
            systemImageName: "doc.on.clipboard")
        AppShortcut(
            intent: TranslateTextIntent(),
            phrases: ["\(.applicationName) でテキストを翻訳"],
            shortTitle: "テキストを翻訳",
            systemImageName: "translate")
    }
}
