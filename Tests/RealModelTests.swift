import Foundation
import Testing
@testable import Yaku

/// 実モデルでの翻訳テスト。アプリのコンテナにモデルがダウンロード済みのときだけ動く。
@Suite(.serialized) struct RealModelTests {
    static let modelURL: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Models/\(ModelCatalog.plamo08B.fileName)")
    }()

    static var available: Bool { FileManager.default.fileExists(atPath: modelURL.path) }

    @Test(.enabled(if: RealModelTests.available))
    func translatesBothDirections() async throws {
        let engine = try LlamaEngine(modelPath: Self.modelURL.path, contextTokens: 2048)
        let translator = Translator(engine: engine, model: ModelCatalog.plamo08B)

        let cases: [(String, String, String)] = [
            ("en", "ja", "The quick brown fox jumps over the lazy dog."),
            ("ja", "en", "吾輩は猫である。名前はまだ無い。"),
            ("en", "ja", "First paragraph.\n\nSecond paragraph with more words in it."),
        ]
        for (source, target, text) in cases {
            let start = Date()
            let outcome = try await translator.translate(
                TranslationRequest(text: text, source: source, target: target, formality: nil, glossary: [])
            ) { _ in }
            print("[\(source)→\(target)] \(String(format: "%.2f", Date().timeIntervalSince(start)))s: \(outcome.text.replacingOccurrences(of: "\n", with: "⏎"))")
            #expect(outcome.failedPieces == 0)
            #expect(!outcome.text.isEmpty)
            #expect(!outcome.text.contains("<|plamo"))
            #expect(outcome.text.components(separatedBy: "\n").count == text.components(separatedBy: "\n").count)
        }

        let polite = try await translator.translate(
            TranslationRequest(text: "I will go to school tomorrow.", source: "en", target: "ja", formality: .plain, glossary: [])
        ) { _ in }
        print("[plain] \(polite.text)")

        let glossary = try await translator.translate(
            TranslationRequest(text: "Sakutto is a browser extension.", source: "en", target: "ja", formality: nil,
                               glossary: [GlossaryEntry(source: "Sakutto", target: "さくっと")])
        ) { _ in }
        // 0.8B は用語集に従わないことがあるので、壊れていないことだけ確認する
        print("[glossary] \(glossary.text)")
        #expect(glossary.failedPieces == 0)
    }

    @Test(.enabled(if: RealModelTests.available))
    func keepsInlineFormattingTags() async throws {
        let engine = try LlamaEngine(modelPath: Self.modelURL.path, contextTokens: 2048)
        let translator = Translator(engine: engine, model: ModelCatalog.plamo08B)
        let cases: [(String, String, String)] = [
            ("en", "ja", "The <i1>quick</i1> brown fox jumps over the <i2>lazy dog</i2>."),
            ("en", "ja", "Read the <i1>installation guide</i1> before you start, and check <i2>the FAQ</i2> if anything fails."),
            ("en", "ja", "Use <i1>git commit</i1> to save your changes."),
            ("ja", "en", "<i1>重要:</i1> 設定は<i2>自動的に</i2>保存されます。"),
        ]
        var valid = 0
        for (source, target, text) in cases {
            let lines = [Segmenter.Line(leading: "", body: text, pieces: [text])]
            let result = try await translator.translate(
                lines: lines,
                request: TranslationRequest(text: text, source: source, target: target, formality: nil, glossary: [])
            ) { _ in }
            let output = result.lines[0]
            let kept = !PlaceholderTags.ids(in: output).isEmpty
            if kept { valid += 1 }
            print("[tags \(kept ? "kept" : "flattened")] \(output)")
            #expect(result.failedPieces == 0)
            #expect(PlaceholderTags.parse(output, known: PlaceholderTags.ids(in: text)) != nil)
        }
        print("[tags] kept \(valid)/\(cases.count)")
    }
}
