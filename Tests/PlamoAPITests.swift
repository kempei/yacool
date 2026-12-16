import Foundation
import Testing
@testable import Yacool

/// PLaMo API の応答の解釈 (ネットワークを使わない)
struct PlamoAPIUnitTests {
    @Test func trialModelSwitchesToStandardAfterTrialPeriod() {
        let before = ISO8601DateFormatter().date(from: "2027-01-31T14:00:00Z")!  // 1/31 23:00 JST
        let after = ISO8601DateFormatter().date(from: "2027-01-31T15:00:00Z")!   // 2/1 0:00 JST
        #expect(PlamoAPIModel.trial.resolved(now: before) == .trial)
        #expect(PlamoAPIModel.trial.resolved(now: after) == .standard)
        #expect(PlamoAPIModel.standard.resolved(now: before) == .standard)
    }

    @Test func errorMessages() {
        #expect(PlamoAPIClient.error(status: 401, body: Data(#"{"message":"Unauthorized"}"#.utf8), retryAfter: nil) == .unauthorized)
        #expect(PlamoAPIClient.error(status: 429, body: Data(), retryAfter: "12") == .rateLimited(retryAfter: 12))
        #expect(PlamoAPIClient.message(from: Data(#"{"error":{"message":"bad target_lang"}}"#.utf8)) == "bad target_lang")
        #expect(PlamoAPIClient.message(from: Data(#"{"detail":"oops"}"#.utf8)) == "oops")
        #expect(PlamoAPIClient.message(from: Data("plain text".utf8)) == "plain text")
    }
}

/// 実際の PLaMo API を使うテスト。リポジトリ直下の .env に PLAMO_API_KEY があるときだけ動く
/// (お試し版のモデルを使うので料金はかからない)。
@Suite(.serialized) struct PlamoAPILiveTests {
    static let apiKey: String? = {
        let env = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".env")
        guard let content = try? String(contentsOf: env, encoding: .utf8) else { return nil }
        for line in content.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "PLAMO_API_KEY" {
                let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }()

    static var available: Bool { apiKey != nil }

    var translator: APITranslator {
        APITranslator(client: PlamoAPIClient(apiKey: Self.apiKey ?? "", model: .trial))
    }

    @Test(.enabled(if: PlamoAPILiveTests.available))
    func reportsUsage() async throws {
        let events = UsageBox()
        let client = PlamoAPIClient(apiKey: Self.apiKey ?? "", model: .trial)
        _ = try await client.translate(
            text: "The lodge sits at the foot of the mountain.", source: "en", target: "ja",
            formality: nil, glossary: [], onPartial: { _ in }, onUsage: { events.append($0) })
        let event = try #require(events.all.first)
        let usage = try #require(event.usage)
        print("[api usage] input \(usage.inputTokens) output \(usage.outputTokens)")
        #expect(usage.inputTokens > 0)
        #expect(usage.outputTokens > 0)
    }

    @Test(.enabled(if: PlamoAPILiveTests.available))
    func keepsLineStructure() async throws {
        let text = "Mountain Lodge Guide\n\nThe lodge sits at the foot of the mountain.\n  - Breakfast is served from 7:00 AM.\n  - Dinner is served from 6:00 PM."
        let partials = PartialCounter()
        let outcome = try await translator.translate(
            TranslationRequest(text: text, source: "en", target: "ja", formality: .polite, glossary: [])
        ) { _ in partials.increment() }
        print("[api en→ja] \(outcome.text.replacingOccurrences(of: "\n", with: "⏎"))")
        #expect(outcome.text.components(separatedBy: "\n").count == text.components(separatedBy: "\n").count)
        #expect(outcome.text.contains("  - "))
        #expect(partials.value > 1)
    }

    @Test(.enabled(if: PlamoAPILiveTests.available))
    func usesGlossaryAndAutoSource() async throws {
        let outcome = try await translator.translate(
            TranslationRequest(text: "オーナーにレビューを依頼してください。", source: nil, target: "en", formality: nil,
                               glossary: [GlossaryEntry(source: "オーナー", target: "assignee")])
        ) { _ in }
        print("[api glossary] \(outcome.text)")
        #expect(outcome.text.lowercased().contains("assignee"))
    }

    @Test(.enabled(if: PlamoAPILiveTests.available))
    func keepsFormattingTagsPerLine() async throws {
        let lines = Segmenter.split("Read the <i1>user guide</i1> first.\n\nThen <i2>restart</i2> the app.")
        let result = try await translator.translate(
            lines: lines,
            request: TranslationRequest(text: "", source: "en", target: "ja", formality: nil, glossary: [])
        ) { _ in }
        print("[api tags] \(result.lines)")
        #expect(result.lines.count == 3)
        #expect(result.lines[0].contains("<i1>") && result.lines[0].contains("</i1>"))
        #expect(result.lines[1].isEmpty)
        #expect(result.lines[2].contains("<i2>") && result.lines[2].contains("</i2>"))
    }

    /// 訳し直しは送らず、変わった行だけを送る (使用量で確かめる)
    @Test(.enabled(if: PlamoAPILiveTests.available))
    func chargesOnlyForNewLines() async throws {
        let events = UsageBox()
        let engine = APITranslator(client: PlamoAPIClient(apiKey: Self.apiKey ?? "", model: .trial), onUsage: { events.append($0) })
        func translate(_ text: String) async throws -> [String] {
            try await engine.translate(
                TranslationRequest(text: text, source: "en", target: "ja", formality: nil, glossary: [])) { _ in }
                .text.components(separatedBy: "\n")
        }
        let body = "The lodge sits at the foot of the mountain.\n\nBreakfast is served from 7:00 AM in the main hall."
        let first = try await translate(body + "\n\nIt is sunny today.")
        #expect(events.all.count == 1)
        #expect(try await translate(body + "\n\nIt is sunny today.") == first)
        #expect(events.all.count == 1)
        let changed = try await translate(body + "\n\nIt is raining today.")
        #expect(changed.dropLast() == first.dropLast())
        #expect(changed.last != first.last)
        #expect(events.all.count == 2)
        #expect(events.all.last?.inputCharacters == "It is raining today.".count)
        print("[api reuse] \(events.all.map { $0.usage?.inputTokens ?? -1 }) \(changed)")
    }

    @Test(.enabled(if: PlamoAPILiveTests.available))
    func rejectsWrongKey() async throws {
        let wrong = APITranslator(client: PlamoAPIClient(apiKey: "invalid-key", model: .trial))
        await #expect(throws: PlamoAPIError.unauthorized) {
            _ = try await wrong.translate(
                TranslationRequest(text: "Hello.", source: "en", target: "ja", formality: nil, glossary: [])
            ) { _ in }
        }
    }
}

private final class PartialCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

private final class UsageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [PlamoUsageEvent] = []
    func append(_ event: PlamoUsageEvent) { lock.lock(); events.append(event); lock.unlock() }
    var all: [PlamoUsageEvent] { lock.lock(); defer { lock.unlock() }; return events }
}

extension PlamoAPILiveTests {
    /// 見本の PDF・Word・PowerPoint を実際の API で訳す (書き出したファイルの場所を出力する)
    @MainActor
    @Test(.enabled(if: PlamoAPILiveTests.available))
    func translatesFilesWithAPI() async throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("YacoolFiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let engine = APITranslator(client: PlamoAPIClient(apiKey: Self.apiKey ?? "", model: .trial))
        for name in ["sample.docx", "sample.pptx", "sample.pdf"] {
            let source = dir.appendingPathComponent(name)
            try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: source)
            let job = FileTranslationJob(source: source, engineKind: .api)
            job.start(engine: engine) { sample in
                TranslationRequest(text: sample, source: "en", target: "ja", formality: nil, glossary: [])
            }
            for _ in 0..<600 where job.isRunning { try await Task.sleep(for: .milliseconds(100)) }
            guard case .done(let output) = job.phase else {
                Issue.record("\(name): \(job.phase)")
                continue
            }
            print("[file translation] \(output.path)")
        }
    }
}
