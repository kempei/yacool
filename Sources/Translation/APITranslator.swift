import Foundation

/// PLaMo API で翻訳する。文章全体を 1 回で送る (API は改行・字下げ・書式の印を保って訳す)。
actor APITranslator: TranslationEngine {
    let client: PlamoAPIClient
    /// 使用量の知らせ (料金の目安の記録用)
    private let onUsage: @Sendable (PlamoUsageEvent) -> Void

    private var cache: [String: String] = [:]
    private var cacheOrder: [String] = []
    private let cacheLimit = 100

    init(client: PlamoAPIClient, onUsage: @escaping @Sendable (PlamoUsageEvent) -> Void = { _ in }) {
        self.client = client
        self.onUsage = onUsage
    }

    func translate(
        _ request: TranslationRequest,
        onUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> TranslationOutcome {
        let text = try await translateText(request.text, request: request, onPartial: onUpdate)
        return TranslationOutcome(text: text, failedPieces: 0)
    }

    func translate(
        lines: [Segmenter.Line],
        request: TranslationRequest,
        onUpdate: @escaping @Sendable ([String]) -> Void
    ) async throws -> (lines: [String], failedPieces: Int) {
        // 訳す行だけを 1 回で送り、行の数と書式の印がそろっていればそのまま使う
        let indices = lines.indices.filter { !lines[$0].pieces.isEmpty }
        var outputs: [String] = lines.map { $0.leading + ($0.pieces.isEmpty ? $0.body : "") }
        guard !indices.isEmpty else { return (outputs, 0) }

        let joined = indices.map { lines[$0].body }.joined(separator: "\n")
        let base = outputs
        let whole = try await translateText(joined, request: request) { partial in
            var snapshot = base
            for (index, line) in zip(indices, partial.components(separatedBy: "\n")) {
                snapshot[index] = lines[index].leading + line
            }
            onUpdate(snapshot)
        }
        let translated = whole.components(separatedBy: "\n")
        if translated.count == indices.count,
           zip(indices, translated).allSatisfy({ PlaceholderTags.isValid(output: $1, source: lines[$0].body) }) {
            for (index, line) in zip(indices, translated) { outputs[index] = lines[index].leading + line }
            onUpdate(outputs)
            return (outputs, 0)
        }

        // 行がずれたときや印が崩れたときは 1 行ずつ訳す (印が崩れた行は印を外して訳し直す)
        for index in indices {
            try Task.checkCancellation()
            let line = lines[index]
            let snapshotBase = outputs
            let progress: @Sendable (String) -> Void = { partial in
                var snapshot = snapshotBase
                snapshot[index] = line.leading + partial
                onUpdate(snapshot)
            }
            var result = try await translateText(line.body, request: request, onPartial: progress)
            if !PlaceholderTags.isValid(output: result, source: line.body) {
                result = try await translateText(PlaceholderTags.strip(line.body), request: request, onPartial: progress)
            }
            outputs[index] = line.leading + result
            onUpdate(outputs)
        }
        return (outputs, 0)
    }

    private func translateText(
        _ original: String,
        request: TranslationRequest,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        // API はモデル用の制御トークン "<|plamo:" を含む文を受け付けないので崩しておく
        let text = TextSanitizer.sanitizeInput(original)
            .replacingOccurrences(of: "<|plamo:", with: "<| plamo:")
        guard TextSanitizer.hasTranslatableText(PlaceholderTags.strip(text)) else { return original }

        let glossary = PFML3PromptBuilder.relevantGlossary(request.glossary, for: text)
        let key = [client.model.resolved().rawValue, request.source ?? "auto", request.target,
                   request.formality?.rawValue ?? "-",
                   glossary.map { "\($0.source)=\($0.target)" }.joined(separator: "|"), text]
            .joined(separator: "\u{1F}")
        if let cached = cache[key] {
            onPartial(cached)
            return cached
        }

        let result = try await client.translate(
            text: text, source: request.source, target: request.target,
            formality: request.formality, glossary: glossary, onPartial: onPartial, onUsage: onUsage)
        let output = Self.trimmed(result.text, like: text)
        if !result.truncated {
            if cache[key] == nil { cacheOrder.append(key) }
            cache[key] = output
            if cacheOrder.count > cacheLimit { cache.removeValue(forKey: cacheOrder.removeFirst()) }
        }
        return output
    }

    /// 原文の末尾に改行がないのに訳文の末尾にだけ付いたときは取り除く
    private static func trimmed(_ output: String, like source: String) -> String {
        var result = output
        while result.hasSuffix("\n"), !source.hasSuffix("\n") { result.removeLast() }
        return result
    }
}
