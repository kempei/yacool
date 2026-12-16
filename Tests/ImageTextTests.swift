#if os(macOS)
import AppKit
import Testing
@testable import Yacool

struct ImageTextTests {
    /// 左上が原点の行を作る。幅は文字数から決める (全角 20、半角 10)
    private func line(_ text: String, x: CGFloat = 0, y: CGFloat, width: CGFloat? = nil) -> ImageTextLayout.Line {
        let natural = text.reduce(CGFloat(0)) { $0 + (($1.unicodeScalars.first?.value ?? 0) > 0x2E80 ? 20 : 10) }
        return .init(text: text, box: CGRect(x: x, y: y, width: width ?? natural, height: 20))
    }

    @Test func joinsWrappedLines() {
        let text = ImageTextLayout.text(from: [
            line("Nothing is sent to a server, so", y: 0), line("your writing stays private and", y: 30),
            line("works offline.", y: 60),
        ])
        #expect(text == "Nothing is sent to a server, so your writing stays private and works offline.")
    }

    @Test func joinsJapaneseWithoutSpacesAndRemovesHyphens() {
        #expect(ImageTextLayout.text(from: [line("小さなモデルは、パソコンの", y: 0), line("中だけで動きます。", y: 30)])
            == "小さなモデルは、パソコンの中だけで動きます。")
        #expect(ImageTextLayout.join("trans-", "lation") == "translation")
        #expect(ImageTextLayout.join("Yacool は", "Mac") == "Yacool は Mac")
        #expect(ImageTextLayout.join("서버로", "전송") == "서버로 전송")
    }

    @Test func keepsIntendedBreaks() {
        let text = ImageTextLayout.text(from: [
            line("This line is long enough to fill the box.", y: 0), line("Short.", y: 30),
            line("Another sentence starts here on its own.", y: 60),
        ])
        #expect(text.hasSuffix("Short.\nAnother sentence starts here on its own."))
        let list = ImageTextLayout.text(from: [line("• Print your tickets today", y: 0), line("• Pack a charger", y: 30)])
        #expect(list == "• Print your tickets today\n• Pack a charger")
    }

    @Test func readsColumnsInOrder() {
        let text = ImageTextLayout.text(from: [
            line("Title across the whole page of two columns", y: 0),
            line("left one and", y: 60), line("right one and", x: 250, y: 60),
            line("left two.", y: 90), line("right two.", x: 250, y: 90),
        ])
        #expect(text == "Title across the whole page of two columns\n\nleft one and left two.\n\nright one and right two.")
    }

    @Test func joinsVerticalColumnsMidSentence() {
        #expect(ImageTextLayout.text(fromParagraphs: ["人間というも", "のを見た。", "次の段落。"]) == "人間というものを見た。\n\n次の段落。")
    }

    @Test func handlesNoText() {
        #expect(ImageTextLayout.text(from: []) == "")
        #expect(ImageTextLayout.text(fromParagraphs: []) == "")
    }

    @Test func readsTextInAnImage() async throws {
        let image = try Self.image("Nothing is sent to a server.", size: CGSize(width: 500, height: 80))
        #expect(try await ImageTextReader.read(image) == "Nothing is sent to a server.")
        let blank = try Self.image("", size: CGSize(width: 200, height: 80))
        #expect(try await ImageTextReader.read(blank) == "")
    }

    /// 囲んだ範囲 (左下が原点) を、画像 (左上が原点、2 倍の解像度) から正しく切り出す
    @MainActor @Test func cropsTheSelectedRegion() throws {
        let image = try Self.image("", size: CGSize(width: 400, height: 200), marker: CGRect(x: 20, y: 160, width: 60, height: 20))
        let crop = try #require(ScreenRegionPicker.crop(
            image, to: CGRect(x: 10, y: 80, width: 30, height: 10), in: CGSize(width: 200, height: 100)))
        #expect(crop.width == 60 && crop.height == 20)
        let color = try #require(NSBitmapImageRep(cgImage: crop).colorAt(x: 30, y: 10))
        #expect(color.redComponent < 0.1)
        // 画面の外にはみ出した分は切り落とす
        let edge = ScreenRegionPicker.crop(image, to: CGRect(x: 190, y: 90, width: 50, height: 50), in: CGSize(width: 200, height: 100))
        #expect(edge?.width == 20 && edge?.height == 20)
    }

    private static func image(_ text: String, size: CGSize, marker: CGRect? = nil) throws -> CGImage {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        if let marker {
            NSColor.black.setFill()
            marker.fill()
        }
        (text as NSString).draw(at: NSPoint(x: 20, y: 24), withAttributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black])
        return try #require(rep.cgImage)
    }
}
#endif
