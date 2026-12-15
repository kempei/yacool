import SwiftUI

/// 区画に分けた訳文を表示する。ScrollView の中に置く。
/// 区画が画面に入ったことを TranslationDocument に伝え、API ならそこ (と少し先) だけを訳させる。
/// まだ訳していない区画は原文を薄く表示する。
struct TranslationDocumentView: View {
    let document: TranslationDocument
    var fontSize: CGFloat = 20
    /// 訳文をぼけた状態から順に出すか (クイック翻訳)
    var reveals = false
    /// 出し始めるのを待つか (パネルが現れるまで)
    var revealHeld = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(document.chunks) { chunk in
                chunkView(chunk.id)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onAppear { document.appeared(chunk.id) }
                    .onDisappear { document.disappeared(chunk.id) }
            }
        }
    }

    @ViewBuilder
    private func chunkView(_ index: Int) -> some View {
        let translated = document.hasOutput(index)
        Group {
            if reveals, translated {
                let rich = document.displayRich(index)
                let plain = document.displayText(index)
                RevealingText(
                    text: rich.map { Text($0) } ?? Text(plain).font(.system(size: fontSize)),
                    count: rich?.characters.count ?? plain.count,
                    finished: document.results[index].status == .done,
                    held: revealHeld)
            } else if let rich = document.displayRich(index) {
                Text(rich)
                    .textSelection(.enabled)
            } else {
                Text(document.displayText(index))
                    .font(.system(size: fontSize))
                    .textSelection(.enabled)
            }
        }
        .foregroundStyle(translated ? .primary : .tertiary)
        .accessibilityHint(translated ? "" : "まだ翻訳していない原文")
    }
}

/// API で表示していない部分を残しているときの案内と「すべて翻訳」ボタン
struct RemainingChunksNote: View {
    let document: TranslationDocument

    var body: some View {
        if document.lazy, !document.isComplete, !document.isTranslating, document.errorMessage == nil {
            HStack(spacing: 6) {
                Image(systemName: "eye")
                Text("続きは表示したときに翻訳します")
                Button("すべて翻訳") { document.translateAll() }
                    .buttonStyle(.borderless)
                    .help("表示していない部分も含めて、残り \(document.remainingChunks) 区画を API で翻訳します")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
