import CoreGraphics
import Foundation

/// 画像から読み取った行を、文章に組み直す。
/// 文字認識は見た目の 1 行ごとに返すので、段組みを順に並べ、行末で切れた文を 1 つの段落につなぐ。
/// 座標は左上が原点 (単位は問わない)。
enum ImageTextLayout {
    struct Line: Equatable, Sendable {
        var text: String
        var box: CGRect
    }

    static func text(from lines: [Line]) -> String {
        let rows = joinFragments(lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
        return order(blocks(of: rows)).map(paragraphs).joined(separator: "\n\n")
    }

    /// 段落に分かれた読み取りの結果をつなぐ。縦書きでは段や行の変わり目で段落が切れるので、文の途中なら続ける
    static func text(fromParagraphs paragraphs: [String]) -> String {
        var result = ""
        for paragraph in paragraphs {
            let text = paragraph.split(separator: "\n").map(String.init).reduce("", join)
            guard let last = result.last, let first = text.first else {
                result += text
                continue
            }
            let continues = isWide(last) && isWide(first) && !terminators.contains(last)
            result += (continues ? "" : "\n\n") + text
        }
        return result
    }

    // MARK: - 行

    /// 同じ行の中で、少しだけ空いて分かれた断片をつなぐ
    private static func joinFragments(_ lines: [Line]) -> [Line] {
        var result: [Line] = []
        for line in lines.sorted(by: { $0.box.minX < $1.box.minX }) {
            let index = result.firstIndex { left in
                let overlap = min(left.box.maxY, line.box.maxY) - max(left.box.minY, line.box.minY)
                let height = min(left.box.height, line.box.height)
                let gap = line.box.minX - left.box.maxX
                return overlap > height * 0.6 && similar(left.box.height, line.box.height)
                    && gap < height * 0.9 && gap > -height * 0.5
            }
            if let index {
                result[index].text = join(result[index].text, line.text)
                result[index].box = result[index].box.union(line.box)
            } else {
                result.append(line)
            }
        }
        return result
    }

    private static func similar(_ a: CGFloat, _ b: CGFloat) -> Bool { max(a, b) <= min(a, b) * 1.45 }

    // MARK: - まとまり

    /// 上下に詰まって並ぶ、同じくらいの大きさの行をまとめる
    private static func blocks(of lines: [Line]) -> [[Line]] {
        var blocks: [[Line]] = []
        for line in lines.sorted(by: { $0.box.minY < $1.box.minY }) {
            let index = blocks.lastIndex { block in
                let last = block[block.count - 1].box
                let height = min(last.height, line.box.height)
                let gap = line.box.minY - last.maxY
                let overlap = min(last.maxX, line.box.maxX) - max(last.minX, line.box.minX)
                guard similar(last.height, line.box.height), gap > -height * 0.5, gap < height * 1.1,
                      overlap > min(last.width, line.box.width) * 0.5 else { return false }
                // それまでの行間より明らかに空いたら、段落の切れ目
                guard block.count >= 2 else { return true }
                let pitch = line.box.midY - last.midY
                let usual = (last.midY - block[0].box.midY) / CGFloat(block.count - 1)
                return pitch < usual * 1.3
            }
            if let index { blocks[index].append(line) } else { blocks.append([line]) }
        }
        return blocks
    }

    private static func bounds(_ block: [Line]) -> CGRect {
        block.dropFirst().reduce(block[0].box) { $0.union($1.box) }
    }

    /// 読む順に並べる。縦に通った余白があれば左の段から、なければいちばん上のまとまりを先に読む
    private static func order(_ blocks: [[Line]]) -> [[Line]] {
        guard blocks.count > 1 else { return blocks }
        if let (left, right) = split(blocks, start: \.minX, end: \.maxX) { return order(left) + order(right) }
        if let (top, rest) = split(blocks, start: \.minY, end: \.maxY) { return order(top) + order(rest) }
        return blocks.sorted { bounds($0).minY < bounds($1).minY }
    }

    private static func split(
        _ blocks: [[Line]], start: KeyPath<CGRect, CGFloat>, end: KeyPath<CGRect, CGFloat>
    ) -> ([[Line]], [[Line]])? {
        let sorted = blocks.map { ($0, bounds($0)) }.sorted { $0.1[keyPath: start] < $1.1[keyPath: start] }
        var edge = sorted[0].1[keyPath: end]
        for index in 1..<sorted.count {
            if sorted[index].1[keyPath: start] >= edge {
                return (sorted[..<index].map(\.0), sorted[index...].map(\.0))
            }
            edge = max(edge, sorted[index].1[keyPath: end])
        }
        return nil
    }

    // MARK: - 段落

    private static func paragraphs(_ block: [Line]) -> String {
        let area = bounds(block)
        var breaks = zip(block, block.dropFirst()).map { isBreak($0, $1, in: area) }
        // 改行のほうが多ければ箇条書きやメニューとみなし、たまたま端まで届いた行もつながない
        if breaks.count >= 2, breaks.count(where: { $0 }) * 2 > breaks.count {
            breaks = zip(breaks, block.dropFirst()).map { $0 || !startsLowercase($1.text) }
        }
        var text = block[0].text
        for (line, isBreak) in zip(block.dropFirst(), breaks) {
            text = isBreak ? text + "\n" + line.text : join(text, line.text)
        }
        return text
    }

    /// 次の行が新しい段落か。端で折り返しただけなら false
    private static func isBreak(_ line: Line, _ next: Line, in area: CGRect) -> Bool {
        if startsItem(next.text) { return true }
        if startsLowercase(next.text) { return false }
        let em = line.box.width / max(units(line.text), 1)
        let spaceLeft = line.box.minX - area.minX
        let spaceRight = area.maxX - line.box.maxX
        let ended = line.text.last.map { terminators.contains($0) } ?? false
        // 中央ぞろえ (字幕や見出し) の行末は揃わないので、文が終わったときだけ切る
        let centered = spaceLeft > em && abs(spaceLeft - spaceRight) < em * 1.5
            || (next.box.minX - area.minX > em && abs(next.box.midX - line.box.midX) < em)
        if centered { return ended }
        // 字下げ
        if next.box.minX - line.box.minX > em * 0.8, ended || spaceRight > em * 2 { return true }
        // 次の行の最初の語が入るだけの空きがあるのに折り返していれば、書いた人の改行
        return spaceRight > firstWordUnits(next.text) * em + em * (ended ? 0.5 : 1.5)
    }

    /// 全角を 1、半角を 0.5 とした長さ
    private static func units(_ text: some StringProtocol) -> CGFloat {
        text.reduce(0) { $0 + (isWide($1) || isHangul($1) ? 1 : 0.5) }
    }

    private static func firstWordUnits(_ text: String) -> CGFloat {
        guard let first = text.first, !isWide(first) else { return 2 }
        return units(text.prefix { !$0.isWhitespace && !isWide($0) }) + 0.5
    }

    private static let terminators: Set<Character> = [
        ".", "!", "?", ":", "。", "！", "？", "：", "…", "」", "』", "\"", "”", "♪",
    ]

    private static func startsLowercase(_ text: String) -> Bool { text.first?.isLowercase ?? false }

    /// 箇条書きや番号の付いた行
    private static func startsItem(_ text: String) -> Bool {
        text.range(of: #"^([•·・●○◦■□▪▶►※★☆✓✔①-⑳]|[-–—*]\s|[(（]?\d{1,2}[.)）](\s|\D)|[(（]?[a-zA-Z][.)）]\s)"#,
                   options: .regularExpression) != nil
    }

    // MARK: - 文字

    /// 行と行をつなぐ。日本語と中国語は空白を入れず、英語などの行末のハイフンは外す
    static func join(_ left: String, _ right: String) -> String {
        guard let last = left.last, let first = right.first else { return left + right }
        if "-‐\u{00AD}".contains(last), first.isLowercase, left.dropLast().last?.isLetter == true {
            return left.dropLast() + right
        }
        return isWide(last) && isWide(first) ? left + right : left + " " + right
    }

    /// 空白で区切らない文字 (かな・漢字・全角の記号)
    private static func isWide(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x2E80...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value)
            || (0xFF00...0xFF9F).contains(value) || (0x20000...0x3FFFF).contains(value)
    }

    private static func isHangul(_ character: Character) -> Bool {
        (0xAC00...0xD7A3).contains(character.unicodeScalars.first?.value ?? 0)
    }
}
