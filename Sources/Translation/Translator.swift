import Foundation

struct TranslationRequest: Sendable, Hashable {
    var text: String
    /// nil なら自動検出
    var source: String?
    var target: String
    var formality: Formality?
    var glossary: [GlossaryEntry]
}

struct TranslationOutcome: Sendable {
    var text: String
    /// 品質チェックで弾かれ、原文のまま残したピースの数
    var failedPieces: Int
}

/// 1 ピース分の結果
private struct PieceResult {
    var text: String
    var failed: Bool
}

/// テキスト全体の翻訳を組み立てる。品質担保の流れは jammaru/sakutto の engine.ts の translatePiece に倣う:
/// 1. 入力を整形 (不可視文字の除去・NFC)
/// 2. 貪欲法で生成し、トークン上限に達したら予算を 4 倍にして 1 回だけやり直す
/// 3. 繰り返し暴走・不可視文字暴走を検出したら、救済 → より強い整形で再試行 → 原文のまま返す
actor Translator {
    let engine: LlamaEngine
    let model: ModelEntry
    private let builder: any PromptBuilder

    /// ピース単位のキャッシュ。入力の一部を直しただけなら他の段落は再生成しない
    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 500

    init(engine: LlamaEngine, model: ModelEntry) {
        self.engine = engine
        self.model = model
        self.builder = model.promptFormat.builder
    }

    /// - Parameter onUpdate: 途中経過の訳文全体を渡す
    func translate(
        _ request: TranslationRequest,
        onUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> TranslationOutcome {
        let lines = Segmenter.split(request.text)
        let result = try await translate(lines: lines, request: request) { outputs in
            onUpdate(outputs.joined(separator: "\n"))
        }
        return TranslationOutcome(text: result.lines.joined(separator: "\n"), failedPieces: result.failedPieces)
    }

    /// 行ごとに翻訳する。行頭 (leading) はそのまま残し、本文のピースを順に訳してつなぐ。
    /// 本文に `<iN>` の書式の印があれば、訳文でも印を保つ (崩れたら印なしで訳し直す)。
    func translate(
        lines: [Segmenter.Line],
        request: TranslationRequest,
        onUpdate: @escaping @Sendable ([String]) -> Void
    ) async throws -> (lines: [String], failedPieces: Int) {
        let joiner = Segmenter.joiner(forTarget: request.target)
        var outputs: [String] = lines.map { $0.leading + ($0.pieces.isEmpty ? $0.body : "") }
        var failed = 0

        for (lineIndex, line) in lines.enumerated() where !line.pieces.isEmpty {
            var done: [String] = []
            for piece in line.pieces {
                try Task.checkCancellation()
                let prefix = line.leading + done.joined(separator: joiner) + (done.isEmpty ? "" : joiner)
                let snapshotBase = outputs
                let result = try await translatePiece(piece, request: request) { partial in
                    var snapshot = snapshotBase
                    snapshot[lineIndex] = prefix + partial
                    onUpdate(snapshot)
                }
                if result.failed { failed += 1 }
                done.append(result.text)
                outputs[lineIndex] = line.leading + done.joined(separator: joiner)
                onUpdate(outputs)
            }
        }
        return (outputs, failed)
    }

    private func cacheKey(_ text: String, _ request: TranslationRequest) -> String {
        let glossary = request.glossary.map { "\($0.source)=\($0.target)" }.joined(separator: "|")
        return [model.id, request.source ?? "auto", request.target, request.formality?.rawValue ?? "-", glossary, text]
            .joined(separator: "\u{1F}")
    }

    private func remember(_ key: String, _ value: String) {
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = value
        if cacheOrder.count > cacheLimit {
            cache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }

    private func translatePiece(
        _ original: String,
        request: TranslationRequest,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> PieceResult {
        let key = cacheKey(original, request)
        if let cached = cache[key] {
            return PieceResult(text: cached, failed: false)
        }

        let source = TextSanitizer.sanitizeInput(original)
        guard TextSanitizer.hasTranslatableText(PlaceholderTags.strip(source)) else {
            return PieceResult(text: original, failed: false)
        }

        // 書式の印付き: 訳文の印が原文と整合しなければ、印を外して訳し直す (sakutto と同じ方針)
        if !PlaceholderTags.ids(in: source).isEmpty {
            if let result = try await attempt(source: source, request: request, onPartial: onPartial),
               PlaceholderTags.isValid(output: result, source: source) {
                remember(key, result)
                return PieceResult(text: result, failed: false)
            }
            return try await translatePiece(PlaceholderTags.strip(original), request: request, onPartial: onPartial)
        }

        if let result = try await attempt(source: source, request: request, onPartial: onPartial) {
            remember(key, result)
            return PieceResult(text: result, failed: false)
        }

        // 不可視文字が原因のことがあるので、結合文字や双方向制御も落として再試行
        let aggressive = TextSanitizer.sanitizeInput(original, mode: .aggressive)
        if aggressive != source, TextSanitizer.hasTranslatableText(aggressive),
           let result = try await attempt(source: aggressive, request: request, onPartial: onPartial, allowLarger: false) {
            remember(key, result)
            return PieceResult(text: result, failed: false)
        }

        onPartial(original)
        return PieceResult(text: original, failed: true)
    }

    /// 1 回分の生成と品質判定。使えない結果なら nil
    private func attempt(
        source: String,
        request: TranslationRequest,
        onPartial: @escaping @Sendable (String) -> Void,
        allowLarger: Bool = true
    ) async throws -> String? {
        let input = PromptInput(
            text: source,
            target: request.target,
            source: request.source,
            formality: request.formality,
            glossary: PFML3PromptBuilder.relevantGlossary(request.glossary, for: source))
        let prompt = try builder.build(input)
        let promptTokens = try await engine.countTokens(prompt)
        let available = engine.contextTokens - promptTokens - 8
        guard available >= 16 else { return nil }

        // 印は 1 つで 4 トークンほど使うので、その分を足す
        let tagTokens = PlaceholderTags.ids(in: source).count * 2 * 6
        let maxTokens = min(
            TokenEstimator.completionBudget(sourceTokens: TokenEstimator.estimate(source), target: request.target) + tagTokens,
            available)

        let builder = self.builder
        func generate(_ budget: Int) async throws -> CompletionResult {
            let streamed = StreamBuffer()
            return try await engine.complete(prompt: prompt, maxTokens: budget, stop: builder.stopSequences) { delta in
                let text = streamed.append(delta)
                onPartial(builder.clean(text))
            }
        }

        var result = try await generate(maxTokens)
        var cleaned = builder.clean(result.text)

        if !QualityGuard.isUnusable(source: source, output: result.text, cleaned: cleaned, hitMaxTokens: result.hitMaxTokens) {
            if !result.hitMaxTokens { return cleaned }
            // 上限で切れた: 予算を増やして 1 回だけやり直す
            let larger = min(available, max(maxTokens * 4, 128))
            guard allowLarger, larger > maxTokens else { return nil }
            result = try await generate(larger)
            cleaned = builder.clean(result.text)
            if !result.hitMaxTokens,
               !QualityGuard.isUnusable(source: source, output: result.text, cleaned: cleaned, hitMaxTokens: false) {
                return cleaned
            }
            return nil
        }

        // 不可視文字だけが暴走して最後まで生成できた場合は、取り除いた結果を救済する
        if !result.hitMaxTokens,
           !QualityGuard.isBrokenTranslation(source: source, output: result.text, hitMaxTokens: false),
           TextSanitizer.hasTranslatableText(cleaned),
           !TextSanitizer.isInvisibleRunaway(source: source, output: cleaned, hitMaxTokens: false) {
            return cleaned
        }
        return nil
    }
}

/// ストリーミング中の文字列を貯める (Sendable なクロージャから使う)
private final class StreamBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func append(_ delta: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        text += delta
        return text
    }
}
