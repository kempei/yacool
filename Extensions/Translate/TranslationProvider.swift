import ExtensionKit
import SwiftUI
import TranslationUIProvider

/// 文章を選んだときのメニューの「翻訳」を Yacool で受け持つ拡張 (iOS 18.4 以降)。
/// 設定 → アプリ → デフォルトのApp → 翻訳 で Yacool を選ぶと使われる。
/// 共有メニューと同じく、PLaMo API で訳す (中身は SheetTranslation)。
@main
final class TranslationProvider: @preconcurrency TranslationUIProviderExtension {
    required init() {}

    @MainActor var body: some TranslationUIProviderExtensionScene {
        TranslationUIProviderSelectedTextScene { context in
            TranslationProviderView(context: context)
        }
    }
}

struct TranslationProviderView: View {
    let context: any TranslationUIProviderContext
    @State private var state = SheetTranslation()

    var body: some View {
        SheetTranslationView(
            state: state,
            close: { context.finish(translation: nil) },
            replace: context.allowsReplacement
                ? { context.finish(translation: AttributedString($0)) }
                : nil,
            systemChrome: true
        )
        .task {
            let text = context.inputText.map { String($0.characters) }
            // 長い文章は、訳文が読めるようにシートを広げておく
            if (text?.count ?? 0) > 200 { context.expandSheet() }
            await state.start(text: text)
        }
    }
}
