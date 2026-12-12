import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
typealias PlatformFont = UIFont
#elseif canImport(AppKit)
import AppKit
typealias PlatformFont = NSFont
#endif

/// 文字単位の書式。翻訳では `<iN>…</iN>` の印に置き換えてモデルに渡し、訳文で戻す。
struct InlineStyle: Hashable, Sendable {
    var bold = false
    var italic = false
    var monospace = false
    var underline = false
    var strikethrough = false
    var link: URL?
    /// 本文サイズに対する倍率 (見出しなど)。1 なら本文と同じ
    var scale: Double = 1
    /// 上付き (+) / 下付き (-)
    var baseline: Int = 0

    var isPlain: Bool { self == InlineStyle() }

    /// 行全体にかかる書式 (見出しの大きさ・太字など) を除いた部分
    func subtracting(_ base: InlineStyle) -> InlineStyle {
        var s = self
        if base.bold { s.bold = false }
        if base.italic { s.italic = false }
        if base.monospace { s.monospace = false }
        if base.underline { s.underline = false }
        if base.strikethrough { s.strikethrough = false }
        if base.link == link { s.link = nil }
        if base.scale == scale { s.scale = 1 }
        if base.baseline == baseline { s.baseline = 0 }
        return s
    }

    func merged(over base: InlineStyle) -> InlineStyle {
        var s = base
        s.bold = s.bold || bold
        s.italic = s.italic || italic
        s.monospace = s.monospace || monospace
        s.underline = s.underline || underline
        s.strikethrough = s.strikethrough || strikethrough
        if let link { s.link = link }
        if scale != 1 { s.scale = scale }
        if baseline != 0 { s.baseline = baseline }
        return s
    }
}

/// 訳文に含まれる `<iN>` 印の解析
enum PlaceholderTags {
    struct Run: Equatable {
        var text: String
        /// 外側から順に、かかっている印の ID
        var ids: [Int]
    }

    private static let tagPattern = try! NSRegularExpression(pattern: "<(/?)i(\\d+)>")

    static func ids(in text: String) -> Set<Int> {
        let range = NSRange(text.startIndex..., in: text)
        return Set(tagPattern.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 2), in: text).flatMap { Int(text[$0]) }
        })
    }

    /// 印を取り除いた文字列
    static func strip(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return tagPattern.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    /// 印で区切られた文字列に分ける。入れ子が崩れていたら nil。
    /// - Parameter lenient: 生成途中の文字列用。閉じていない印や未知の印を許し、途中で切れた印は隠す
    static func parse(_ text: String, known: Set<Int>? = nil, lenient: Bool = false) -> [Run]? {
        var runs: [Run] = []
        var stack: [Int] = []
        var position = text.startIndex
        let range = NSRange(text.startIndex..., in: text)
        for match in tagPattern.matches(in: text, range: range) {
            guard let whole = Range(match.range, in: text),
                  let slash = Range(match.range(at: 1), in: text),
                  let idRange = Range(match.range(at: 2), in: text),
                  let id = Int(text[idRange]) else { continue }
            if let known, !known.contains(id) {
                if lenient { continue }
                return nil
            }
            if whole.lowerBound > position {
                runs.append(Run(text: String(text[position..<whole.lowerBound]), ids: stack))
            }
            position = whole.upperBound
            if text[slash].isEmpty {
                if stack.contains(id) && !lenient { return nil }
                stack.append(id)
            } else if let last = stack.last, last == id {
                stack.removeLast()
            } else if lenient {
                stack.removeAll { $0 == id }
            } else {
                return nil
            }
        }
        if !stack.isEmpty && !lenient { return nil }
        var tail = String(text[position...])
        if lenient, let open = tail.lastIndex(of: "<"), !tail[open...].contains(">") {
            tail = String(tail[..<open]) // 生成途中で切れた印
        }
        if !tail.isEmpty { runs.append(Run(text: tail, ids: stack)) }
        return runs
    }

    /// 訳文の印が原文と整合しているか (未知の ID が無く、入れ子が正しく、同じ印を二度使っていない)
    static func isValid(output: String, source: String) -> Bool {
        let sourceIDs = ids(in: source)
        guard parse(output, known: sourceIDs) != nil else { return false }
        // 同じ印が 2 回以上開かれていないか
        var opened: Set<Int> = []
        let range = NSRange(output.startIndex..., in: output)
        for match in tagPattern.matches(in: output, range: range) {
            guard let slash = Range(match.range(at: 1), in: output), output[slash].isEmpty,
                  let idRange = Range(match.range(at: 2), in: output), let id = Int(output[idRange]) else { continue }
            if !opened.insert(id).inserted { return false }
        }
        return true
    }
}

/// 書式付きの原文を翻訳用の行に分け、訳文から書式付きの文字列を組み立てる。
/// NSAttributedString は不変のもの (attributedSubstring の結果) しか持たないので送ってよい
struct RichPlan: @unchecked Sendable {
    struct Line {
        /// 行頭の記号 (箇条書きの「•」や番号、インデント)。翻訳しない
        var leading: NSAttributedString
        /// `<iN>` 印入りの本文
        var body: String
        /// 行全体にかかる書式 (見出しなど)
        var base: InlineStyle
        /// 印 ID ごとの書式 (base との差分)
        var styles: [Int: InlineStyle]
    }

    var lines: [Line]
    static let baseFontSize: Double = 20

    // MARK: - 原文 → 印付きテキスト

    static func style(of attributes: [NSAttributedString.Key: Any]) -> InlineStyle {
        var style = InlineStyle()
        if let font = attributes[.font] as? PlatformFont {
            #if canImport(UIKit)
            let traits = font.fontDescriptor.symbolicTraits
            style.bold = traits.contains(.traitBold)
            style.italic = traits.contains(.traitItalic)
            style.monospace = traits.contains(.traitMonoSpace)
            #else
            let traits = font.fontDescriptor.symbolicTraits
            style.bold = traits.contains(.bold)
            style.italic = traits.contains(.italic)
            style.monospace = traits.contains(.monoSpace)
            #endif
            let ratio = Double(font.pointSize) / baseFontSize
            style.scale = abs(ratio - 1) < 0.08 ? 1 : (ratio * 20).rounded() / 20
        }
        if let url = attributes[.link] as? URL {
            style.link = url
        } else if let string = attributes[.link] as? String {
            style.link = URL(string: string)
        }
        if let underline = attributes[.underlineStyle] as? Int, underline != 0, style.link == nil {
            style.underline = true
        }
        if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 { style.strikethrough = true }
        if let offset = attributes[.baselineOffset] as? Double, offset != 0 { style.baseline = offset > 0 ? 1 : -1 }
        return style
    }

    /// 箇条書きの記号・番号とその後のタブを行頭として切り出す
    private static func leadingLength(of line: String) -> Int {
        var count = 0
        var chars = Substring(line)
        // インデント
        while let c = chars.first, c == " " || c == "\t" || c == "\u{3000}" { count += 1; chars = chars.dropFirst() }
        // 記号 (•◦▪-*) または番号 (1. 1) a.)
        let bullets: Set<Character> = ["•", "◦", "▪", "‣", "⁃", "◆", "■", "●", "○", "-", "*", "・"]
        if let c = chars.first, bullets.contains(c),
           let next = chars.dropFirst().first, next == " " || next == "\t" {
            count += 2; chars = chars.dropFirst(2)
        } else {
            let marker = chars.prefix(while: { $0.isNumber || ($0.isLetter && $0.isASCII) })
            let rest = chars.dropFirst(marker.count)
            if !marker.isEmpty, marker.count <= 3, let p = rest.first, p == "." || p == ")",
               let sep = rest.dropFirst().first, sep == " " || sep == "\t" {
                count += marker.count + 2; chars = rest.dropFirst(2)
            }
        }
        while let c = chars.first, c == " " || c == "\t" { count += 1; chars = chars.dropFirst() }
        return count
    }

    init(document: NSAttributedString) {
        let string = document.string as NSString
        var lines: [Line] = []
        var location = 0
        repeat {
            let lineRange = string.lineRange(for: NSRange(location: location, length: 0))
            var contentRange = lineRange
            // 改行文字を除く
            while contentRange.length > 0 {
                let last = string.character(at: contentRange.location + contentRange.length - 1)
                if last == 0x0A || last == 0x0D || last == 0x2028 || last == 0x2029 { contentRange.length -= 1 } else { break }
            }
            lines.append(Self.makeLine(document.attributedSubstring(from: contentRange)))
            location = NSMaxRange(lineRange)
        } while location < string.length
        // 末尾が改行で終わる場合の空行
        if string.length > 0, let last = (document.string as String).last, last.isNewline {
            lines.append(Line(leading: NSAttributedString(), body: "", base: InlineStyle(), styles: [:]))
        }
        self.lines = lines
    }

    private static func makeLine(_ line: NSAttributedString) -> Line {
        let text = line.string
        let leadLength = (String(text.prefix(leadingLength(of: text))) as NSString).length
        let leading = line.attributedSubstring(from: NSRange(location: 0, length: leadLength))
        let body = line.attributedSubstring(from: NSRange(location: leadLength, length: line.length - leadLength))

        // 書式ごとの連続部分を集める
        var runs: [(String, InlineStyle)] = []
        body.enumerateAttributes(in: NSRange(location: 0, length: body.length)) { attrs, range, _ in
            let piece = (body.string as NSString).substring(with: range)
            let style = Self.style(of: attrs)
            if let last = runs.last, last.1 == style {
                runs[runs.count - 1].0 += piece
            } else {
                runs.append((piece, style))
            }
        }
        // 空白だけの部分は直前の書式を引き継がない (印を増やさない)
        let visibleRuns = runs.filter { !$0.0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = visibleRuns.first else {
            return Line(leading: leading, body: body.string, base: InlineStyle(), styles: [:])
        }
        // すべての部分に共通する書式を行全体の書式にする (見出し・全体が太字の行など)
        var base = first.1
        for (_, style) in visibleRuns.dropFirst() {
            base.bold = base.bold && style.bold
            base.italic = base.italic && style.italic
            base.monospace = base.monospace && style.monospace
            base.underline = base.underline && style.underline
            base.strikethrough = base.strikethrough && style.strikethrough
            if base.link != style.link { base.link = nil }
            if base.scale != style.scale { base.scale = 1 }
            if base.baseline != style.baseline { base.baseline = 0 }
        }

        var tagged = ""
        var styles: [Int: InlineStyle] = [:]
        var nextID = 1
        for (piece, style) in runs {
            let diff = style.subtracting(base)
            if diff.isPlain || piece.trimmingCharacters(in: .whitespaces).isEmpty {
                tagged += piece
                continue
            }
            // 印の外側に空白を出す (モデルが空白を落としやすいため)
            let lead = String(piece.prefix(while: { $0 == " " }))
            let trail = String(piece.reversed().prefix(while: { $0 == " " }))
            let core = String(piece.dropFirst(lead.count).dropLast(trail.count))
            styles[nextID] = diff
            tagged += "\(lead)<i\(nextID)>\(core)</i\(nextID)>\(trail)"
            nextID += 1
        }
        return Line(leading: leading, body: tagged, base: base, styles: styles)
    }

    /// 翻訳器に渡す行 (原文の行頭はそのまま残す)
    var segmenterLines: [Segmenter.Line] {
        lines.map { line in
            let body = line.body.trimmingCharacters(in: .whitespaces)
            let translatable = TextSanitizer.hasTranslatableText(PlaceholderTags.strip(body))
            return Segmenter.Line(
                leading: "",
                body: body,
                pieces: translatable ? Segmenter.pieces(of: body) : [])
        }
    }

    // MARK: - 訳文 → 書式付き文字列

    /// 訳文の行から SwiftUI 表示用の文字列を作る。生成途中の訳文にも使える
    func render(_ outputs: [String], partial: Bool = false) -> AttributedString {
        render(outputs, lines: lines.indices)
    }

    /// 一部の行だけを組み立てる。outputs は range の先頭の行から順に並べた訳文
    func render(_ outputs: [String], lines range: Range<Int>) -> AttributedString {
        var result = AttributedString()
        for (offset, index) in range.enumerated() {
            let line = lines[index]
            if offset > 0 { result += AttributedString("\n") }
            if line.leading.length > 0 {
                var leading = AttributedString(line.leading.string)
                Self.apply(line.base.merged(over: Self.style(of: line.leading.attributes(at: 0, effectiveRange: nil))), to: &leading)
                result += leading
            }
            let output = offset < outputs.count ? outputs[offset] : ""
            let runs = PlaceholderTags.parse(output, known: Set(line.styles.keys), lenient: true)
                ?? [PlaceholderTags.Run(text: PlaceholderTags.strip(output), ids: [])]
            for run in runs {
                var piece = AttributedString(run.text)
                var style = line.base
                for id in run.ids { if let s = line.styles[id] { style = s.merged(over: style) } }
                Self.apply(style, to: &piece)
                result += piece
            }
        }
        return result
    }

    static func apply(_ style: InlineStyle, to string: inout AttributedString) {
        let size = baseFontSize * style.scale * (style.baseline != 0 ? 0.75 : 1)
        var font = Font.system(size: size, weight: style.bold ? .bold : .regular, design: style.monospace ? .monospaced : .default)
        if style.italic { font = font.italic() }
        string.font = font
        if let link = style.link { string.link = link }
        if style.underline { string.underlineStyle = .single }
        if style.strikethrough { string.strikethroughStyle = .single }
        if style.baseline != 0 { string.baselineOffset = style.baseline > 0 ? size * 0.4 : -size * 0.2 }
    }

    /// コピーや入れ替え用に、表示用の文字列をプラットフォームの書式付き文字列に変換する
    @MainActor
    static func platformString(plan: RichPlan, outputs: [String]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, line) in plan.lines.enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n", attributes: RichText.baseAttributes)) }
            if line.leading.length > 0 { result.append(line.leading) }
            let output = index < outputs.count ? outputs[index] : ""
            let runs = PlaceholderTags.parse(output, known: Set(line.styles.keys), lenient: true)
                ?? [PlaceholderTags.Run(text: PlaceholderTags.strip(output), ids: [])]
            for run in runs {
                var style = line.base
                for id in run.ids { if let s = line.styles[id] { style = s.merged(over: style) } }
                result.append(NSAttributedString(string: run.text, attributes: RichText.attributes(for: style)))
            }
        }
        return result
    }
}
