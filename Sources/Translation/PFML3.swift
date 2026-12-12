import Foundation

/// 敬体・常体の指定 (翻訳先が日本語のときだけ有効)
enum Formality: String, Codable, CaseIterable, Sendable {
    case polite
    case plain

    var displayName: String {
        switch self {
        case .polite: "です・ます"
        case .plain: "だ・である"
        }
    }
}

struct GlossaryEntry: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var source: String
    var target: String
}

struct PromptInput: Sendable {
    var text: String
    var target: String
    var source: String?
    var formality: Formality?
    var glossary: [GlossaryEntry] = []
    var context: String?
}

enum PromptError: Error, LocalizedError {
    case emptyText
    case reservedToken
    case invalidLanguage(String)

    var errorDescription: String? {
        switch self {
        case .emptyText: "翻訳するテキストが空です。"
        case .reservedToken: "テキストにモデル用の制御トークンが含まれています。"
        case .invalidLanguage(let tag): "言語コード \(tag) は使えません。"
        }
    }
}

/// モデルごとのプロンプト形式。新しいモデルを追加するときはこれを実装する。
protocol PromptBuilder: Sendable {
    /// 生成を止める文字列
    var stopSequences: [String] { get }
    func build(_ input: PromptInput) throws -> String
    /// 生成結果から余分な制御トークン等を取り除く
    func clean(_ output: String) -> String
}

/// PLaMo 3 Translate のプロンプト形式 (PFML3)。jammaru/sakutto の pfml3.ts を移植。
struct PFML3PromptBuilder: PromptBuilder {
    static let tag = "<|plamo:tag|>"
    static let msg = "<|plamo:msg|>"
    static let key = "<|plamo:key|>"
    static let val = "<|plamo:val|>"
    static let index = "<|plamo:index|>"
    static let item = "<|plamo:item|>"
    static let bos = "<|plamo:bos|>"
    private static let reserved = "<|plamo:"

    var stopSequences: [String] { [Self.tag, Self.bos] }

    private func checkText(_ value: String) throws -> String {
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw PromptError.emptyText }
        if value.contains(Self.reserved) { throw PromptError.reservedToken }
        return value
    }

    private func checkLanguage(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: "-")
        let parts = normalized.split(separator: "-", omittingEmptySubsequences: false)
        func lowerAlpha(_ s: Substring, _ counts: ClosedRange<Int>) -> Bool {
            counts.contains(s.count) && s.allSatisfy { ("a"..."z").contains($0) }
        }
        let valid = (parts.count == 1 && lowerAlpha(parts[0], 2...3))
            || (parts.count == 2 && lowerAlpha(parts[0], 2...3) && lowerAlpha(parts[1], 4...4))
        guard valid else {
            throw PromptError.invalidLanguage(value)
        }
        return normalized
    }

    /// BOS は llama.cpp がトークナイズ時に付けるのでここでは付けない。
    func build(_ input: PromptInput) throws -> String {
        let text = try checkText(input.text)
        let target = try checkLanguage(input.target)

        var prompt = "\(Self.tag)dataset\(Self.msg)translation"

        if let context = input.context, !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prompt += "\(Self.tag)context\(Self.msg)\(try checkText(context))"
        }

        if !input.glossary.isEmpty {
            prompt += "\(Self.tag)glossary"
            for entry in input.glossary {
                prompt += "\(Self.index)\(try checkText(entry.source))\(Self.item)\(try checkText(entry.target))"
            }
        }

        prompt += "\(Self.tag)input"
        if let source = input.source, !source.isEmpty {
            prompt += "\(Self.key)lang\(Self.val)\(try checkLanguage(source))"
        }
        prompt += "\(Self.msg)\(text)"
        prompt += "\(Self.tag)output\(Self.key)lang\(Self.val)\(target)"

        if let formality = input.formality, target == "ja" || target == "ja-easy" {
            prompt += "\(Self.key)form\(Self.val)\(formality.rawValue)"
        }
        return prompt + Self.msg
    }

    func clean(_ output: String) -> String {
        var result = output
        for marker in [Self.tag, Self.bos] {
            if let range = result.range(of: marker) {
                result = String(result[..<range.lowerBound])
            }
        }
        return TextSanitizer.sanitizeModelOutput(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 用語集のうち、テキストに実際に現れるものだけを重複なしで残す。
    static func relevantGlossary(_ glossary: [GlossaryEntry], for text: String) -> [GlossaryEntry] {
        var seen: [String: GlossaryEntry] = [:]
        var order: [String] = []
        for entry in glossary {
            let source = entry.source.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = entry.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty, !target.isEmpty,
                  !source.contains(reserved), !target.contains(reserved),
                  text.contains(source) else { continue }
            if seen[source] == nil { order.append(source) }
            seen[source] = GlossaryEntry(id: entry.id, source: source, target: target)
        }
        return order.compactMap { seen[$0] }
    }
}
