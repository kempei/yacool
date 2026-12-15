import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 共有メニューの「Yacool で翻訳」。選んだ文章をシートの中で PLaMo API で訳す。
/// 拡張の中では端末内のモデルを動かせない (メモリの上限が小さく、モデルはアプリの中にある) ため、API だけを使う。
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let state = ShareTranslation()
        let host = UIHostingController(rootView: ShareTranslationView(state: state) { [weak self] in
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

/// シートの中の翻訳の状態
@MainActor
@Observable
final class ShareTranslation {
    enum Phase: Equatable {
        case waiting
        /// PLaMo API に送る前の同意を待っている
        case needsConsent
        case translating
        case done
        case failed(String)
    }

    private(set) var source = ""
    private(set) var translation = ""
    private(set) var target = "ja"
    private(set) var phase = Phase.waiting

    func start(text: String?) async {
        guard let text else {
            phase = .failed("訳す文章がありません。文章を選んでから共有してください。")
            return
        }
        source = text
        guard let key = APIKeyStore.load() else {
            phase = .failed("共有メニューからの翻訳には PLaMo API のキーが要ります。Yacool の設定の「PLaMo API」でキーを入力してください。")
            return
        }
        // 日本語の文章は英語に、それ以外は日本語に訳す
        target = Language.detect(text) == "ja" ? "en" : "ja"
        // 拡張の設定はアプリとは別に保存されるので、拡張でも一度同意をもらう
        guard UserDefaults.standard.bool(forKey: APIConsentView.defaultsKey) else {
            phase = .needsConsent
            return
        }
        await translate(key: key)
    }

    func agreeToSend() async {
        UserDefaults.standard.set(true, forKey: APIConsentView.defaultsKey)
        guard let key = APIKeyStore.load() else { return }
        await translate(key: key)
    }

    private func translate(key: String) async {
        let text = source
        let detected = Language.detect(text)
        phase = .translating
        let client = PlamoAPIClient(apiKey: key, model: .trial)
        do {
            let result = try await client.translate(
                text: TextSanitizer.sanitizeInput(text), source: detected, target: target,
                formality: nil, glossary: []
            ) { partial in
                Task { @MainActor in self.translation = partial }
            }
            translation = result.text
            phase = .done
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

struct ShareTranslationView: View {
    let state: ShareTranslation
    let close: () -> Void
    @State private var copied = false
    @State private var showSource = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !state.source.isEmpty {
                        DisclosureGroup(isExpanded: $showSource) {
                            Text(state.source)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Text(state.source)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(showSource ? nil : 2)
                        }
                    }
                    switch state.phase {
                    case .needsConsent:
                        APIConsentView(
                            agree: { Task { await state.agreeToSend() } },
                            decline: close)
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    case .waiting:
                        ProgressView()
                    case .translating, .done:
                        Text(state.translation.isEmpty ? " " : state.translation)
                            .font(.title3)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle(state.target == "en" ? "英語に翻訳" : "日本語に翻訳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる", action: close)
                }
                ToolbarItem(placement: .status) {
                    if state.phase == .translating {
                        Label("PLaMo API で翻訳中", systemImage: "cloud")
                            .font(.caption)
                            .symbolEffect(.pulse, options: .repeating)
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        UIPasteboard.general.string = state.translation
                        copied = true
                    } label: {
                        Label(copied ? "コピーしました" : "コピー", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .disabled(state.phase != .done)
                }
            }
            .sensoryFeedback(.success, trigger: copied) { _, now in now }
        }
    }
}
