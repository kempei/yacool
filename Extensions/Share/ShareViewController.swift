import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 共有メニューの「Yacool で翻訳」。選んだ文章をシートの中で PLaMo API で訳す (中身は SheetTranslation)。
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let state = SheetTranslation()
        let host = UIHostingController(rootView: SheetTranslationView(state: state) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        Task { @MainActor in
            await state.start(text: await Self.sharedText(from: providers))
        }
    }

    /// 共有された文章を取り出す (テキストがなければ nil)
    private static func sharedText(from providers: [NSItemProvider]) async -> String? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        return nil
    }
}
