import Foundation
import NaturalLanguage

/// PLaMo 3 Translate が扱える言語 (jammaru/sakutto の shared/languages.ts と同じ一覧)
struct Language: Hashable, Identifiable, Sendable {
    let code: String
    let name: String
    var id: String { code }

    static let all: [Language] = [
        .init(code: "ja", name: "日本語"),
        .init(code: "en", name: "英語"),
        .init(code: "zh-hans", name: "中国語 (簡体字)"),
        .init(code: "zh-hant", name: "中国語 (繁体字)"),
        .init(code: "ko", name: "韓国語"),
        .init(code: "de", name: "ドイツ語"),
        .init(code: "fr", name: "フランス語"),
        .init(code: "es", name: "スペイン語"),
        .init(code: "it", name: "イタリア語"),
        .init(code: "nl", name: "オランダ語"),
        .init(code: "pl", name: "ポーランド語"),
        .init(code: "ru", name: "ロシア語"),
        .init(code: "vi", name: "ベトナム語"),
        .init(code: "th", name: "タイ語"),
        .init(code: "id", name: "インドネシア語"),
        .init(code: "ms", name: "マレー語"),
        .init(code: "tl", name: "タガログ語"),
        .init(code: "hi", name: "ヒンディー語"),
        .init(code: "ar", name: "アラビア語"),
        .init(code: "he", name: "ヘブライ語"),
        .init(code: "fa", name: "ペルシア語"),
        .init(code: "ur", name: "ウルドゥー語"),
        .init(code: "bn", name: "ベンガル語"),
        .init(code: "ta", name: "タミル語"),
        .init(code: "te", name: "テルグ語"),
        .init(code: "ml", name: "マラヤーラム語"),
        .init(code: "mr", name: "マラーティー語"),
        .init(code: "gu", name: "グジャラート語"),
        .init(code: "pa", name: "パンジャブ語"),
        .init(code: "ne", name: "ネパール語"),
        .init(code: "si", name: "シンハラ語"),
        .init(code: "my", name: "ビルマ語"),
        .init(code: "km", name: "クメール語"),
        .init(code: "ka", name: "ジョージア語"),
        .init(code: "hy", name: "アルメニア語"),
        .init(code: "az", name: "アゼルバイジャン語"),
        .init(code: "kk", name: "カザフ語"),
        .init(code: "uz", name: "ウズベク語"),
        .init(code: "be", name: "ベラルーシ語"),
        .init(code: "bg", name: "ブルガリア語"),
        .init(code: "sr", name: "セルビア語"),
        .init(code: "hr", name: "クロアチア語"),
        .init(code: "sl", name: "スロベニア語"),
        .init(code: "sk", name: "スロバキア語"),
        .init(code: "hu", name: "ハンガリー語"),
        .init(code: "et", name: "エストニア語"),
        .init(code: "lv", name: "ラトビア語"),
        .init(code: "lt", name: "リトアニア語"),
        .init(code: "ca", name: "カタルーニャ語"),
        .init(code: "eu", name: "バスク語"),
        .init(code: "sw", name: "スワヒリ語"),
        .init(code: "jv", name: "ジャワ語"),
        .init(code: "ceb", name: "セブアノ語"),
    ]

    /// PLaMo 独自の翻訳先 (やさしい日本語)
    static let easyJapanese = Language(code: "ja-easy", name: "やさしい日本語")

    static let targets: [Language] = [all[0], easyJapanese] + all.dropFirst()

    static func named(_ code: String) -> Language? {
        if code == easyJapanese.code { return easyJapanese }
        return all.first { $0.code == code }
    }

    /// NaturalLanguage の判定結果をモデルの言語コードに丸める
    static func canonical(_ tag: String) -> String? {
        let normalized = tag.lowercased().replacingOccurrences(of: "_", with: "-")
        let parts = normalized.split(separator: "-").map(String.init)
        guard let base = parts.first else { return nil }
        if base == "zh" {
            return parts.contains(where: { ["hant", "tw", "hk", "mo"].contains($0) }) ? "zh-hant" : "zh-hans"
        }
        if base == "fil" { return "tl" }
        if base == "nb" || base == "no" { return nil }
        return all.contains(where: { $0.code == base }) ? base : nil
    }

    /// テキストの言語を推定する
    static func detect(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = []
        recognizer.processString(String(text.prefix(1000)))
        guard let language = recognizer.dominantLanguage else { return nil }
        return canonical(language.rawValue)
    }
}
