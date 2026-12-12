import Foundation

/// 翻訳を実行するもの (端末内のモデル、PLaMo API)
protocol TranslationEngine: Actor {
    /// - Parameter onUpdate: 途中経過の訳文全体を渡す
    func translate(
        _ request: TranslationRequest,
        onUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> TranslationOutcome

    /// 行ごとに翻訳する (書式付きの原文用)。本文の `<iN>` の書式の印は訳文でも保つ
    func translate(
        lines: [Segmenter.Line],
        request: TranslationRequest,
        onUpdate: @escaping @Sendable ([String]) -> Void
    ) async throws -> (lines: [String], failedPieces: Int)
}

extension Translator: TranslationEngine {}

/// 翻訳の方法
enum EngineKind: String, CaseIterable, Codable, Sendable, Identifiable {
    /// 端末内のモデル (llama.cpp)
    case local
    /// PLaMo API (Preferred Networks のサーバーで翻訳する)
    case api

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .local: "端末内のモデル"
        case .api: "PLaMo API"
        }
    }

    var systemImage: String {
        switch self {
        case .local: "lock.shield"
        case .api: "cloud"
        }
    }
}

/// 翻訳の用途。用途ごとに既定の翻訳方法を選べる
enum TranslationPurpose: String, CaseIterable, Sendable, Identifiable {
    /// メイン画面でのテキスト翻訳
    case text
    /// ショートカットキーで前面のアプリの文章を訳すクイック翻訳 (Mac)
    case quick

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: "テキスト翻訳"
        case .quick: "クイック翻訳"
        }
    }

    var defaultsKey: String { "engine.\(rawValue)" }

    static var available: [TranslationPurpose] {
        #if os(macOS)
        allCases
        #else
        [.text]
        #endif
    }
}
