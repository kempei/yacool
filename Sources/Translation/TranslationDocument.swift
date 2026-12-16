import Foundation
import Observation

/// 長い文章を区画に分けて訳す。文字数の上限はない。
/// - 端末内のモデル: 全部の区画を順に訳す (表示している区画を先に訳す)
/// - API (lazy): 表示している区画と、その少し先 (先読み) だけを訳す。見ていない部分に料金をかけない
@MainActor
@Observable
final class TranslationDocument {
    struct Chunk: Identifiable, Sendable {
        let id: Int
        /// 送る原文 (書式付きなら印入りの本文を改行でつないだもの)
        let source: String
        /// 書式付きのとき、RichPlan の行の範囲
        let lineRange: Range<Int>?
        /// 前の区画と同じ行の続き (長すぎる行を分けたもの)
        let continuesLine: Bool
        let translatable: Bool
        /// 原文の何行目から何行目までか (左右の同期スクロール用)
        let sourceLines: Range<Double>
    }

    /// 訳文の表示の 1 行分。原文の対応する行の範囲を持つ (左右の同期スクロール用)
    struct Row: Identifiable {
        let id: String
        let chunk: Int
        let sourceLines: Range<Double>
        let text: String
        let rich: AttributedString?
        let translated: Bool
    }

    enum Status: Equatable, Sendable {
        case pending
        case translating
        case done
    }

    /// 区画ごとの訳文。区画ごとに別のオブジェクトにして、訳文が流れ込んだ区画の表示だけを作り直させる
    @MainActor
    @Observable
    final class Result {
        var status: Status
        /// 書式なしの訳文 (途中経過を含む)
        var text: String
        /// 書式付きの訳文の行 (途中経過を含む)
        var lines: [String]
        var failedPieces: Int

        init(status: Status = .pending, text: String = "", lines: [String] = [], failedPieces: Int = 0) {
            self.status = status
            self.text = text
            self.lines = lines
            self.failedPieces = failedPieces
        }

        func copy() -> Result {
            Result(status: status, text: text, lines: lines, failedPieces: failedPieces)
        }
    }

    /// 表示している区画の何区画先まで先読みするか
    static let prefetchChunks = 1

    let chunks: [Chunk]
    let plan: RichPlan?
    let request: TranslationRequest
    let detectedSource: String?
    /// 表示している部分だけを訳すか (API)
    let lazy: Bool
    let results: [Result]
    private(set) var errorMessage: String?

    private let engine: any TranslationEngine
    private let richLines: [Segmenter.Line]
    private var visible: Set<Int> = []
    private var wantsAll = false
    private var cancelled = false
    private var worker: Task<Void, Never>?

    init(
        text: String,
        plan: RichPlan?,
        request: TranslationRequest,
        detectedSource: String?,
        engine: any TranslationEngine,
        lazy: Bool,
        reusing previous: TranslationDocument? = nil
    ) {
        self.plan = plan
        self.request = request
        self.detectedSource = detectedSource
        self.engine = engine
        self.lazy = lazy

        var chunks: [Chunk] = []
        let lines = plan?.segmenterLines ?? []
        richLines = lines
        if plan != nil {
            for range in Chunker.lineRanges(lines) {
                chunks.append(Chunk(
                    id: chunks.count,
                    source: lines[range].map(\.body).joined(separator: "\n"),
                    lineRange: range,
                    continuesLine: false,
                    translatable: lines[range].contains { !$0.pieces.isEmpty },
                    sourceLines: Double(range.lowerBound)..<Double(range.upperBound)))
            }
        } else {
            for chunk in Chunker.plainChunks(text) {
                chunks.append(Chunk(
                    id: chunks.count,
                    source: chunk.text,
                    lineRange: nil,
                    continuesLine: chunk.continuesLine,
                    translatable: TextSanitizer.hasTranslatableText(chunk.text),
                    sourceLines: chunk.sourceLines))
            }
        }
        self.chunks = chunks

        // 訳すものがない区画は原文のまま。前の結果と同じ条件・同じ原文の区画は訳し直さない
        let reusable = previous.flatMap { previous -> [String: Result]? in
            guard previous.engine === engine, previous.plan == nil && plan == nil || previous.plan != nil && plan != nil,
                  previous.request.withoutText == request.withoutText else { return nil }
            var map: [String: Result] = [:]
            for (chunk, result) in zip(previous.chunks, previous.results) where result.status == .done {
                map[chunk.source] = result
            }
            return map
        } ?? [:]
        results = chunks.map { chunk in
            if let reused = reusable[chunk.source] { return reused.copy() }
            guard !chunk.translatable else { return Result() }
            return Result(status: .done, text: chunk.source,
                          lines: chunk.lineRange.map { range in lines[range].map { $0.leading + $0.body } } ?? [])
        }
    }

    // MARK: - 状態

    var isTranslating: Bool { worker != nil }
    var isComplete: Bool { results.allSatisfy { $0.status == .done } }
    /// まだ訳していない区画の数
    var remainingChunks: Int { results.filter { $0.status != .done }.count }
    var failedPieces: Int { results.reduce(0) { $0 + $1.failedPieces } }

    /// 区画を訳文として表示できるか (訳し終えたか、途中経過がある)
    func hasOutput(_ index: Int) -> Bool {
        let result = results[index]
        switch result.status {
        case .done: return true
        case .pending: return false
        case .translating:
            return plan == nil ? !result.text.isEmpty : result.lines.contains { !$0.isEmpty }
        }
    }

    /// 表示用の書式なしの文字列 (まだ訳していない区画は原文)
    func displayText(_ index: Int) -> String {
        hasOutput(index) ? results[index].text : chunks[index].source
    }

    /// 表示用の書式付きの文字列 (まだ訳していない区画は原文)
    func displayRich(_ index: Int) -> AttributedString? {
        guard let plan, let range = chunks[index].lineRange else { return nil }
        return plan.render(displayLines(index), lines: range)
    }

    /// 区画を行ごとに分けた表示。訳文の行の数が原文とそろっていれば 1 行ずつ、
    /// そろっていなければ (生成途中など) 区画全体を 1 つにする
    func rows(for index: Int) -> [Row] {
        let chunk = chunks[index]
        let translated = hasOutput(index)
        let span = chunk.sourceLines
        if let plan, let range = chunk.lineRange {
            let lines = displayLines(index)
            if lines.count == range.count {
                return zip(range, lines).map { line, text in
                    Row(id: "\(index)-\(line)", chunk: index, sourceLines: Double(line)..<Double(line + 1),
                        text: text, rich: plan.render([text], lines: line..<(line + 1)), translated: translated)
                }
            }
            return [Row(id: "\(index)", chunk: index, sourceLines: span, text: "",
                        rich: plan.render(lines, lines: range), translated: translated)]
        }
        let text = displayText(index)
        let lines = text.components(separatedBy: "\n")
        let expected = Int(span.upperBound.rounded(.up)) - Int(span.lowerBound)
        if !chunk.continuesLine, span.lowerBound == span.lowerBound.rounded(), lines.count == expected, expected > 1 {
            let first = Int(span.lowerBound)
            return lines.enumerated().map { offset, line in
                let number = Double(first + offset)
                return Row(id: "\(index)-\(offset)", chunk: index, sourceLines: number..<(number + 1),
                           text: line, rich: nil, translated: translated)
            }
        }
        return [Row(id: "\(index)", chunk: index, sourceLines: span, text: text, rich: nil, translated: translated)]
    }

    private func displayLines(_ index: Int) -> [String] {
        guard let range = chunks[index].lineRange else { return [] }
        if hasOutput(index) { return results[index].lines }
        return richLines[range].map { $0.leading + $0.body }
    }

    /// 全体の訳文 (コピー・入れ替え用。まだ訳していない区画は原文のまま)
    var translatedText: String {
        if let plan {
            return String(plan.render(allLines).characters)
        }
        var text = ""
        let joiner = Segmenter.joiner(forTarget: request.target)
        for index in chunks.indices {
            if index > 0 { text += chunks[index].continuesLine ? joiner : "\n" }
            text += results[index].status == .done ? results[index].text : chunks[index].source
        }
        return text
    }

    /// 書式付きの全体の訳文の行 (まだ訳していない区画は原文)
    var allLines: [String] {
        chunks.indices.flatMap { index -> [String] in
            guard let range = chunks[index].lineRange else { return [] }
            return results[index].status == .done ? results[index].lines : richLines[range].map { $0.leading + $0.body }
        }
    }

    // MARK: - 操作

    /// 翻訳を始める (lazy なら、表示された区画から訳す)
    func start() {
        pump()
    }

    /// 区画が画面に入った
    func appeared(_ index: Int) {
        visible.insert(index)
        pump()
    }

    /// 区画が画面から出た
    func disappeared(_ index: Int) {
        visible.remove(index)
    }


    /// 表示していない部分も含めて全部訳す
    func translateAll() {
        wantsAll = true
        pump()
    }

    /// 翻訳を止める (途中の区画は未翻訳に戻す)
    func cancel() {
        cancelled = true
        worker?.cancel()
        worker = nil
        for index in results.indices where results[index].status == .translating {
            results[index].status = .pending
        }
    }

    /// 翻訳をやめる。API にもう送った区画だけは、裏で最後まで受け取って覚えておく
    /// (途中で切っても料金はかかるので、同じ文章を訳し直すときに使えるようにする)
    func close() {
        guard lazy else {
            cancel()
            return
        }
        cancelled = true
        worker = nil
    }

    /// 次に訳す区画。表示している区画を優先し、lazy なら表示の少し先までに限る
    func nextChunk() -> Int? {
        guard !cancelled, errorMessage == nil else { return nil }
        let pending = results.indices.filter { results[$0].status == .pending }
        guard !pending.isEmpty else { return nil }
        let from = visible.min() ?? 0
        if lazy && !wantsAll {
            // 表示している区画と、その先の先読みだけ (飛ばした上の部分は、戻って表示したときに訳す)
            let limit = (visible.max() ?? 0) + Self.prefetchChunks
            return pending.first { $0 >= from && $0 <= limit }
        }
        return pending.first { $0 >= from } ?? pending.first
    }

    private func pump() {
        guard worker == nil, nextChunk() != nil else { return }
        worker = Task { [weak self] in
            while !Task.isCancelled, let index = self?.nextChunk() {
                await self?.translate(index)
            }
            if !Task.isCancelled { self?.worker = nil }
        }
    }

    private func translate(_ index: Int) async {
        let chunk = chunks[index]
        results[index].status = .translating
        var request = self.request
        request.text = chunk.source
        do {
            if let range = chunk.lineRange {
                let lines = Array(richLines[range])
                let pacer = UpdatePacer<[String]> { [weak self] partial in self?.update(index) { $0.lines = partial } }
                let result = try await engine.translate(lines: lines, request: request) { pacer.send($0) }
                guard !cancelled else { return }
                results[index].lines = result.lines
                results[index].failedPieces = result.failedPieces
            } else {
                let pacer = UpdatePacer<String> { [weak self] partial in self?.update(index) { $0.text = partial } }
                let outcome = try await engine.translate(request) { pacer.send($0) }
                guard !cancelled else { return }
                results[index].text = outcome.text
                results[index].failedPieces = outcome.failedPieces
            }
            results[index].status = .done
        } catch {
            guard !cancelled else { return }
            results[index].status = .pending
            if !(error is CancellationError) {
                // API の制限やネットワークの失敗などは続けて送らずに止める (訳し直しで再開する)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func update(_ index: Int, _ change: (Result) -> Void) {
        guard !cancelled, results[index].status == .translating else { return }
        change(results[index])
    }
}

private extension TranslationRequest {
    /// 原文以外の条件 (前の結果を使い回せるかの判定用)
    var withoutText: TranslationRequest {
        var copy = self
        copy.text = ""
        return copy
    }
}
