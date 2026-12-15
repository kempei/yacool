import Foundation
import Testing
@testable import Yacool

/// 長い文章の区画分け
struct ChunkerTests {
    private func paragraph(_ n: Int, length: Int = 300) -> String {
        String(repeating: "Sentence \(n). ", count: length / 13)
    }

    @Test func shortTextIsOneChunk() {
        let chunks = Chunker.plainChunks("Hello.\n\nWorld.")
        #expect(chunks == [Chunker.PlainChunk(text: "Hello.\n\nWorld.", sourceLines: 0..<3)])
    }

    @Test func chunksKeepEveryLineAndStayUnderLimit() {
        let text = (0..<40).map { paragraph($0) }.joined(separator: "\n\n")
        let chunks = Chunker.plainChunks(text)
        #expect(chunks.count > 1)
        let underLimit = chunks.allSatisfy { $0.text.count <= Chunker.chunkChars }
        #expect(underLimit)
        #expect(chunks.map(\.text).joined(separator: "\n") == text)
    }

    @Test func prefersCuttingAfterBlankLine() {
        // 段落 = 3 行 (各 300 文字)。区画は段落の途中ではなく空行の直後で切れる
        let paragraphs = (0..<6).map { n in (0..<3).map { _ in paragraph(n) }.joined(separator: "\n") }
        let chunks = Chunker.plainChunks(paragraphs.joined(separator: "\n\n"))
        for chunk in chunks.dropLast() {
            #expect(chunk.text.hasSuffix("\n"), "空行の直後で切れていない")
        }
    }

    @Test func splitsVeryLongLineAtSentences() {
        let long = "  " + (0..<400).map { "This is sentence \($0)." }.joined(separator: " ")
        let chunks = Chunker.plainChunks("Title\n" + long + "\nEnd")
        #expect(chunks.first?.text == "Title")
        #expect(chunks.last?.text == "End")
        let parts = chunks.dropFirst().dropLast()
        #expect(parts.count > 1)
        #expect(parts.first?.text.hasPrefix("  This is sentence 0.") == true)
        #expect(parts.first?.continuesLine == false)
        let continues = parts.dropFirst().allSatisfy(\.continuesLine)
        let partsUnderLimit = parts.allSatisfy { $0.text.count <= Chunker.chunkChars }
        #expect(continues)
        #expect(partsUnderLimit)
    }

    @Test func blankOnlyLinesProduceNoEmptyRanges() {
        let ranges = Chunker.ranges(Array(repeating: Chunker.Item(length: 0, blank: true), count: 5))
        #expect(ranges == [0..<5])
    }
}

/// 訳した原文を記録し、[原文] の形で返す翻訳器
private actor FakeEngine: TranslationEngine {
    private(set) var requested: [String] = []
    var failNext = false

    func setFailNext() { failNext = true }

    func translate(
        _ request: TranslationRequest,
        onUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> TranslationOutcome {
        requested.append(request.text)
        if failNext {
            failNext = false
            throw PlamoAPIError.rateLimited(retryAfter: 3)
        }
        return TranslationOutcome(text: "[\(request.text)]", failedPieces: 0)
    }

    func translate(
        lines: [Segmenter.Line],
        request: TranslationRequest,
        onUpdate: @escaping @Sendable ([String]) -> Void
    ) async throws -> (lines: [String], failedPieces: Int) {
        requested.append(request.text)
        return (lines.map { $0.pieces.isEmpty ? $0.body : "[\($0.body)]" }, 0)
    }
}

@MainActor
struct TranslationDocumentTests {
    private let longText = (0..<30).map { n in
        String(repeating: "Paragraph \(n) sentence. ", count: 20)
    }.joined(separator: "\n\n")

    private func makeDocument(_ engine: FakeEngine, lazy: Bool) -> TranslationDocument {
        TranslationDocument(
            text: longText, plan: nil,
            request: TranslationRequest(text: longText, source: "en", target: "ja", formality: nil, glossary: []),
            detectedSource: nil, engine: engine, lazy: lazy)
    }

    /// 仕事が途切れるまで待つ
    private func settle(_ document: TranslationDocument) async {
        for _ in 0..<200 where document.isTranslating {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func localTranslatesEverything() async {
        let engine = FakeEngine()
        let document = makeDocument(engine, lazy: false)
        #expect(document.chunks.count > 3)
        document.start()
        await settle(document)
        #expect(document.isComplete)
        #expect(await engine.requested.count == document.chunks.count)
        #expect(document.translatedText.hasPrefix("[Paragraph 0 sentence."))
    }

    @Test func apiTranslatesOnlyVisibleChunksAndPrefetch() async {
        let engine = FakeEngine()
        let document = makeDocument(engine, lazy: true)
        document.start()
        document.appeared(0)
        await settle(document)
        // 表示中の 0 と先読みの 1 だけ
        #expect(await engine.requested.count == 1 + TranslationDocument.prefetchChunks)
        #expect(!document.isComplete)
        // まだ訳していない区画は原文のまま
        #expect(document.translatedText.contains(document.chunks.last!.source))

        // 途中までスクロールすると、そこと少し先だけを訳す
        document.disappeared(0)
        document.appeared(3)
        await settle(document)
        let requested = await engine.requested
        #expect(requested.count == 4)
        #expect(requested.last == document.chunks[4].source)
        #expect(document.results[2].status == .pending)

        document.translateAll()
        await settle(document)
        #expect(document.isComplete)
        #expect(await engine.requested.count == document.chunks.count)
    }

    @Test func apiErrorStopsFurtherRequests() async {
        let engine = FakeEngine()
        await engine.setFailNext()
        let document = makeDocument(engine, lazy: true)
        document.start()
        await settle(document)
        #expect(document.errorMessage != nil)
        document.appeared(5)
        await settle(document)
        #expect(await engine.requested.count == 1)
    }

    @Test func reusesFinishedChunksWhenOnlyEndChanges() async {
        let engine = FakeEngine()
        let first = makeDocument(engine, lazy: false)
        first.start()
        await settle(first)
        let edited = longText + " More."
        let second = TranslationDocument(
            text: edited, plan: nil,
            request: TranslationRequest(text: edited, source: "en", target: "ja", formality: nil, glossary: []),
            detectedSource: nil, engine: engine, lazy: false, reusing: first)
        let reused = second.results.dropLast().allSatisfy { $0.status == .done }
        #expect(reused)
        #expect(second.results.last?.status == .pending)
    }
}

/// 左右の同期スクロールの位置の変換
@MainActor
struct ScrollSyncTests {
    @Test func rowsFollowSourceLines() async {
        let engine = FakeEngine()
        let text = "First line.\n\nSecond line.\nThird line."
        let document = TranslationDocument(
            text: text, plan: nil,
            request: TranslationRequest(text: text, source: "en", target: "ja", formality: nil, glossary: []),
            detectedSource: nil, engine: engine, lazy: false)
        // 未翻訳でも原文の行ごとに並ぶ
        let pending = document.rows(for: 0)
        #expect(pending.map(\.sourceLines) == [0..<1, 1..<2, 2..<3, 3..<4])
        let allPending = pending.allSatisfy { !$0.translated }
        #expect(allPending)
        document.start()
        for _ in 0..<200 where document.isTranslating { try? await Task.sleep(for: .milliseconds(5)) }
        // FakeEngine は全体を [ ] で囲むだけなので行の数は保たれる
        let done = document.rows(for: 0)
        #expect(done.count == 4)
        #expect(done.first?.text == "[First line.")
        let allDone = done.allSatisfy(\.translated)
        #expect(allDone)
    }

    @Test func splitLongLineRowsCoverPartsOfOneLine() {
        let long = (0..<400).map { "Sentence \($0)." }.joined(separator: " ")
        let chunks = Chunker.plainChunks("Intro\n" + long)
        #expect(chunks.first?.sourceLines == 0..<1)
        let parts = chunks.dropFirst()
        #expect(parts.first?.sourceLines.lowerBound == 1)
        #expect(parts.last?.sourceLines.upperBound == 2)
    }

    @Test func convertsBetweenTargetYAndSourceLine() {
        let sync = ScrollSync()
        // 区画 0 は 16〜66 (原文 0 行目)、区画 1 は 66〜166 (原文 1〜3 行目、行はまだ測っていない)
        sync.configure([(0..<1, 10), (1..<3, 20)])
        sync.setChunk(0, top: 16, height: 50)
        sync.setChunk(1, top: 66, height: 100)
        #expect(sync.sourceLine(atTargetY: 41) == 0.5)
        #expect(sync.sourceLine(atTargetY: 116) == 2)
        #expect(sync.targetY(for: 0.5) == 41)
        #expect(sync.targetY(for: 2) == 116)
        // 上の余白どうし、最後より先
        #expect(sync.sourceLine(atTargetY: 8) == -0.5)
        #expect(sync.targetY(for: -0.5) == 8)
        #expect(sync.targetY(for: 10) == 166)
        // 下の余白 (166〜182) どうしを合わせる
        sync.targetDidScroll(top: 0, viewport: 100, content: 182)
        #expect(sync.sourceLine(atTargetY: 174) == 3.5)
        #expect(sync.targetY(for: 3.5) == 174)
        #expect(sync.targetY(for: 10) == 182)

        // 行を測ると行ごとに合わせる: 1 行目は 0〜80、2 行目は 80〜100
        sync.setRow(chunk: 1, id: "a", frame: .init(top: 0, height: 80, lines: 1..<2))
        sync.setRow(chunk: 1, id: "b", frame: .init(top: 80, height: 20, lines: 2..<3))
        #expect(sync.targetY(for: 2.5) == 156)
        #expect(sync.sourceLine(atTargetY: 106) == 1.5)
    }

    @Test func estimatesChunksNotYetDrawn() {
        let sync = ScrollSync()
        // 区画 0 だけ測った (100 文字で 50)。区画 1・2 は 1 文字 0.5 で見積もる
        sync.configure([(0..<1, 100), (1..<2, 200), (2..<3, 100)])
        sync.setChunk(0, top: 16, height: 50)
        #expect(sync.targetY(for: 1) == 66)
        #expect(sync.targetY(for: 2) == 166)
        #expect(sync.targetY(for: 2.5) == 191)
        // 区画 2 を描いたら、そこを基準に上の区画の位置も決まる
        sync.setChunk(2, top: 200, height: 40)
        #expect(sync.targetY(for: 2) == 200)
    }

    @Test func manyRowsStayFast() {
        let sync = ScrollSync()
        let chunkCount = 300, rowsPerChunk = 25
        sync.configure((0..<chunkCount).map { c in
            (Double(c * rowsPerChunk)..<Double((c + 1) * rowsPerChunk), 2000)
        })
        let start = ContinuousClock.now
        var top: CGFloat = 16
        for c in 0..<chunkCount {
            for r in 0..<rowsPerChunk {
                let line = Double(c * rowsPerChunk + r)
                sync.setRow(chunk: c, id: "\(c)-\(r)", frame: .init(top: CGFloat(r) * 30, height: 30, lines: line..<(line + 1)))
            }
            sync.setChunk(c, top: top, height: CGFloat(rowsPerChunk) * 30)
            _ = sync.targetY(for: Double(c * rowsPerChunk))
            top += CGFloat(rowsPerChunk) * 30
        }
        for i in 0..<5000 { _ = sync.sourceLine(atTargetY: CGFloat(i * 40)) }
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(sync.targetY(for: 7500) == 225_016)
    }

    @Test func anchorMovesFromTopEdgeToBottomEdge() {
        // 内容 1000、画面 200: いちばん上では画面の上端、いちばん下 (800) では画面の下端 (1000)
        #expect(ScrollSync.anchor(offset: 0, viewport: 200, content: 1000) == 0)
        #expect(ScrollSync.anchor(offset: 800, viewport: 200, content: 1000) == 1000)
        #expect(ScrollSync.anchor(offset: 400, viewport: 200, content: 1000) == 500)
        #expect(ScrollSync.offset(forAnchor: 500, viewport: 200, content: 1000) == 400)
        // 長さの違う側でも、最後どうし・最初どうしが合う
        let end = ScrollSync.anchor(offset: 800, viewport: 200, content: 1000) / 1000
        #expect(ScrollSync.offset(forAnchor: end * 3000, viewport: 200, content: 3000) == 2800)
        // スクロールできないほど短いとき
        #expect(ScrollSync.anchor(offset: 0, viewport: 200, content: 150) == 0)
        #expect(ScrollSync.offset(forAnchor: 100, viewport: 200, content: 150) == 0)
    }
}
