import AppIntents
import SwiftUI
import WidgetKit

/// コントロールセンター・ロック画面・アクションボタンに置く「クリップボードを翻訳」
@main
struct YakuControls: WidgetBundle {
    var body: some Widget {
        TranslateClipboardControl()
    }
}

struct TranslateClipboardControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.iga-network.yaku.translate-clipboard") {
            ControlWidgetButton(action: OpenYakuClipboardIntent()) {
                Label("クリップボードを翻訳", systemImage: "translate")
            }
        }
        .displayName("クリップボードを翻訳")
        .description("Yaku を開いて、クリップボードの文章を訳します。")
    }
}

/// コントロールから Yaku を開く。拡張の中では訳せないので、アプリの URL を開いてアプリに任せる
struct OpenYakuClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "クリップボードを翻訳"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "yaku://translate-clipboard")!))
    }
}
