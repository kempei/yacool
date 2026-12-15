import Foundation
import PDFKit
import Testing
@testable import Yacool

/// 行の先頭に「訳:」を付けるだけの翻訳器 (書式の印はそのまま残す)
private actor PrefixEngine: TranslationEngine {
    func translate(_ request: TranslationRequest, onUpdate: @escaping @Sendable (String) -> Void) async throws -> TranslationOutcome {
        TranslationOutcome(text: "訳:" + request.text, failedPieces: 0)
    }

    func translate(
        lines: [Segmenter.Line], request: TranslationRequest, onUpdate: @escaping @Sendable ([String]) -> Void
    ) async throws -> (lines: [String], failedPieces: Int) {
        (lines.map { $0.pieces.isEmpty ? $0.body : "訳:" + $0.body }, 0)
    }
}

struct FileTranslationTests {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    /// 作業用の空のフォルダ
    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("YacoolTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func translateAll(_ file: any TranslatableFile) -> [String?] {
        file.units.map { "訳:" + $0 }
    }

    private func readXML(_ archive: URL, _ path: String) throws -> String {
        let dir = try makeTemporaryDirectory()
        try Archive.extract(archive, to: dir)
        return try String(contentsOf: dir.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func docxUnitsKeepInlineFormattingAsTags() throws {
        let file = try OfficeFile(url: Self.fixtures.appendingPathComponent("sample.docx"), kind: .docx, directory: makeTemporaryDirectory())
        let units = file.units
        #expect(units.contains("Annual Report"))
        #expect(units.contains("The company grew <i1>very quickly</i1> last year."))
        #expect(units.contains("Visit <i1>our website</i1> for details."))
        // タブの前後は別々に訳す
        #expect(units.contains("Name"))
        #expect(units.contains("Value"))
        #expect(units.contains("Sales increased."))
        #expect(units.contains("Confidential draft"))
    }

    @Test func docxWritesTranslationsAndKeepsStructure() throws {
        let file = try OfficeFile(url: Self.fixtures.appendingPathComponent("sample.docx"), kind: .docx, directory: makeTemporaryDirectory())
        let output = try makeTemporaryDirectory().appendingPathComponent("out.docx")
        try file.write(translations: translateAll(file), target: "ja", to: output)

        let reopened = try OfficeFile(url: output, kind: .docx, directory: makeTemporaryDirectory())
        #expect(reopened.units.contains("訳:The company grew <i1>very quickly</i1> last year."))
        #expect(reopened.units.contains("訳:Visit <i1>our website</i1> for details."))
        #expect(reopened.units.contains("訳:Confidential draft"))
        #expect(reopened.units.count == file.units.count)

        let xml = try readXML(output, "word/document.xml")
        // 太字・リンク・タブが残っている
        #expect(xml.range(of: "<w:b/></w:rPr><w:t xml:space=['\"]preserve['\"]>very quickly</w:t>", options: .regularExpression) != nil)
        #expect(xml.range(of: "<w:hyperlink r:id=\"[^\"]+\"><w:r><w:t xml:space=['\"]preserve['\"]>our website</w:t>", options: .regularExpression) != nil)
        #expect(xml.contains("<w:tab/>"))
    }

    @Test func pptxUnitsAndLanguage() throws {
        let file = try OfficeFile(url: Self.fixtures.appendingPathComponent("sample.pptx"), kind: .pptx, directory: makeTemporaryDirectory())
        #expect(file.units == [
            "Quarterly Results", "Revenue rose sharply.", "Margins <i1>improved</i1> in every region.",
            "Next Steps", "Mention the new office.",
        ])
        let output = try makeTemporaryDirectory().appendingPathComponent("out.pptx")
        try file.write(translations: translateAll(file), target: "ja", to: output)
        let reopened = try OfficeFile(url: output, kind: .pptx, directory: makeTemporaryDirectory())
        #expect(reopened.units.first == "訳:Quarterly Results")
        let xml = try readXML(output, "ppt/slides/slide1.xml")
        #expect(xml.range(of: "lang=['\"]ja-JP['\"]", options: .regularExpression) != nil)
        #expect(xml.contains("b=\"1\""))
    }

    @Test func untranslatedUnitsStayAsTheyAre() throws {
        let file = try OfficeFile(url: Self.fixtures.appendingPathComponent("sample.pptx"), kind: .pptx, directory: makeTemporaryDirectory())
        let output = try makeTemporaryDirectory().appendingPathComponent("out.pptx")
        try file.write(translations: file.units.map { _ in nil }, target: "ja", to: output)
        let reopened = try OfficeFile(url: output, kind: .pptx, directory: makeTemporaryDirectory())
        #expect(reopened.units == file.units)
    }

    @Test func brokenTagsFallBackToPlainText() throws {
        let file = try OfficeFile(url: Self.fixtures.appendingPathComponent("sample.pptx"), kind: .pptx, directory: makeTemporaryDirectory())
        let translations: [String?] = file.units.map { $0.contains("<i1>") ? "利益率は<i1>すべての地域で改善" : nil }
        let output = try makeTemporaryDirectory().appendingPathComponent("out.pptx")
        try file.write(translations: translations, target: "ja", to: output)
        let reopened = try OfficeFile(url: output, kind: .pptx, directory: makeTemporaryDirectory())
        #expect(reopened.units.contains("利益率はすべての地域で改善"))
    }

    @Test func pdfBlocksGroupLinesIntoParagraphs() throws {
        let file = try PDFFile(url: Self.fixtures.appendingPathComponent("sample.pdf"))
        #expect(file.units == [
            "Travel Guide",
            "The mountain lodge offers guided walks every morning. Please tell the staff about any allergies when you book. Breakfast is served from seven to nine.",
            "The nearest station is a short bus ride away. Buses run every thirty minutes during the day.",
            "Thank you for staying with us.",
        ])
        #expect(file.blocks[0].bold)
        #expect(file.blocks[1].fontSize > 10 && file.blocks[1].fontSize < 12)
    }

    @Test func pdfWritesTranslatedText() throws {
        let file = try PDFFile(url: Self.fixtures.appendingPathComponent("sample.pdf"))
        let output = try makeTemporaryDirectory().appendingPathComponent("out.pdf")
        try file.write(translations: file.units.map { _ in "山小屋では毎朝ガイド付きの散策があります。" }, target: "ja", to: output)
        let document = try #require(PDFDocument(url: output))
        #expect(document.pageCount == 2)
        #expect(document.page(at: 1)?.string?.contains("山小屋では毎朝") == true)
    }

    @Test func joinsHyphenatedAndCJKLines() {
        #expect(PDFFile.join(["An inter-", "national meeting"]) == "An international meeting")
        #expect(PDFFile.join(["first line", "second line"]) == "first line second line")
        #expect(PDFFile.join(["日本語の", "文章です。"]) == "日本語の文章です。")
    }

    @Test func outputNameAddsLanguageAndAvoidsOverwriting() throws {
        let dir = try makeTemporaryDirectory()
        let source = dir.appendingPathComponent("report.docx")
        #expect(FileTranslation.outputURL(for: source, target: "ja").lastPathComponent == "report_ja.docx")
        try Data().write(to: dir.appendingPathComponent("report_ja.docx"))
        #expect(FileTranslation.outputURL(for: source, target: "ja").lastPathComponent == "report_ja 2.docx")
        #expect(FileTranslation.outputURL(for: source, target: "en").lastPathComponent == "report_en.docx")
    }

    @Test func batchesSplitLongInput() {
        let lines = FileTranslation.lines(for: (0..<10).map { _ in String(repeating: "word ", count: 100) })
        let batches = FileTranslation.batches(lines, limit: 1200)
        #expect(batches.count == 5)
        #expect(batches.flatMap { Array($0) } == Array(0..<10))
    }

    @MainActor
    @Test func jobTranslatesFileEndToEnd() async throws {
        let dir = try makeTemporaryDirectory()
        let source = dir.appendingPathComponent("slides.pptx")
        try FileManager.default.copyItem(at: Self.fixtures.appendingPathComponent("sample.pptx"), to: source)
        let job = FileTranslationJob(source: source, engineKind: .local)
        job.start(engine: PrefixEngine()) { sample in
            TranslationRequest(text: sample, source: "en", target: "ja", formality: nil, glossary: [])
        }
        for _ in 0..<500 where job.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(job.phase == .done(dir.appendingPathComponent("slides_ja.pptx")))
        #expect(job.completed == 5 && job.total == 5)
        let reopened = try OfficeFile(url: dir.appendingPathComponent("slides_ja.pptx"), kind: .pptx, directory: makeTemporaryDirectory())
        #expect(reopened.units.allSatisfy { $0.hasPrefix("訳:") })
    }
}

/// PdfCraft (pdfcraft-cli) があるときだけ動かす。
/// 入れていない Mac では、環境変数 TEST_RUNNER_YAKU_PDFCRAFT_CLI に pdfcraft-cli の場所を渡して動かせる。
@Suite(.enabled(if: PdfCraft.locate() != nil, "pdfcraft-cli が見つからない"))
struct PdfCraftTests {
    private static let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/sample.pdf")

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("YacoolTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func open() throws -> PdfCraftPDFFile {
        try PdfCraftPDFFile(url: Self.sample, cli: #require(PdfCraft.locate()), work: makeTemporaryDirectory())
    }

    private static let translations = [
        "旅行ガイド",
        "山小屋では毎朝ガイド付きの散策を行っています。予約の際はアレルギーの有無をお知らせください。朝食は7時から9時までです。",
        "最寄り駅まではバスですぐです。日中は30分ごとにバスが運行しています。",
        "ご宿泊いただきありがとうございました。",
    ]

    @Test func readsTheSameParagraphsAsPDFKit() throws {
        let file = try open()
        #expect(file.units == (try PDFFile(url: Self.sample)).units)
        #expect(file.paragraphs[0].bold)
        #expect(file.paragraphs.map(\.page) == [1, 1, 1, 2])
    }

    @Test func replacesTextInPlace() throws {
        let file = try open()
        let output = try makeTemporaryDirectory().appendingPathComponent("out.pdf")
        try file.write(translations: Self.translations, target: "ja", to: output)
        #expect(file.fallbackCount == 0)

        let document = try #require(PDFDocument(url: output))
        let first = try #require(document.page(at: 0)?.string)
        #expect(first.contains("旅行ガイド"))
        #expect(first.contains("最寄り駅まではバス"))
        // 元の英文はファイルから消える (白く塗って隠すのではない)
        #expect(!first.contains("mountain"))
        #expect(!first.contains("Travel Guide"))
        // ページ番号は残す
        #expect(first.contains("1"))
        #expect(document.page(at: 1)?.string?.contains("ご宿泊いただき") == true)
    }

    @Test func dropsCharactersNoFontHas() throws {
        let file = try open()
        let output = try makeTemporaryDirectory().appendingPathComponent("out.pdf")
        var translations: [String?] = Self.translations
        // どのフォントにもない文字 (絵文字) は PdfCraft に断られるので、除いて書き換える
        translations[0] = "旅行ガイド 😀"
        try file.write(translations: translations, target: "ja", to: output)
        #expect(file.fallbackCount == 0)
        #expect(file.droppedCount == 1)
        #expect(file.resultNote?.contains("省きました") == true)

        let first = try #require(PDFDocument(url: output)?.page(at: 0)?.string)
        #expect(first.contains("旅行ガイド"))
        #expect(!first.contains("Travel Guide"))
        #expect(first.contains("最寄り駅まではバス"))
    }

    @Test func readsMissingCharactersFromRefusal() {
        let message = "the BIZ UDPGothic fallback font has no glyph for 😀 (U+1F600), and no fallback face covers the text"
        #expect(PdfCraftPDFFile.missingCharacters(in: message).contains("😀"))
        #expect(PdfCraftPDFFile.missingCharacters(in: "page is read-only").isEmpty)
    }

    @Test func refusedParagraphsAreDrawnOverWhiteInPlace() throws {
        // 白く塗る場所: PdfCraft の位置 (左上原点) を PDF の座標 (左下原点) に直すと、PDFKit で読んだ位置と合う
        let file = try open()
        let expected = try PDFFile(url: Self.sample).blocks[0].rect
        let title = file.paragraphs[0]
        let page = try #require(PDFDocument(url: Self.sample)?.page(at: 0))
        let converted = page.bounds(for: .cropBox).maxY - title.rect.maxY
        #expect(abs(converted - expected.minY) < 6)
        #expect(abs(title.rect.minX - expected.minX) < 2)
    }

    @Test func translationJobUsesPdfCraftForPDF() throws {
        let file = try FileTranslation.open(Self.sample, work: makeTemporaryDirectory())
        #expect(file is PdfCraftPDFFile)
    }
}
