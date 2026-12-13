#if os(macOS)
import AppKit
import PDFKit

/// PdfCraft で PDF の文章を訳文に置き換える。
///
/// 元の文字を描く命令そのものを書き換えるので、背景や色はそのまま残り、元の文章はファイルから消える。
/// 日本語の字形は PdfCraft が持っているフォントから補う。PdfCraft が書き換えを断った段落
/// (どのフォントにもない文字があるときなど) だけ、`PDFFile` と同じく白く塗って上から描く。
final class PdfCraftPDFFile: TranslatableFile {
    struct Paragraph {
        var page: Int
        /// text_paragraphs が付けた番号
        var number: Int
        var text: String
        /// ページの左上を原点とした位置 (ポイント)
        var rect: CGRect
        var fontSize: CGFloat
        var bold: Bool
    }

    private let session: PdfCraft.Session
    private let work: URL
    private let input: URL
    private(set) var paragraphs: [Paragraph] = []
    /// 書き換えを断られて白く塗った段落の数
    private(set) var fallbackCount = 0
    /// 描けない文字を除いて書き換えた回数
    private(set) var droppedCount = 0

    var units: [String] { paragraphs.map(\.text) }

    var resultNote: String? {
        var note = "PDF の文字を PdfCraft で訳文に書き換えました。背景や文字の色はそのまま残っています。"
        if droppedCount > 0 {
            note += "フォントにない文字 (絵文字など) は省きました。"
        }
        if fallbackCount > 0 {
            note += "書き換えられなかった \(fallbackCount) 段落は、白く塗った上に訳文を描いています。"
        }
        return note
    }

    /// - Parameters:
    ///   - cli: pdfcraft-cli
    ///   - work: 作業用の空のフォルダ。PdfCraft はこの中しか読み書きしない
    init(url: URL, cli: URL, work: URL) throws {
        self.work = work
        input = work.appendingPathComponent("source.pdf")
        try FileManager.default.copyItem(at: url, to: input)
        session = try PdfCraft.Session(cli: cli, root: work)

        let opened: Any
        do {
            opened = try session.call("doc_open", ["path": input.path])
        } catch PdfCraft.Failure.tool {
            // パスワードが要る PDF は、開くときに断られる
            if PDFDocument(url: url)?.isLocked == true { throw FileTranslationError.locked }
            throw FileTranslationError.unreadable
        }
        guard let info = Self.first(opened), let pages = info["pages"] as? Int else {
            throw FileTranslationError.unreadable
        }
        if info["editable"] as? Bool == false { throw FileTranslationError.locked }

        for page in 1...max(pages, 1) {
            // まとめて描かれた文字 (Form XObject) を編集できるようにする。何もない頁では断られるが問題ない
            _ = try? session.call("text_prepare", ["doc": 1, "page": page])
            guard let listed = try? session.call("text_paragraphs", ["doc": 1, "page": page]),
                  let list = Self.first(listed)?["paragraphs"] as? [[String: Any]] else { continue }
            for item in list {
                guard let number = item["paragraph"] as? Int else { continue }
                let rows = (item["editor_text"] as? String)?.components(separatedBy: "\n")
                let text = rows.map(PDFFile.join) ?? (item["text"] as? String ?? "")
                guard FileTranslation.needsTranslation(text) else { continue }
                let r = (item["rect"] as? [Double]) ?? []
                let rect = r.count == 4 ? CGRect(x: r[0], y: r[1], width: r[2] - r[0], height: r[3] - r[1]) : .zero
                let font = item["font"] as? String ?? ""
                paragraphs.append(Paragraph(
                    page: page, number: number, text: text, rect: rect,
                    fontSize: CGFloat(item["size"] as? Double ?? 11),
                    bold: font.range(of: "bold", options: .caseInsensitive) != nil))
            }
        }
        if paragraphs.isEmpty { throw FileTranslationError.noText }
    }

    func write(translations: [String?], target: String, to url: URL) throws {
        defer { session.close() }
        var refused: [(Paragraph, String)] = []
        for (paragraph, translation) in zip(paragraphs, translations) {
            guard let translation else { continue }
            let text = PlaceholderTags.strip(translation).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if !edit(paragraph, text: text) { refused.append((paragraph, text)) }
        }

        let edited = work.appendingPathComponent("translated.pdf")
        do {
            _ = try session.call("doc_save", ["doc": 1, "path": edited.path, "full": true])
        } catch {
            throw FileTranslationError.unwritable
        }

        fallbackCount = refused.count
        if refused.isEmpty {
            do {
                try FileManager.default.moveItem(at: edited, to: url)
            } catch {
                throw FileTranslationError.unwritable
            }
            return
        }

        // 断られた段落は、書き換えた PDF の上で白く塗って描く
        guard let document = PDFDocument(url: edited) else { throw FileTranslationError.unwritable }
        var byPage: [Int: [(PDFFile.Block, String)]] = [:]
        for (paragraph, text) in refused {
            guard let page = document.page(at: paragraph.page - 1) else { continue }
            let box = page.bounds(for: .cropBox)
            // 左上が原点の位置を、PDF の座標 (左下が原点) に直す
            let rect = CGRect(x: box.minX + paragraph.rect.minX, y: box.maxY - paragraph.rect.maxY,
                              width: paragraph.rect.width, height: paragraph.rect.height)
            let block = PDFFile.Block(page: paragraph.page - 1, rect: rect, text: paragraph.text,
                                      fontSize: paragraph.fontSize, bold: paragraph.bold, color: .black)
            byPage[block.page, default: []].append((block, text))
        }
        try PDFFile.overlay(document, byPage: byPage, to: url)
    }

    /// 段落を書き換える。描けない文字 (どのフォントにもない絵文字など) があると断られるので、
    /// PdfCraft が知らせてきた文字を除いてやり直す。それでも断られたら false
    private func edit(_ paragraph: Paragraph, text: String) -> Bool {
        var text = text
        for _ in 0..<8 {
            do {
                _ = try session.call("text_edit", [
                    "doc": 1, "page": paragraph.page, "paragraph": paragraph.number, "text": text,
                ])
                return true
            } catch PdfCraft.Failure.tool(let message) {
                let missing = Self.missingCharacters(in: message)
                let trimmed = String(String.UnicodeScalarView(text.unicodeScalars.filter { !missing.contains($0) }))
                    .trimmingCharacters(in: .whitespaces)
                guard !missing.isEmpty, trimmed != text, !trimmed.isEmpty else { return false }
                text = trimmed
                droppedCount += 1
            } catch {
                return false
            }
        }
        return false
    }

    /// 「… has no glyph for 😀 (U+1F600) …」のような断りの理由から、描けない文字を取り出す
    static func missingCharacters(in message: String) -> Set<Unicode.Scalar> {
        var result: Set<Unicode.Scalar> = []
        let pattern = /U\+([0-9A-Fa-f]{4,6})/
        for match in message.matches(of: pattern) {
            if let value = UInt32(match.1, radix: 16), let scalar = Unicode.Scalar(value) {
                result.insert(scalar)
            }
        }
        // 絵文字の見た目を変える印 (異体字セレクタ・結合子) も一緒に除く
        if !result.isEmpty { result.formUnion(["\u{FE0F}", "\u{FE0E}", "\u{200D}"]) }
        return result
    }

    /// 道具の結果は 1 件の配列で返ることがある
    private static func first(_ json: Any) -> [String: Any]? {
        if let object = json as? [String: Any] { return object }
        return (json as? [Any])?.first as? [String: Any]
    }
}
#endif
