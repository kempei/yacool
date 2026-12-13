#if os(macOS)
import AppKit
import CoreText
import PDFKit

/// PDF の文章を訳文に置き換える。
///
/// PDF の中の文字は位置を指定して描いただけのものなので、文書の構造は書き換えず、
/// 元のページの上で段落 (近い行のまとまり) の場所を白く塗り、その中に訳文を描く。
/// 訳文が長くて収まらないときは文字を小さくする。画像だけの PDF (スキャンしたもの) は訳せない。
final class PDFFile: TranslatableFile {
    struct Block {
        var page: Int
        /// ページの座標 (左下が原点)
        var rect: CGRect
        var text: String
        var fontSize: CGFloat
        var bold: Bool
        var color: NSColor
    }

    private let document: PDFDocument
    private(set) var blocks: [Block] = []

    var units: [String] { blocks.map(\.text) }

    init(url: URL) throws {
        guard let document = PDFDocument(url: url) else { throw FileTranslationError.unreadable }
        if document.isLocked { throw FileTranslationError.locked }
        self.document = document
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            blocks += Self.blocks(on: page, index: index)
        }
        if blocks.isEmpty { throw FileTranslationError.noText }
    }

    // MARK: - 読み取り

    private struct Line {
        var rect: CGRect
        var text: String
        var fontSize: CGFloat
        var bold: Bool
        var color: NSColor
    }

    private static func blocks(on page: PDFPage, index: Int) -> [Block] {
        guard let selection = page.selection(for: page.bounds(for: .mediaBox)) else { return [] }
        var lines: [Line] = []
        for line in selection.selectionsByLine() {
            let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rect = line.bounds(for: page)
            guard !text.isEmpty, rect.width > 0, rect.height > 0 else { continue }
            var size = rect.height * 0.8
            var bold = false
            var color = NSColor.black
            if let attributed = line.attributedString, attributed.length > 0 {
                let attributes = attributed.attributes(at: attributed.length / 2, effectiveRange: nil)
                if let font = attributes[.font] as? NSFont {
                    size = font.pointSize
                    bold = font.fontDescriptor.symbolicTraits.contains(.bold)
                        || (font.fontName.range(of: "bold", options: .caseInsensitive) != nil)
                }
                if let c = attributes[.foregroundColor] as? NSColor { color = c }
            }
            lines.append(Line(rect: rect, text: text, fontSize: size, bold: bold, color: color))
        }
        return group(lines).compactMap { group in
            let text = join(group.map(\.text))
            guard FileTranslation.needsTranslation(text) else { return nil }
            let rect = group.dropFirst().reduce(group[0].rect) { $0.union($1.rect) }
            let size = group.map(\.fontSize).sorted()[group.count / 2]
            return Block(page: index, rect: rect, text: text, fontSize: size,
                         bold: group.allSatisfy(\.bold), color: group[0].color)
        }
    }

    /// 近い行を段落にまとめる (文字の大きさが同じくらいで、行間が狭く、左右の位置が重なる行)
    private static func group(_ lines: [Line]) -> [[Line]] {
        var groups: [[Line]] = []
        for line in lines {
            if let last = groups.last?.last {
                let similarSize = abs(line.fontSize - last.fontSize) <= max(line.fontSize, last.fontSize) * 0.15
                let gap = last.rect.minY - line.rect.maxY
                let closeBelow = gap > -last.rect.height * 0.5 && gap < max(line.fontSize, last.fontSize) * 0.9
                let overlaps = line.rect.minX < last.rect.maxX && line.rect.maxX > last.rect.minX
                if similarSize && closeBelow && overlaps {
                    groups[groups.count - 1].append(line)
                    continue
                }
            }
            groups.append([line])
        }
        return groups
    }

    /// 行をつなぐ。行末のハイフンで切れた英単語は戻し、日本語などは空白を入れない
    static func join(_ lines: [String]) -> String {
        var result = ""
        for line in lines {
            guard let last = result.last else { result = line; continue }
            if last == "-", let first = line.first, first.isLowercase,
               result.dropLast().last?.isLetter == true {
                result.removeLast()
                result += line
            } else if isCJK(last) || line.first.map(isCJK) == true {
                result += line
            } else {
                result += " " + line
            }
        }
        return result
    }

    private static func isCJK(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    // MARK: - 書き出し

    func write(translations: [String?], target: String, to url: URL) throws {
        var byPage: [Int: [(Block, String)]] = [:]
        for (block, translation) in zip(blocks, translations) {
            guard let translation, !translation.isEmpty else { continue }
            byPage[block.page, default: []].append((block, PlaceholderTags.strip(translation)))
        }
        try Self.overlay(document, byPage: byPage, to: url)
    }

    /// 元のページを描き、ブロックの場所を白く塗って訳文を描いた PDF を書き出す
    static func overlay(_ document: PDFDocument, byPage: [Int: [(Block, String)]], to url: URL) throws {
        var box = CGRect.zero
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw FileTranslationError.unwritable }
        var rotations: [Int: Int] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), let ref = page.pageRef else { continue }
            var mediaBox = page.bounds(for: .mediaBox)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)]
            context.beginPDFPage(info as CFDictionary)
            context.drawPDFPage(ref)
            for (block, text) in byPage[index] ?? [] {
                draw(text, in: block, context: context)
            }
            context.endPDFPage()
            if page.rotation != 0 { rotations[index] = page.rotation }
        }
        context.closePDF()

        // ページの向き (回転) を元に合わせる
        if !rotations.isEmpty, let output = PDFDocument(url: url) {
            for (index, rotation) in rotations { output.page(at: index)?.rotation = rotation }
            output.write(to: url)
        }
    }

    private static func draw(_ text: String, in block: Block, context: CGContext) {
        // 元の文字が少しはみ出していても隠れるよう、少し広く塗る
        let cover = block.rect.insetBy(dx: -1.5, dy: -1.5)
        context.saveGState()
        context.setFillColor(NSColor.white.cgColor)
        context.fill(cover)

        var size = block.fontSize
        var framesetter: CTFramesetter
        var height: CGFloat
        repeat {
            let font = NSFont.systemFont(ofSize: size, weight: block.bold ? .bold : .regular)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributed = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: block.color, .paragraphStyle: paragraph,
            ])
            framesetter = CTFramesetterCreateWithAttributedString(attributed)
            height = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, CFRange(), nil, CGSize(width: block.rect.width, height: .greatestFiniteMagnitude), nil).height
            if height <= block.rect.height + 1 || size <= 4 { break }
            size *= 0.92
        } while true

        // 上に寄せて描く (PDF の座標は下が原点)
        let frameRect = CGRect(x: block.rect.minX, y: block.rect.maxY - max(height, block.rect.height),
                               width: block.rect.width, height: max(height, block.rect.height))
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: frameRect, transform: nil), nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}
#endif
