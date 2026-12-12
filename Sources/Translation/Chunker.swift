import Foundation

/// 長い文章を、順に (API なら必要な分だけ) 訳すための区画に分ける。
/// 区画は行の切れ目で分け、できるだけ空行 (段落の切れ目) の直後で切る。
enum Chunker {
    /// 1 区画の目安の文字数。API の上限 (入力と出力で 32,768 トークン) に十分収まり、
    /// 画面 1〜2 枚分になる大きさ
    static let chunkChars = 2000

    struct Item: Equatable {
        var length: Int
        /// 空行 (この行の直後は段落の切れ目)
        var blank: Bool
        /// 単独の区画にする行
        var standalone = false
    }

    /// 書式なしの区画
    struct PlainChunk: Equatable {
        var text: String
        /// 前の区画と同じ行の続き (長すぎる行を分けたもの)。改行ではなく区切り文字でつなぐ
        var continuesLine = false
        /// 原文の何行目から何行目までか (0 始まり、終わりは含まない)。
        /// 1 行を分けた区画は 5.0..<5.5 のように行の一部を表す
        var sourceLines: Range<Double> = 0..<1
    }

    /// 行の並びを連続した範囲に分ける。1 区画が limit を超えないようにし、
    /// limit の半分以上たまっていれば、最後の空行の直後で切る。
    static func ranges(_ items: [Item], limit: Int = chunkChars) -> [Range<Int>] {
        var prefix = [0]
        for item in items { prefix.append(prefix.last! + item.length + 1) }

        var result: [Range<Int>] = []
        var start = 0
        var lastBlankEnd: Int?
        for (i, item) in items.enumerated() {
            if item.standalone {
                if start < i { result.append(start..<i) }
                result.append(i..<(i + 1))
                start = i + 1
                lastBlankEnd = nil
                continue
            }
            if i > start, prefix[i + 1] - prefix[start] > limit {
                var cut = i
                if let blank = lastBlankEnd, blank > start, prefix[blank] - prefix[start] >= limit / 2 {
                    cut = blank
                }
                result.append(start..<cut)
                start = cut
                lastBlankEnd = (start..<i).last(where: { items[$0].blank }).map { $0 + 1 }
            }
            if item.blank { lastBlankEnd = i + 1 }
        }
        if start < items.count { result.append(start..<items.count) }
        return result
    }

    /// 書式なしの文章を区画に分ける。limit を超える 1 行は文の切れ目で分け、それぞれを単独の区画にする
    static func plainChunks(_ text: String, limit: Int = chunkChars) -> [PlainChunk] {
        var units: [(text: String, continues: Bool, standalone: Bool, lines: Range<Double>)] = []
        for (number, line) in text.components(separatedBy: "\n").enumerated() {
            let n = Double(number)
            guard line.count > limit else {
                units.append((line, false, false, n..<(n + 1)))
                continue
            }
            let leading = String(line.prefix(while: { $0 == " " || $0 == "\t" || $0 == "\u{3000}" }))
            let parts = Segmenter.pieces(of: String(line.dropFirst(leading.count)), limit: limit)
            let count = Double(parts.count)
            for (k, part) in parts.enumerated() {
                let lines = (n + Double(k) / count)..<(n + Double(k + 1) / count)
                units.append((k == 0 ? leading + part : part, k > 0, true, lines))
            }
        }
        let items = units.map {
            Item(length: $0.text.count,
                 blank: $0.text.trimmingCharacters(in: .whitespaces).isEmpty,
                 standalone: $0.standalone)
        }
        return ranges(items, limit: limit).map { range in
            PlainChunk(text: units[range].map(\.text).joined(separator: "\n"),
                       continuesLine: units[range.lowerBound].continues,
                       sourceLines: units[range.lowerBound].lines.lowerBound..<units[range.upperBound - 1].lines.upperBound)
        }
    }

    /// 書式付きの原文の行を区画に分ける (書式の印を壊さないよう、1 行は分けない)
    static func lineRanges(_ lines: [Segmenter.Line], limit: Int = chunkChars) -> [Range<Int>] {
        ranges(lines.map { Item(length: $0.leading.count + $0.body.count, blank: $0.pieces.isEmpty) }, limit: limit)
    }
}
