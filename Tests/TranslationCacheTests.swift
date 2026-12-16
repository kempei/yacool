import Foundation
import Testing
@testable import Yacool

/// 送られた文章を記録し、行ごとに [原文] を返す偽の PLaMo API
private final class FakeAPI: URLProtocol, @unchecked Sendable {
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var _sent: [String] = []
        private var _dropsLine = false
        private var _delay: TimeInterval = 0
        var sent: [String] { lock.withLock { _sent } }
        /// 行の数がずれた訳文を返す
        var dropsLine: Bool { get { lock.withLock { _dropsLine } } set { lock.withLock { _dropsLine = newValue } } }
        var delay: TimeInterval { get { lock.withLock { _delay } } set { lock.withLock { _delay = newValue } } }
        func append(_ text: String) { lock.withLock { _sent.append(text) } }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var states: [String: State] = [:]

    /// テストごとに別の API キーを付けて、並んで動いても混ざらないようにする
    static func make(cache: TranslationCache = TranslationCache()) -> (APITranslator, State) {
        let id = UUID().uuidString
        let state = State()
        lock.withLock { states[id] = state }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeAPI.self]
        let client = PlamoAPIClient(apiKey: id, model: .standard, session: URLSession(configuration: configuration))
        return (APITranslator(client: client, cache: cache), state)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
        guard let state = Self.lock.withLock({ Self.states[id] }), let stream = request.httpBodyStream else { return }
        stream.open()
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(buffer, count: count) }
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        let text = (json?["messages"] as? [[String: Any]])?.first?["content"] as? String ?? ""
        state.append(text)
        Thread.sleep(forTimeInterval: state.delay)
        var lines = text.components(separatedBy: "\n").map { $0.isEmpty ? "" : "[\($0)]" }
        if state.dropsLine { lines.removeLast() }
        let chunk: [String: Any] = ["choices": [["delta": ["content": lines.joined(separator: "\n")]]]]
        let data = Data("data: ".utf8) + (try! JSONSerialization.data(withJSONObject: chunk)) + Data("\n\ndata: [DONE]\n\n".utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Date(timeIntervalSince1970: 0)
    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
    var now: Date { lock.withLock { date } }
}

struct TranslationCacheTests {
    @Test func expiresAnHourAfterLastUse() {
        let clock = Clock()
        let cache = TranslationCache(now: { clock.now })
        cache.store("訳", for: "a")
        clock.advance(50 * 60)
        #expect(cache["a"] == "訳")
        clock.advance(50 * 60)
        #expect(cache["a"] == "訳", "使うたびに期限を延ばす")
        clock.advance(60 * 60)
        #expect(cache["a"] == nil)
        cache.store("訳", for: "b")
        clock.advance(60 * 60)
        cache.purge()
        #expect(cache.count == 0)
    }

    @Test func dropsLeastRecentlyUsedWhenFull() {
        let clock = Clock()
        let cache = TranslationCache(capacity: 40, now: { clock.now })
        for key in ["a", "b", "c", "d"] {
            cache.store("123456789", for: key)
            clock.advance(1)
        }
        _ = cache["a"]
        clock.advance(1)
        cache.store("123456789", for: "e")
        #expect(cache["a"] != nil)
        #expect(cache["b"] == nil)
        #expect(cache["e"] != nil)
    }
}

struct APIReuseTests {
    private func translate(_ engine: APITranslator, _ text: String, target: String = "ja", glossary: [GlossaryEntry] = []) async throws -> String {
        try await engine.translate(
            TranslationRequest(text: text, source: "en", target: target, formality: nil, glossary: glossary)) { _ in }.text
    }

    @Test func doesNotSendTheSameTextTwice() async throws {
        let (engine, api) = FakeAPI.make()
        let text = "First paragraph.\n\nSecond paragraph."
        let first = try await translate(engine, text)
        let second = try await translate(engine, text)
        #expect(first == "[First paragraph.]\n\n[Second paragraph.]")
        #expect(second == first)
        #expect(api.sent == [text])
    }

    @Test func sendsOnlyChangedLines() async throws {
        let (engine, api) = FakeAPI.make()
        _ = try await translate(engine, "Ad one.\n\nBody A.\n\nBody B.\n\nUpdated at 10:00.")
        let next = try await translate(engine, "Ad two.\n\nBody A.\n\nBody B.\n\nUpdated at 10:05.")
        #expect(next == "[Ad two.]\n\n[Body A.]\n\n[Body B.]\n\n[Updated at 10:05.]")
        #expect(api.sent.last == "Ad two.\n\nUpdated at 10:05.")
    }

    @Test func reusesPartOfAPage() async throws {
        let (engine, api) = FakeAPI.make()
        _ = try await translate(engine, "One.\nTwo.\nThree.")
        #expect(try await translate(engine, "Two.") == "[Two.]")
        #expect(try await translate(engine, "Three.\nOne.") == "[Three.]\n[One.]")
        #expect(api.sent.count == 1)
    }

    /// 文が次の行に続いているときは、片方だけ変わっても両方を送り直す
    @Test func resendsLinesOfABrokenSentenceTogether() async throws {
        let (engine, api) = FakeAPI.make()
        _ = try await translate(engine, "Intro.\nThe yak walks\nup the hill.\nEnd.")
        _ = try await translate(engine, "Intro.\nThe yak walks\ndown the hill.\nEnd.")
        #expect(api.sent.last == "The yak walks\ndown the hill.")
    }

    @Test func sendsWholeTextWhenLinesDoNotMatch() async throws {
        let (engine, api) = FakeAPI.make()
        _ = try await translate(engine, "One.\nTwo.")
        api.dropsLine = true
        let text = "One.\nThree.\nFour."
        _ = try await translate(engine, text)
        #expect(api.sent == ["One.\nTwo.", "Three.\nFour.", text])
        // ずれた訳文は行ごとには覚えない
        api.dropsLine = false
        _ = try await translate(engine, "Four.")
        #expect(api.sent.last == "Four.")
    }

    @Test func keepsConditionsApart() async throws {
        let (engine, api) = FakeAPI.make()
        _ = try await translate(engine, "Ask the owner.")
        _ = try await translate(engine, "Ask the owner.", target: "fr")
        _ = try await translate(engine, "Ask the owner.", glossary: [GlossaryEntry(source: "owner", target: "担当")])
        #expect(api.sent.count == 3)
    }

    @Test func sharesCacheAcrossTranslators() async throws {
        let cache = TranslationCache()
        let (first, _) = FakeAPI.make(cache: cache)
        let (second, api) = FakeAPI.make(cache: cache)
        _ = try await translate(first, "Hello there.")
        _ = try await translate(second, "Hello there.")
        #expect(api.sent.isEmpty)
    }

    @Test func joinsARequestInFlight() async throws {
        let (engine, api) = FakeAPI.make()
        api.delay = 0.3
        async let first = translate(engine, "Hello there.")
        async let second = translate(engine, "Hello there.")
        #expect(try await first == "[Hello there.]")
        #expect(try await second == "[Hello there.]")
        #expect(api.sent.count == 1)
    }

    /// 同じ文章を待っていた側は、送った側が止められたら自分で送る
    @Test func retriesWhenTheSenderIsCancelled() async throws {
        let (engine, api) = FakeAPI.make()
        api.delay = 0.4
        let first = Task { try await translate(engine, "Hello there.") }
        while api.sent.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let second = Task { try await translate(engine, "Hello there.") }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        #expect(try await second.value == "[Hello there.]")
        #expect(api.sent.count == 2)
    }

    /// 訳している途中で閉じても、送った分は受け取って次に使う。まだ送っていない区画は送らない
    @MainActor
    @Test func closedDocumentFinishesOnlyTheSentChunk() async throws {
        let (engine, api) = FakeAPI.make()
        api.delay = 0.3
        let text = (0..<30).map { "Paragraph \($0). " + String(repeating: "Words go here. ", count: 20) }.joined(separator: "\n\n")
        func open() -> TranslationDocument {
            TranslationDocument(
                text: text, plan: nil,
                request: TranslationRequest(text: text, source: "en", target: "ja", formality: nil, glossary: []),
                detectedSource: nil, engine: engine, lazy: true)
        }
        let document = open()
        document.start()
        while api.sent.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        document.close()
        let reopened = open()
        reopened.start()
        while !reopened.hasOutput(0) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(api.sent.filter { $0 == document.chunks[0].source }.count == 1)
        reopened.cancel()
        try await Task.sleep(for: .milliseconds(500))
        #expect(api.sent.count <= 2)
    }
}

#if os(macOS)
@MainActor
struct ReopenTests {
    private func screen(_ source: ScreenText.Source, title: String = "Page") -> ScreenText {
        ScreenText(text: "Text.", source: source, appName: "Safari", windowTitle: title)
    }

    @Test func restoresSelectionLostByTheClosingClick() {
        let closed = screen(.selection)
        #expect(QuickTranslator.restores(closed, insteadOf: screen(.webContent), after: .seconds(3)))
        #expect(!QuickTranslator.restores(closed, insteadOf: screen(.webContent), after: .seconds(11)))
        #expect(!QuickTranslator.restores(closed, insteadOf: screen(.webContent, title: "Other"), after: .seconds(3)))
        #expect(!QuickTranslator.restores(closed, insteadOf: screen(.selection), after: .seconds(3)))
        #expect(!QuickTranslator.restores(screen(.webContent), insteadOf: screen(.webContent), after: .seconds(3)))
    }
}
#endif
