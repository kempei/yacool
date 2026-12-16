import Foundation
import llama

enum LlamaError: Error, LocalizedError {
    case loadFailed(String)
    case contextFailed
    case tokenizeFailed
    case decodeFailed(Int32)
    case promptTooLong(Int, Int)

    var errorDescription: String? {
        switch self {
        case .loadFailed(let path): "モデルを読み込めませんでした: \(path)"
        case .contextFailed: "推論コンテキストを作れませんでした。メモリが足りない可能性があります。"
        case .tokenizeFailed: "テキストをトークンに変換できませんでした。"
        case .decodeFailed(let code): "推論に失敗しました (code \(code))。"
        case .promptTooLong(let tokens, let ctx): "テキストが長すぎます (\(tokens) / \(ctx) トークン)。"
        }
    }
}

struct CompletionResult: Sendable {
    var text: String
    var hitMaxTokens: Bool
}

/// llama.cpp の薄いラッパー。1 つのモデルと 1 つのコンテキストを持ち、生成は直列に行う。
actor LlamaEngine {
    private nonisolated(unsafe) var model: OpaquePointer?
    private nonisolated(unsafe) var context: OpaquePointer?
    private nonisolated(unsafe) var vocab: OpaquePointer?
    let contextTokens: Int
    let modelPath: String

    private static let backendOnce: Void = {
        llama_backend_init()
        // 先に Metal まで初期化させてから登録する (下の説明のとおり、登録の順番に意味がある)
        _ = ggml_backend_dev_count()
        exitWithoutCleanup()
    }()

    /// モデルを持ったまま終了すると、ggml の Metal の後片付け (C++ の静的なデストラクタ) が abort して
    /// 「予期しない理由で終了しました」と出る。メモリは OS が回収するので、その手前でプロセスを終える。
    /// 後から登録したものほど先に呼ばれるため、ggml が Metal を初期化した後に登録する。
    /// 読み込みの途中で終了 (ログアウトなど) しても効くように、読み込みを始める前に済ませておく
    private static func exitWithoutCleanup() {
        #if os(macOS)
        atexit {
            fflush(nil)
            _exit(0)
        }
        #endif
    }

    /// 読み込みの中で新しく登録された後片付けよりも先に呼ばれるように、読み込んだ後にもう一度登録する
    private static let exitOnce: Void = exitWithoutCleanup()

    init(modelPath: String, contextTokens: Int) throws {
        _ = Self.backendOnce
        self.modelPath = modelPath
        self.contextTokens = contextTokens

        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0 // シミュレータの Metal は llama.cpp では使えない
        #else
        modelParams.n_gpu_layers = 999
        #endif
        guard let model = llama_model_load_from_file(modelPath, modelParams) else {
            throw LlamaError.loadFailed(modelPath)
        }

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = UInt32(contextTokens)
        ctxParams.n_batch = UInt32(contextTokens)
        let threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
        ctxParams.n_threads = threads
        ctxParams.n_threads_batch = threads
        guard let context = llama_init_from_model(model, ctxParams) else {
            llama_model_free(model)
            throw LlamaError.contextFailed
        }
        self.model = model
        self.context = context
        self.vocab = llama_model_get_vocab(model)
        _ = Self.exitOnce
    }

    deinit {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }

    func tokenize(_ text: String, addSpecial: Bool) throws -> [llama_token] {
        let utf8Count = text.utf8.count
        var capacity = utf8Count + 16
        var tokens = [llama_token](repeating: 0, count: capacity)
        var count = llama_tokenize(vocab, text, Int32(utf8Count), &tokens, Int32(capacity), addSpecial, true)
        if count < 0 {
            capacity = Int(-count)
            tokens = [llama_token](repeating: 0, count: capacity)
            count = llama_tokenize(vocab, text, Int32(utf8Count), &tokens, Int32(capacity), addSpecial, true)
        }
        guard count >= 0 else { throw LlamaError.tokenizeFailed }
        return Array(tokens.prefix(Int(count)))
    }

    /// プロンプトのトークン数
    func countTokens(_ text: String) throws -> Int {
        try tokenize(text, addSpecial: true).count
    }

    private func piece(_ token: llama_token) -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 64)
        var n = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, true)
        if n < 0 {
            buffer = [CChar](repeating: 0, count: Int(-n))
            n = llama_token_to_piece(vocab, token, &buffer, Int32(buffer.count), 0, true)
        }
        return buffer.prefix(Int(max(0, n))).map { UInt8(bitPattern: $0) }
    }

    private func decode(_ tokens: ArraySlice<llama_token>, startPosition: Int, wantLogits: Bool) throws {
        guard let batch = llama_batch_ext_init(context) else { throw LlamaError.decodeFailed(-1) }
        defer { llama_batch_ext_free(batch) }
        for (offset, token) in tokens.enumerated() {
            let idx = llama_batch_ext_add_token(batch, 0, token)
            guard idx >= 0 else { throw LlamaError.decodeFailed(idx) }
            var pos = llama_pos(startPosition + offset)
            llama_batch_ext_set_pos(batch, idx, &pos)
            if wantLogits && offset == tokens.count - 1 {
                llama_batch_ext_set_output_logits(batch, idx, true)
            }
        }
        let result = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch)
        guard result == 0 else { throw LlamaError.decodeFailed(result) }
    }

    /// 貪欲法 (temperature 0) で生成する。sakutto と同じく決定的な出力にする。
    /// - Parameter onText: UTF-8 として確定した差分を順に渡す
    func complete(
        prompt: String,
        maxTokens: Int,
        stop: [String],
        onText: @Sendable (String) -> Void
    ) async throws -> CompletionResult {
        // 生成の途中で他の生成が割り込むと KV キャッシュが壊れるので、1 つずつ順番に行う
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await generate(prompt: prompt, maxTokens: maxTokens, stop: stop, onText: onText)
    }

    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }

    private func generate(
        prompt: String,
        maxTokens: Int,
        stop: [String],
        onText: @Sendable (String) -> Void
    ) async throws -> CompletionResult {
        let promptTokens = try tokenize(prompt, addSpecial: true)
        guard promptTokens.count + 8 < contextTokens else {
            throw LlamaError.promptTooLong(promptTokens.count, contextTokens)
        }
        let budget = min(maxTokens, contextTokens - promptTokens.count - 1)

        llama_memory_clear(llama_get_memory(context), true)

        // プロンプトを n_batch 単位で流し込む
        let batchSize = contextTokens
        var position = 0
        while position < promptTokens.count {
            try Task.checkCancellation()
            let end = min(position + batchSize, promptTokens.count)
            try decode(promptTokens[position..<end], startPosition: position, wantLogits: end == promptTokens.count)
            position = end
        }

        let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params())
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        defer { llama_sampler_free(sampler) }

        var bytes: [UInt8] = []
        var emittedBytes = 0
        var text = ""
        var generated = 0
        var stopped = false

        while generated < budget {
            try Task.checkCancellation()
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { stopped = true; break }
            generated += 1
            bytes.append(contentsOf: piece(token))

            // 不完全な UTF-8 の末尾は次のトークンを待つ
            if let decoded = String(bytes: bytes, encoding: .utf8) {
                text = decoded
                if let range = stop.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                    text = String(text[..<range.lowerBound])
                    let delta = String(decoding: Array(text.utf8).dropFirst(emittedBytes), as: UTF8.self)
                    if !delta.isEmpty { onText(delta) }
                    stopped = true
                    break
                }
                // stop 文字列の先頭部分かもしれない末尾は保留する
                let holdBack = stop.map { s in Self.suffixPrefixOverlap(text, s) }.max() ?? 0
                let safeBytes = Array(text.utf8).count - holdBack
                if safeBytes > emittedBytes {
                    let utf8 = Array(text.utf8)
                    let delta = String(decoding: utf8[emittedBytes..<safeBytes], as: UTF8.self)
                    if !delta.contains("\u{FFFD}") {
                        onText(delta)
                        emittedBytes = safeBytes
                    }
                }
            }

            try decode([token][...], startPosition: position, wantLogits: true)
            position += 1
            await Task.yield()
        }

        if !stopped, emittedBytes < text.utf8.count {
            let delta = String(decoding: Array(text.utf8).dropFirst(emittedBytes), as: UTF8.self)
            onText(delta)
        }
        return CompletionResult(text: text, hitMaxTokens: !stopped && generated >= budget)
    }

    /// text の末尾と stop の先頭が重なっているバイト数
    private static func suffixPrefixOverlap(_ text: String, _ stop: String) -> Int {
        let t = Array(text.utf8), s = Array(stop.utf8)
        var n = min(t.count, s.count - 1)
        while n > 0 {
            if Array(t.suffix(n)) == Array(s.prefix(n)) { return n }
            n -= 1
        }
        return 0
    }
}
