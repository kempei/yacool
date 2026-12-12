import Foundation
import Testing
@testable import Yaku

/// 0.8B と 2B で文体指定・用語集がどれだけ効くかを比べる調査用テスト。
/// 時間がかかるので通常は動かさない。実行するとき:
///   TEST_RUNNER_YAKU_PROBE=1 xcodebuild ... test -only-testing:YakuTests/StyleGlossaryProbe
@Suite(.serialized) struct StyleGlossaryProbe {
    static var enabled: Bool { ProcessInfo.processInfo.environment["YAKU_PROBE"] != nil }

    static func modelURL(_ entry: ModelEntry) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models/\(entry.fileName)")
    }

    static let styleSources = [
        "This system is convenient.",
        "I will go to school tomorrow.",
        "This method is faster than the previous one.",
        "Please check the results and let me know.",
        "The weather is nice today.",
        "We released a new version of the app last week.",
        "If the download fails, the app retries automatically.",
        "I think this book is very interesting.",
    ]

    struct GlossaryCase {
        let source: String
        let src: String
        let tgt: String
        let glossary: [(String, String)]
    }

    static let glossaryCases: [GlossaryCase] = [
        .init(source: "Sakutto is a browser extension.", src: "en", tgt: "ja", glossary: [("Sakutto", "さくっと")]),
        .init(source: "Our product, Yaku, translates text offline.", src: "en", tgt: "ja", glossary: [("Yaku", "ヤク")]),
        .init(source: "Open the dashboard and click Deploy.", src: "en", tgt: "ja", glossary: [("dashboard", "管理画面"), ("Deploy", "公開")]),
        .init(source: "The kernel scheduler assigns tasks to cores.", src: "en", tgt: "ja", glossary: [("kernel", "核心部")]),
        .init(source: "Save the file before closing the window.", src: "en", tgt: "ja", glossary: [("file", "書類")]),
        .init(source: "プロジェクトの管理画面を開いてください。", src: "ja", tgt: "en", glossary: [("管理画面", "dashboard"), ("プロジェクト", "project")]),
        .init(source: "設定画面からモデルを切り替えられます。", src: "ja", tgt: "en", glossary: [("モデル", "engine")]),
        .init(source: "この機能は端末内で完結します。", src: "ja", tgt: "en", glossary: [("端末", "handset")]),
    ]

    /// 文末が です・ます調か
    static func isPolite(_ text: String) -> Bool {
        let sentences = text.split(whereSeparator: { "。！？!?".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let last = sentences.last else { return false }
        return ["です", "ます", "ました", "ません", "でした", "ください", "ましょう", "でしょう"].contains { last.hasSuffix($0) }
    }

    func run(_ entry: ModelEntry) async throws -> String {
        let url = Self.modelURL(entry)
        guard FileManager.default.fileExists(atPath: url.path) else { return "\(entry.displayName): モデル未取得\n" }
        let engine = try LlamaEngine(modelPath: url.path, contextTokens: entry.contextTokens)
        let translator = Translator(engine: engine, model: entry)
        var report = "## \(entry.displayName)\n\n### 文体\n\n| 原文 | plain | polite |\n| --- | --- | --- |\n"
        var plainOK = 0, politeOK = 0
        let started = Date()
        for source in Self.styleSources {
            var cells: [String] = []
            for form in [Formality.plain, .polite] {
                let out = try await translator.translate(
                    TranslationRequest(text: source, source: "en", target: "ja", formality: form, glossary: [])) { _ in }
                let polite = Self.isPolite(out.text)
                let ok = (form == .plain) ? !polite : polite
                if ok { if form == .plain { plainOK += 1 } else { politeOK += 1 } }
                cells.append("\(ok ? "✅" : "❌") \(out.text)")
            }
            report += "| \(source) | \(cells[0]) | \(cells[1]) |\n"
        }
        report += "\nplain 指定どおり: \(plainOK)/\(Self.styleSources.count)、polite 指定どおり: \(politeOK)/\(Self.styleSources.count)\n"

        report += "\n### 用語集\n\n| 原文 | 用語 | 用語集なし | 用語集あり |\n| --- | --- | --- | --- |\n"
        var glossaryOK = 0, baselineHit = 0
        for c in Self.glossaryCases {
            let entries = c.glossary.map { GlossaryEntry(source: $0.0, target: $0.1) }
            let without = try await translator.translate(
                TranslationRequest(text: c.source, source: c.src, target: c.tgt, formality: nil, glossary: [])) { _ in }
            let with = try await translator.translate(
                TranslationRequest(text: c.source, source: c.src, target: c.tgt, formality: nil, glossary: entries)) { _ in }
            let hit = c.glossary.allSatisfy { with.text.localizedCaseInsensitiveContains($0.1) }
            let base = c.glossary.allSatisfy { without.text.localizedCaseInsensitiveContains($0.1) }
            if hit { glossaryOK += 1 }
            if base { baselineHit += 1 }
            let terms = c.glossary.map { "\($0.0)→\($0.1)" }.joined(separator: ", ")
            report += "| \(c.source) | \(terms) | \(without.text) | \(hit ? "✅" : "❌") \(with.text) |\n"
        }
        report += "\n用語集どおり: \(glossaryOK)/\(Self.glossaryCases.count) (用語集なしでも偶然一致: \(baselineHit))\n"
        report += String(format: "\n所要時間: %.1f 秒\n\n", Date().timeIntervalSince(started))
        return report
    }

    @Test(.enabled(if: StyleGlossaryProbe.enabled), .timeLimit(.minutes(20)))
    func compareModels() async throws {
        var report = ""
        for entry in [ModelCatalog.plamo08B, ModelCatalog.plamo2B] {
            report += try await run(entry)
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("style-glossary-probe.md")
        try report.write(to: out, atomically: true, encoding: .utf8)
        print("PROBE_REPORT \(out.path)")
        print(report)
    }
}
