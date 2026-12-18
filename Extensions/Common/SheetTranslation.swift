import SwiftUI
import UIKit

/// iPhone の拡張 (共有メニューの「Yacool で翻訳」と、選択メニューの「翻訳」) のシートで使う翻訳。
/// 拡張の中では端末内のモデルを動かせない (メモリの上限が小さく、モデルはアプリの中にある) ため、PLaMo API だけを使う。
@MainActor
@Observable
final class SheetTranslation {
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
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed("訳す文章がありません。文章を選んでから、もう一度試してください。")
            return
        }
        source = text
        guard let key = APIKeyStore.load() else {
            phase = .failed("ここからの翻訳には PLaMo API のキーが要ります。Yacool の設定の「PLaMo API」でキーを入力してください。")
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
        guard let key = APIKeyStore.load() else {
            phase = .failed("ここからの翻訳には PLaMo API のキーが要ります。Yacool の設定の「PLaMo API」でキーを入力してください。")
            return
        }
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

struct SheetTranslationView: View {
    let state: SheetTranslation
    let close: () -> Void
    /// 元の文章を訳文で置き換える (呼び出し元が置き換えを許すときだけ渡す)
    var replace: ((String) -> Void)? = nil
    /// 見出しと閉じるボタンをシステムが出すシート (選択メニューの「翻訳」) では、自前のバーを出さない
    var systemChrome = false
    @State private var copied = false
    @State private var showSource = false

    var body: some View {
        if systemChrome {
            ScrollView { content }
        } else {
            NavigationStack {
                ScrollView { content }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("閉じる", action: close)
                        }
                        ToolbarItem(placement: .status) {
                            if state.phase == .translating { translatingLabel }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            copyButton.disabled(state.phase != .done)
                        }
                    }
            }
        }
    }

    private var title: String {
        state.target == "en" ? "英語に翻訳" : "日本語に翻訳"
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if systemChrome {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    if state.phase == .translating { translatingLabel }
                }
            }
            if !state.source.isEmpty {
                // 原文は 2 行まで見せ、押すと全文を開く (開いても同じ文を 2 度出さない)
                Button {
                    withAnimation(.snappy) { showSource.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(state.source)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(showSource ? nil : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showSource ? 180 : 0))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showSource ? "原文を閉じる" : "原文をすべて表示")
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
                if state.phase == .done, systemChrome || replace != nil {
                    HStack(spacing: 12) {
                        if systemChrome {
                            copyButton.buttonStyle(.bordered)
                        }
                        if let replace {
                            Button {
                                replace(state.translation)
                            } label: {
                                Label("置き換える", systemImage: "arrow.left.arrow.right")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .controlSize(.large)
                }
            }
        }
        .padding()
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
    }

    private var translatingLabel: some View {
        Label("PLaMo API で翻訳中", systemImage: "cloud")
            .font(.caption)
            .symbolEffect(.pulse, options: .repeating)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.secondary)
    }

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = state.translation
            copied = true
        } label: {
            Label(copied ? "コピーしました" : "コピー", systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: systemChrome ? .infinity : nil)
        }
    }
}
