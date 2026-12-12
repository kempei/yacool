import Foundation

/// 入力テキストを翻訳単位に分ける。
/// 段落 (改行) ごとに分け、長い段落は文の切れ目で 600 文字程度のピースにまとめる。
/// sakutto と同様、1 回のプロンプトに無関係な文をまとめすぎず、長すぎて文脈を超えないようにする。
enum Segmenter {
    /// 1 プロンプトに入れるソースの目安 (英語でおよそ 150 トークン)
    static let pieceChars = 600

    struct Line: Sendable, Equatable {
        /// 行頭のインデントなど、翻訳せずにそのまま残す部分
        var leading: String
        /// 翻訳する本文。空なら空行
        var body: String
        var pieces: [String]
    }

    private static let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", "…"]
    private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "}", "）", "］", "」", "』", "】", "〕", "〉", "》"]

    static func split(_ text: String) -> [Line] {
        text.components(separatedBy: "\n").map { raw in
            let leading = String(raw.prefix(while: { $0 == " " || $0 == "\t" || $0 == "\u{3000}" }))
            let body = String(raw.dropFirst(leading.count)).trimmingCharacters(in: .whitespaces)
            guard TextSanitizer.hasTranslatableText(body) else {
                return Line(leading: leading, body: body, pieces: [])
            }
            return Line(leading: leading, body: body, pieces: pieces(of: body))
        }
    }

    /// 文単位に切る
    static func sentences(of text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            current.append(ch)
            if terminators.contains(ch) {
                // 連続する終端記号と閉じ括弧も同じ文に含める
                while i + 1 < chars.count, terminators.contains(chars[i + 1]) || closers.contains(chars[i + 1]) {
                    i += 1
                    current.append(chars[i])
                }
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                // 英語などは空白が続くときだけ文末とみなす (3.14 や e.g. の途中で切らない)
                let isCJKStop = "。！？".contains(ch) || closers.contains(current.last!)
                if next == nil || next!.isWhitespace || isCJKStop {
                    result.append(current)
                    current = ""
                }
            }
            i += 1
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// `<iN>` 印の開き数 - 閉じ数
    private static func tagDepth(_ text: String) -> Int {
        let opens = text.components(separatedBy: "<i").count - 1
        let closes = text.components(separatedBy: "</i").count - 1
        return opens - closes
    }

    static func pieces(of text: String, limit: Int = pieceChars) -> [String] {
        guard text.count > limit else { return [text] }
        // 書式の印の途中では切らないよう、印が閉じるまで文をつなげる
        var units: [String] = []
        var pending = ""
        for sentence in sentences(of: text) {
            pending += sentence
            if tagDepth(pending) == 0 {
                units.append(pending)
                pending = ""
            }
        }
        if !pending.isEmpty { units.append(pending) }

        var pieces: [String] = []
        var current = ""
        for sentence in units {
            if !current.isEmpty, current.count + sentence.count > limit {
                pieces.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
            if sentence.count > limit && !sentence.contains("<i") {
                // 文自体が長すぎる場合は文字数で切る (印を含む文は切らない)
                var rest = Substring(sentence)
                while rest.count > limit {
                    pieces.append(String(rest.prefix(limit)))
                    rest = rest.dropFirst(limit)
                }
                current = String(rest)
            } else {
                current += sentence
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            pieces.append(current.trimmingCharacters(in: .whitespaces))
        }
        return pieces
    }

    /// ピースの訳をつなぐときの区切り。日本語・中国語・タイ語は空白を入れない
    static func joiner(forTarget target: String) -> String {
        ["ja", "ja-easy", "zh-hans", "zh-hant", "th"].contains(target) ? "" : " "
    }
}
