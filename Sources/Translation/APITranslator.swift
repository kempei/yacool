import Foundation

/// PLaMo API で翻訳する。文章全体を 1 回で送る (API は改行・字下げ・書式の印を保って訳す)。
/// 一度訳した行は覚えておき、次からは訳していない行だけを送る。
actor APITranslator: TranslationEngine {
    let client: PlamoAPIClient
    /// 使用量の知らせ (料金の目安の記録用)
    private let onUsage: @Sendable (PlamoUsageEvent) -> Void

    private let cache: TranslationCache
    /// 送って返事を待っている文章。同じ文章を重ねて送らず、同じ返事を待つ
    private var flights: [String: Flight] = [:]

    init(
        client: PlamoAPIClient, cache: TranslationCache = TranslationCache(),
        onUsage: @escaping @Sendable (PlamoUsageEvent) -> Void = { _ in }
    ) {
        self.client = client
        self.cache = cache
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

        let key = cacheKey(text, request: request)
        if let cached = cache[key] {
            onPartial(cached)
            return cached
        }
        if let output = try await translateMissingLines(of: text, request: request, onPartial: onPartial) {
            cache.store(output, for: key)
            return output
        }
        return try await send(text, request: request, onPartial: onPartial)
    }

    // MARK: - 行ごとの使い回し

    /// 前に訳した行があれば、残りの行だけを送ってつなぐ。使える行がないか、行がずれたときは nil
    private func translateMissingLines(
        of text: String,
        request: TranslationRequest,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String? {
        let lines = text.components(separatedBy: "\n")
        guard lines.count > 1 else { return lineKeys(lines, request: request)[0].flatMap { cache[$0] } }
        // 訳すもののない行 (空行や記号だけ) はそのまま使う
        let keys = lineKeys(lines, request: request)
        var outputs = lines
        var missing: [Int] = []
        var reused = 0
        for (index, key) in keys.enumerated() {
            guard let key else { continue }
            if let cached = cache[key] {
                outputs[index] = cached
                reused += 1
            } else {
                outputs[index] = ""
                missing.append(index)
            }
        }
        guard reused > 0 else { return nil }
        guard !missing.isEmpty else {
            let output = outputs.joined(separator: "\n")
            onPartial(output)
            return output
        }

        // 離れた行どうしが 1 つの文章とみなされないように、間に空行を入れて送る
        var sent: [(line: String, index: Int?)] = []
        for index in missing {
            if let last = sent.last?.index, last != index - 1 { sent.append(("", nil)) }
            sent.append((lines[index], index))
        }
        let base = outputs
        let places = sent.map(\.index)
        onPartial(base.joined(separator: "\n"))
        let partial = sent.map(\.line).joined(separator: "\n")
        let whole = try await send(partial, request: request) { text in
            var snapshot = base
            for (index, line) in zip(places, text.components(separatedBy: "\n")) {
                if let index { snapshot[index] = line }
            }
            onPartial(snapshot.joined(separator: "\n"))
        }
        guard let translated = Self.aligned(whole, with: sent.map(\.line)) else { return nil }
        for (index, line) in zip(places, translated) {
            guard let index else { continue }
            outputs[index] = line
            if let key = keys[index], PlaceholderTags.isValid(output: line, source: lines[index]) { cache.store(line, for: key) }
        }
        return outputs.joined(separator: "\n")
    }

    private func remember(_ output: String, for text: String, request: TranslationRequest) {
        cache.store(output, for: cacheKey(text, request: request))
        let lines = text.components(separatedBy: "\n")
        guard let translated = Self.aligned(output, with: lines) else { return }
        for (index, key) in lineKeys(lines, request: request).enumerated() {
            guard let key, PlaceholderTags.isValid(output: translated[index], source: lines[index]) else { continue }
            cache.store(translated[index], for: key)
        }
    }

    /// 訳文の行が原文の行と 1 対 1 でそろっていれば、その行。ずれていれば nil
    private static func aligned(_ output: String, with lines: [String]) -> [String]? {
        let translated = output.components(separatedBy: "\n")
        guard translated.count == lines.count,
              zip(lines, translated).allSatisfy({ isBlank($0) == isBlank($1) }) else { return nil }
        return translated
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    /// 行ごとのキー。訳すもののない行は nil。
    /// 文が前後の行にまたがっていそうなら、つながる行も同じときだけ使い回す
    private func lineKeys(_ lines: [String], request: TranslationRequest) -> [String?] {
        lines.indices.map { index in
            let line = lines[index]
            guard TextSanitizer.hasTranslatableText(PlaceholderTags.strip(line)) else { return nil }
            let before = index > 0 && !Self.endsSentence(lines[index - 1]) ? lines[index - 1] : ""
            let after = index + 1 < lines.count && !Self.endsSentence(line) ? lines[index + 1] : ""
            return cacheKey(line, request: request, context: [before, after])
        }
    }

    /// 次の行に文が続かないか (空行か、文末の記号で終わる)
    static func endsSentence(_ line: String) -> Bool {
        let text = PlaceholderTags.strip(line).trimmingCharacters(in: .whitespaces)
        guard let last = text.last(where: { !"\"'”’)]）］」』】".contains($0) }) else { return true }
        return ".!?:。！？：…".contains(last)
    }

    private func cacheKey(_ text: String, request: TranslationRequest, context: [String] = []) -> String {
        let glossary = PFML3PromptBuilder.relevantGlossary(request.glossary, for: ([text] + context).joined(separator: "\n"))
        return ([client.model.resolved().rawValue, request.source ?? "auto", request.target,
                 request.formality?.rawValue ?? "-",
                 glossary.map { "\($0.source)=\($0.target)" }.joined(separator: "|"), text] + context)
            .joined(separator: "\u{1F}")
    }

    // MARK: - 送る

    /// 送っている途中の文章。あとから同じ文章を頼まれたら、途中経過も一緒に知らせる
    private final class Flight: @unchecked Sendable {
        private let lock = NSLock()
        private var latest: String?
        private var listeners: [@Sendable (String) -> Void] = []
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var finished = false

        func listen(_ listener: @escaping @Sendable (String) -> Void) {
            let current = lock.withLock {
                listeners.append(listener)
                return latest
            }
            if let current { listener(current) }
        }

        func update(_ text: String) {
            let targets = lock.withLock {
                latest = text
                return listeners
            }
            targets.forEach { $0(text) }
        }

        func finish() {
            let resumed = lock.withLock {
                finished = true
                defer { waiters = [] }
                return waiters
            }
            resumed.forEach { $0.resume() }
        }

        func wait() async {
            await withCheckedContinuation { continuation in
                let done = lock.withLock {
                    if !finished { waiters.append(continuation) }
                    return finished
                }
                if done { continuation.resume() }
            }
        }
    }

    private func send(
        _ text: String,
        request: TranslationRequest,
        onPartial: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let key = cacheKey(text, request: request)
        // 同じ文章をもう送っていたら、その返事を待つ。失敗したり止められたりしたら、自分で送り直す
        while let flight = flights[key] {
            flight.listen(onPartial)
            await flight.wait()
            try Task.checkCancellation()
            if let cached = cache[key] { return cached }
        }
        let flight = Flight()
        flight.listen(onPartial)
        flights[key] = flight
        defer {
            flights[key] = nil
            flight.finish()
        }
        let result = try await client.translate(
            text: text, source: request.source, target: request.target, formality: request.formality,
            glossary: PFML3PromptBuilder.relevantGlossary(request.glossary, for: text),
            onPartial: { flight.update($0) }, onUsage: onUsage)
        let output = Self.trimmed(result.text, like: text)
        if !result.truncated { remember(output, for: text, request: request) }
        return output
    }

    /// 原文の末尾に改行がないのに訳文の末尾にだけ付いたときは取り除く
    private static func trimmed(_ output: String, like source: String) -> String {
        var result = output
        while result.hasSuffix("\n"), !source.hasSuffix("\n") { result.removeLast() }
        return result
    }
}
