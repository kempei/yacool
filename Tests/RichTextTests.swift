import Foundation
import SwiftUI
import Testing
@testable import Yacool

@Suite struct PlaceholderTagTests {
    @Test func parsesNestedRuns() throws {
        let runs = try #require(PlaceholderTags.parse("a<i1>b<i2>c</i2></i1>d", known: [1, 2]))
        #expect(runs == [
            .init(text: "a", ids: []), .init(text: "b", ids: [1]), .init(text: "c", ids: [1, 2]), .init(text: "d", ids: []),
        ])
    }

    @Test func rejectsBrokenOutput() {
        #expect(!PlaceholderTags.isValid(output: "<i1>a</i2>", source: "<i1>a</i1><i2>b</i2>"))
        #expect(!PlaceholderTags.isValid(output: "<i1>a", source: "<i1>a</i1>"))
        #expect(!PlaceholderTags.isValid(output: "<i3>a</i3>", source: "<i1>a</i1>"))
        #expect(!PlaceholderTags.isValid(output: "<i1>a</i1><i1>b</i1>", source: "<i1>a</i1>"))
        #expect(PlaceholderTags.isValid(output: "x <i1>a</i1>", source: "<i1>a</i1> y"))
        // 印を落としただけなら整合はしている (書式が付かないだけ)
        #expect(PlaceholderTags.isValid(output: "ab", source: "<i1>a</i1>b"))
    }

    @Test func lenientParseHidesHalfTag() throws {
        let runs = try #require(PlaceholderTags.parse("<i1>速い</i1>キツネ<i", known: [1], lenient: true))
        #expect(runs.map(\.text).joined() == "速いキツネ")
    }

    @Test func segmenterDoesNotCutInsideTags() {
        let sentence = "This is a sentence that is long enough for the test. "
        let text = String(repeating: sentence, count: 6) + "<i1>Bold one. Still bold.</i1> " + String(repeating: sentence, count: 8)
        for piece in Segmenter.pieces(of: text) {
            #expect(PlaceholderTags.parse(piece, known: [1]) != nil, "\(piece)")
        }
    }
}

@MainActor
@Suite struct RichPlanTests {
    let html = """
    <h1>Release notes</h1>
    <p>The <b>new</b> version supports <a href="https://example.com/docs">offline mode</a>.</p>
    <ul><li>Faster <i>startup</i></li><li>Bug fixes</li></ul>
    """

    @Test func importsHTMLWithFormatting() throws {
        let document = try #require(RichText.fromHTML(html))
        #expect(RichText.hasFormatting(document))
        #expect(document.string.contains("Release notes"))
        #expect(!document.string.hasSuffix("\n"))
    }

    @Test func buildsTaggedLines() throws {
        let plan = RichPlan(document: try #require(RichText.fromHTML(html)))
        let bodies = plan.lines.map(\.body).filter { !$0.isEmpty }
        // 見出しは行全体の書式になり、印は付かない
        let heading = try #require(plan.lines.first { $0.body.contains("Release notes") })
        #expect(heading.body == "Release notes")
        #expect(heading.base.bold || heading.base.scale > 1)
        // 段落の太字とリンクは印になる
        let paragraph = try #require(bodies.first { $0.contains("version") })
        #expect(paragraph == "The <i1>new</i1> version supports <i2>offline mode</i2>.")
        let paragraphLine = try #require(plan.lines.first { $0.body == paragraph })
        #expect(paragraphLine.styles[1]?.bold == true)
        #expect(paragraphLine.styles[2]?.link == URL(string: "https://example.com/docs"))
        // 箇条書きの記号は行頭として残し、翻訳しない
        let item = try #require(plan.lines.first { $0.body.contains("startup") })
        #expect(item.leading.string.contains("•"))
        #expect(item.body == "Faster <i1>startup</i1>")
    }

    @Test func rendersTranslationWithFormatting() throws {
        let plan = RichPlan(document: try #require(RichText.fromHTML(html)))
        let outputs = plan.lines.map { line -> String in
            switch line.body {
            case "Release notes": "リリースノート"
            case "The <i1>new</i1> version supports <i2>offline mode</i2>.": "<i1>新しい</i1>バージョンは<i2>オフラインモード</i2>に対応しています。"
            case "Faster <i1>startup</i1>": "<i1>起動</i1>の高速化"
            case "Bug fixes": "バグ修正"
            default: line.body
            }
        }
        let rendered = plan.render(outputs)
        let text = String(rendered.characters)
        #expect(text.contains("新しいバージョンはオフラインモードに対応しています。"))
        #expect(!text.contains("<i"))
        let linkRun = rendered.runs.first { String(rendered[$0.range].characters) == "オフラインモード" }
        #expect(linkRun?.link == URL(string: "https://example.com/docs"))

        let platform = RichPlan.platformString(plan: plan, outputs: outputs)
        #expect(platform.string == text)
        #expect(RichText.hasFormatting(platform))
    }

    @Test func readsWebArchive() throws {
        let html = "<p>Hello <b>world</b></p>"
        let archive: [String: Any] = ["WebMainResource": [
            "WebResourceData": Data(html.utf8), "WebResourceTextEncodingName": "UTF-8",
            "WebResourceMIMEType": "text/html", "WebResourceURL": "https://example.com/",
        ]]
        let data = try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
        #expect(RichText.htmlFromWebArchive(data) == html)
        let document = try #require(RichText.htmlFromWebArchive(data).flatMap(RichText.fromHTML))
        #expect(RichPlan(document: document).lines.first?.body == "Hello <i1>world</i1>")
    }

    @Test func plainDocumentHasNoFormatting() {
        #expect(!RichText.hasFormatting(RichText.plain("hello")))
    }
}
