import Foundation
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 書式付きテキストの読み込み・正規化・クリップボードとのやり取り
@MainActor
enum RichText {
    static var baseFont: PlatformFont { .systemFont(ofSize: RichPlan.baseFontSize) }

    #if canImport(UIKit)
    static var textColor: UIColor { .label }
    #else
    static var textColor: NSColor { .textColor }
    #endif

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: textColor]
    }

    static func font(for style: InlineStyle) -> PlatformFont {
        let size = RichPlan.baseFontSize * style.scale * (style.baseline != 0 ? 0.75 : 1)
        var font: PlatformFont = style.monospace
            ? .monospacedSystemFont(ofSize: size, weight: style.bold ? .bold : .regular)
            : .systemFont(ofSize: size, weight: style.bold ? .bold : .regular)
        if style.italic {
            #if canImport(UIKit)
            if let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                font = UIFont(descriptor: descriptor, size: size)
            }
            #else
            let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
            font = NSFont(descriptor: descriptor, size: size) ?? font
            #endif
        }
        return font
    }

    static func attributes(for style: InlineStyle) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font(for: style), .foregroundColor: textColor]
        if let link = style.link { attributes[.link] = link }
        if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if style.baseline != 0 {
            let size = RichPlan.baseFontSize * style.scale * 0.75
            attributes[.baselineOffset] = style.baseline > 0 ? size * 0.5 : -size * 0.25
        }
        return attributes
    }

    static func plain(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: baseAttributes)
    }

    // MARK: - 読み込みと正規化

    /// HTML を書式付き文字列に変換する (メインスレッドで呼ぶ)
    static func fromHTML(_ html: String) -> NSAttributedString? {
        guard let data = html.data(using: .utf8) else { return nil }
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue,
        ]
        guard let parsed = try? NSAttributedString(data: data, options: options, documentAttributes: nil) else { return nil }
        return normalize(parsed)
    }

    /// Safari などが入れる Web アーカイブ (plist) から本体の HTML を取り出す
    static func htmlFromWebArchive(_ data: Data) -> String? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let main = plist["WebMainResource"] as? [String: Any],
              let body = main["WebResourceData"] as? Data else { return nil }
        let encodingName = main["WebResourceTextEncodingName"] as? String
        if let encodingName, encodingName.lowercased() != "utf-8" {
            let cf = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
            if cf != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let html = String(data: body, encoding: encoding) { return html }
            }
        }
        return String(data: body, encoding: .utf8)
    }

    static let webArchiveTypes = ["com.apple.webarchive", "Apple Web Archive pasteboard type"]

    static func fromRTF(_ data: Data) -> NSAttributedString? {
        guard let parsed = try? NSAttributedString(
            data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        else { return nil }
        return normalize(parsed)
    }

    /// 読み込んだ書式を、太字・斜体・等幅・大きさ・リンク・下線・取り消し線・上付き/下付きだけに整理し、
    /// フォントと色をアプリの本文に揃える (Web の配色のままだとダークモードで読めないため)
    static func normalize(_ source: NSAttributedString) -> NSAttributedString {
        // 最も多く使われている文字サイズを本文サイズとみなす
        var sizeCounts: [CGFloat: Int] = [:]
        source.enumerateAttribute(.font, in: NSRange(location: 0, length: source.length)) { value, range, _ in
            if let font = value as? PlatformFont { sizeCounts[font.pointSize, default: 0] += range.length }
        }
        let bodySize = sizeCounts.max { $0.value < $1.value }?.key ?? 12

        // HTML の末尾に付く余分な改行を落とす
        var text = source.string
        while let last = text.last, last.isNewline { text.removeLast() }
        let length = (text as NSString).length

        let result = NSMutableAttributedString()
        source.enumerateAttributes(in: NSRange(location: 0, length: length)) { attrs, range, _ in
            var style = InlineStyle()
            if let font = attrs[.font] as? PlatformFont {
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
                let ratio = Double(font.pointSize / bodySize)
                style.scale = abs(ratio - 1) < 0.08 ? 1 : min(2, (ratio * 20).rounded() / 20)
            }
            if let url = attrs[.link] as? URL { style.link = url }
            else if let string = attrs[.link] as? String { style.link = URL(string: string) }
            if style.link == nil, let underline = attrs[.underlineStyle] as? Int, underline != 0 { style.underline = true }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 { style.strikethrough = true }
            if let offset = attrs[.baselineOffset] as? Double, offset != 0 { style.baseline = offset > 0 ? 1 : -1 }
            if let superscript = attrs[NSAttributedString.Key("NSSuperScript")] as? Int, superscript != 0 {
                style.baseline = superscript > 0 ? 1 : -1
            }
            var piece = (source.string as NSString).substring(with: range)
            piece = piece.replacingOccurrences(of: "\u{00A0}", with: " ")
            result.append(NSAttributedString(string: piece, attributes: attributes(for: style)))
        }
        return result
    }

    /// 書式付きかどうか (本文と同じ書式しか無ければ false)
    static func hasFormatting(_ string: NSAttributedString) -> Bool {
        var found = false
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attrs, _, stop in
            if !RichPlan.style(of: attrs).isPlain { found = true; stop.pointee = true }
        }
        return found
    }

    // MARK: - クリップボード

    /// クリップボードの内容。keepFormatting が true で HTML / RTF があれば書式付きで返す
    static func readPasteboard(keepFormatting: Bool) -> NSAttributedString? {
        #if canImport(UIKit)
        let board = UIPasteboard.general
        logPaste(types: board.types)
        if keepFormatting {
            if let data = board.data(forPasteboardType: UTType.html.identifier),
               let html = String(data: data, encoding: .utf8), let rich = fromHTML(html) { return rich }
            for type in webArchiveTypes {
                if let data = board.data(forPasteboardType: type),
                   let html = htmlFromWebArchive(data), let rich = fromHTML(html) { return rich }
            }
            if let data = board.data(forPasteboardType: UTType.rtf.identifier), let rich = fromRTF(data) { return rich }
            if let data = board.data(forPasteboardType: UTType.flatRTFD.identifier),
               let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil) {
                return normalize(rich)
            }
        }
        return board.string.map(plain)
        #else
        let board = NSPasteboard.general
        logPaste(types: board.types?.map(\.rawValue) ?? [])
        if keepFormatting {
            if let html = board.string(forType: .html), let rich = fromHTML(html) { return rich }
            for type in webArchiveTypes {
                if let data = board.data(forType: NSPasteboard.PasteboardType(type)),
                   let html = htmlFromWebArchive(data), let rich = fromHTML(html) { return rich }
            }
            if let data = board.data(forType: .rtf), let rich = fromRTF(data) { return rich }
        }
        return board.string(forType: .string).map(plain)
        #endif
    }

    /// 開発用: 最後に貼ったクリップボードの種類を Library/Caches/com.iga-network.yaku-last-paste.txt に残す
    private static func logPaste(types: [String]) {
        #if DEBUG
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let text = Date().formatted(.iso8601) + "\n" + types.joined(separator: "\n") + "\n"
        try? text.write(to: caches.appendingPathComponent("com.iga-network.yaku-last-paste.txt"), atomically: true, encoding: .utf8)
        #endif
    }

    /// 書式付きの訳文をコピーする (書式を保てるアプリ向けに RTF・HTML、それ以外向けにテキストも入れる)
    static func copy(_ string: NSAttributedString) {
        let range = NSRange(location: 0, length: string.length)
        let rtf = try? string.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let html = try? string.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
        #if canImport(UIKit)
        var item: [String: Any] = [UTType.plainText.identifier: string.string]
        if let rtf { item[UTType.rtf.identifier] = rtf }
        if let html { item[UTType.html.identifier] = html }
        UIPasteboard.general.items = [item]
        #else
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(string.string, forType: .string)
        if let rtf { board.setData(rtf, forType: .rtf) }
        if let html { board.setData(html, forType: .html) }
        #endif
    }
}
