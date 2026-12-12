import Foundation

/// PLaMo API の翻訳モデル
enum PlamoAPIModel: String, CaseIterable, Sendable, Identifiable {
    /// お試し版。2027-01-31 まで入出力とも無料
    case trial = "plamo-3.0-translate-trial"
    case standard = "plamo-3.0-translate"

    var id: String { rawValue }

    /// お試し版を使える最後の日 (日本時間)
    static let trialLastDay: Date = {
        var components = DateComponents(year: 2027, month: 2, day: 1)
        components.timeZone = TimeZone(identifier: "Asia/Tokyo")
        return Calendar(identifier: .gregorian).date(from: components)!
    }()

    var displayName: String {
        switch self {
        case .trial: "plamo-3.0-translate-trial (無料・2027/1/31 まで)"
        case .standard: "plamo-3.0-translate"
        }
    }

    /// 実際に送るモデル名。お試し版の期間が終わったら通常版にする
    func resolved(now: Date = Date()) -> PlamoAPIModel {
        self == .trial && now >= Self.trialLastDay ? .standard : self
    }
}

enum PlamoAPIError: Error, LocalizedError, Equatable {
    case missingKey
    case unauthorized
    case rateLimited(retryAfter: Int?)
    case server(status: Int, message: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingKey:
            "PLaMo API キーが設定されていません。設定の「PLaMo API」でキーを入力してください。"
        case .unauthorized:
            "PLaMo API キーが正しくありません。設定の「PLaMo API」でキーを確認してください。"
        case .rateLimited(let seconds):
            if let seconds { "PLaMo API の利用の上限に達しました。\(seconds) 秒ほど待ってからもう一度お試しください。" }
            else { "PLaMo API の利用の上限に達しました。少し待ってからもう一度お試しください。" }
        case .server(let status, let message):
            "PLaMo API でエラーが起きました (\(status)): \(message)"
        case .invalidResponse:
            "PLaMo API から予期しない応答が返りました。"
        }
    }
}

/// PLaMo API の chat completions で翻訳する。
/// 原文は user メッセージに入れ、言語・文体・用語集は chat_template_kwargs で渡す。
struct PlamoAPIClient: Sendable {
    static let endpoint = URL(string: "https://api.platform.preferredai.jp/v1/chat/completions")!

    var apiKey: String
    var model: PlamoAPIModel
    var session: URLSession = .shared

    struct Result: Sendable {
        var text: String
        /// 出力の上限で切れた
        var truncated: Bool
    }

    /// 翻訳する。訳文は少しずつ onPartial に渡す (それまでの訳文全体)
    func translate(
        text: String,
        source: String?,
        target: String,
        formality: Formality?,
        glossary: [GlossaryEntry],
        onPartial: @escaping @Sendable (String) -> Void,
        onUsage: @escaping @Sendable (PlamoUsageEvent) -> Void = { _ in }
    ) async throws -> Result {
        guard !apiKey.isEmpty else { throw PlamoAPIError.missingKey }

        var kwargs: [String: Any] = ["target_lang": target]
        if let source, source != target { kwargs["source_lang"] = source }
        // 文体の指定は日本語に訳すときだけ使える
        if target == "ja", let formality { kwargs["form"] = formality.rawValue }
        let terms = glossary.map { ["source": $0.source, "target": $0.target] }
        if !terms.isEmpty { kwargs["glossary"] = terms }

        let body: [String: Any] = [
            "model": model.resolved().rawValue,
            "messages": [["role": "user", "content": text]],
            "chat_template_kwargs": kwargs,
            "temperature": 0,
            "stream": true,
        ]
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw PlamoAPIError.invalidResponse }
        guard http.statusCode == 200 else {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > 8192 { break }
            }
            throw Self.error(status: http.statusCode, body: data, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }

        var output = ""
        var truncated = false
        var usage: PlamoUsage?
        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data) else { continue }
                for choice in chunk.choices ?? [] {
                    if let delta = choice.delta?.content, !delta.isEmpty {
                        output += delta
                        onPartial(output)
                    }
                    if choice.finish_reason == "length" { truncated = true }
                }
                // 最後のチャンクに使用量が入る
                if let reported = chunk.usage {
                    usage = PlamoUsage(inputTokens: reported.prompt_tokens ?? 0, outputTokens: reported.completion_tokens ?? 0)
                }
            }
        } catch {
            // 途中で止めても、サーバーはそこまで処理しているので使用量の見積もりを知らせる
            onUsage(PlamoUsageEvent(inputCharacters: text.count, outputCharacters: output.count, usage: nil))
            throw error
        }
        onUsage(PlamoUsageEvent(inputCharacters: text.count, outputCharacters: output.count, usage: usage))
        return Result(text: output, truncated: truncated)
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { var content: String? }
            var delta: Delta?
            var finish_reason: String?
        }
        struct Usage: Decodable {
            var prompt_tokens: Int?
            var completion_tokens: Int?
        }
        var choices: [Choice]?
        var usage: Usage?
    }

    static func error(status: Int, body: Data, retryAfter: String?) -> PlamoAPIError {
        switch status {
        case 401, 403:
            return .unauthorized
        case 429:
            return .rateLimited(retryAfter: retryAfter.flatMap { Int($0) })
        default:
            return .server(status: status, message: message(from: body))
        }
    }

    /// エラー応答の本文から説明を取り出す ({"message": …} / {"error": {"message": …}} / {"detail": …})
    static func message(from body: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            if let message = json["message"] as? String { return message }
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String { return message }
            if let error = json["error"] as? String { return error }
            if let detail = json["detail"] as? String { return detail }
            if let detail = json["detail"] { return String(describing: detail) }
        }
        let text = String(decoding: body.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "応答の本文なし" : text
    }
}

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
