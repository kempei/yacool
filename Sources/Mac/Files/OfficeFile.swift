#if os(macOS)
import Foundation

/// Word (.docx) と PowerPoint (.pptx) の文章を訳文に置き換える。
///
/// どちらも ZIP の中の XML で、段落 (`w:p` / `a:p`) の中に書式ごとの「ラン」(`w:r` / `a:r`) が並ぶ。
/// 段落をタブ・改行・図などで区切った部分を 1 単位として訳し、太字やリンクなど書式の違う部分は
/// `<iN>` の印でモデルに渡して訳文でも書式を戻す。それ以外の XML (表・図・段落の書式) はそのまま残す。
final class OfficeFile: TranslatableFile {
    enum Kind {
        case docx, pptx

        var namespace: String {
            switch self {
            case .docx: "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
            case .pptx: "http://schemas.openxmlformats.org/drawingml/2006/main"
            }
        }

        /// 訳す XML (ZIP 内のパス)
        func isTarget(_ path: String) -> Bool {
            let name = (path as NSString).lastPathComponent
            guard name.hasSuffix(".xml") else { return false }
            switch self {
            case .docx:
                guard path.hasPrefix("word/"), !path.contains("/_rels/") else { return false }
                return name == "document.xml" || name == "footnotes.xml" || name == "endnotes.xml"
                    || name.hasPrefix("header") || name.hasPrefix("footer")
            case .pptx:
                return (path.hasPrefix("ppt/slides/") || path.hasPrefix("ppt/notesSlides/"))
                    && !path.contains("/_rels/")
            }
        }

        /// リンクなど、段落とランの間に入っていても訳文の中でそのまま使える要素
        var inlineWrappers: Set<String> {
            switch self {
            case .docx: ["hyperlink", "smartTag"]
            case .pptx: []
            }
        }
    }

    /// 1 回で訳す部分 (段落、または段落をタブ・改行で区切った部分)
    private struct Segment {
        let part: Int
        /// ランの並び (書式が同じ隣り合うランはまとめてある)
        let groups: [[XMLElement]]
        /// 印 ID ごとの見本のラン。0 は印の無い部分
        let templates: [Int: XMLElement]
        let body: String
    }

    let kind: Kind
    private let root: URL
    private var parts: [(path: String, document: XMLDocument)] = []
    private var segments: [Segment] = []

    var units: [String] { segments.map(\.body) }

    /// - Parameter directory: 展開したファイルを置く空のフォルダ
    init(url: URL, kind: Kind, directory: URL) throws {
        self.kind = kind
        root = directory
        try Archive.extract(url, to: directory)
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        var paths: [String] = []
        while let file = enumerator?.nextObject() as? URL {
            let path = String(file.standardizedFileURL.path.dropFirst(directory.standardizedFileURL.path.count + 1))
            if kind.isTarget(path) { paths.append(path) }
        }
        // スライドは番号順に (slide2 が slide10 より先)
        // ノートはスライドの後に
        paths.sort { a, b in
            let (na, nb) = (a.contains("notesSlides"), b.contains("notesSlides"))
            return na != nb ? !na : a.localizedStandardCompare(b) == .orderedAscending
        }
        guard !paths.isEmpty else { throw FileTranslationError.unreadable }
        for path in paths {
            let document = try XMLDocument(contentsOf: directory.appendingPathComponent(path), options: [.nodePreserveAll])
            parts.append((path, document))
            if let element = document.rootElement() { collect(in: element, part: parts.count - 1) }
        }
    }

    // MARK: - 読み取り

    private func isElement(_ node: XMLNode, _ localName: String) -> Bool {
        guard let element = node as? XMLElement else { return false }
        return element.localName == localName && element.uri == kind.namespace
    }

    private func collect(in element: XMLElement, part: Int) {
        for child in element.children ?? [] {
            guard let child = child as? XMLElement else { continue }
            if isElement(child, "p") {
                // 段落の中にテキストボックスの段落が入っていることがあるので、先に中を見る
                collect(in: child, part: part)
                collectParagraph(child, part: part)
            } else {
                collect(in: child, part: part)
            }
        }
    }

    /// 段落の中のランを文書順に集める (入れ子の段落の中は除く)
    private func runs(in paragraph: XMLElement) -> [XMLElement] {
        var result: [XMLElement] = []
        func walk(_ element: XMLElement) {
            for child in element.children ?? [] {
                guard let child = child as? XMLElement else { continue }
                if isElement(child, "p") || isElement(child, "txbxContent") { continue }
                if isElement(child, "r") { result.append(child) } else { walk(child) }
            }
        }
        walk(paragraph)
        return result
    }

    /// 文字とタブ・改行などが同じランに入っているときは、文字だけのランに分ける
    private func splitMixedRun(_ run: XMLElement) -> [XMLElement] {
        let content = (run.children ?? []).filter { !isElement($0, "rPr") }
        let hasText = content.contains { isElement($0, "t") }
        let hasOther = content.contains { !isElement($0, "t") && !isElement($0, "lastRenderedPageBreak") }
        guard hasText, hasOther, let parent = run.parent as? XMLElement else { return [run] }

        var pieces: [[XMLNode]] = []
        for node in content {
            if let last = pieces.last?.last, isElement(last, "t") == isElement(node, "t") {
                pieces[pieces.count - 1].append(node)
            } else {
                pieces.append([node])
            }
        }
        var created: [XMLElement] = []
        var index = run.index
        for piece in pieces {
            let copy = run.copy() as! XMLElement
            copy.setChildren(nil)
            if let properties = (run.children ?? []).first(where: { isElement($0, "rPr") }) {
                copy.addChild(properties.copy() as! XMLNode)
            }
            for node in piece { copy.addChild(node.copy() as! XMLNode) }
            parent.insertChild(copy, at: index)
            index += 1
            created.append(copy)
        }
        run.detach()
        return created
    }

    /// 文字だけのランか (rPr 以外がすべて t)
    private func isTextRun(_ run: XMLElement) -> Bool {
        let content = (run.children ?? []).filter { !isElement($0, "rPr") && !isElement($0, "lastRenderedPageBreak") }
        return !content.isEmpty && content.allSatisfy { isElement($0, "t") }
    }

    private func text(of run: XMLElement) -> String {
        (run.children ?? []).filter { isElement($0, "t") }.map { $0.stringValue ?? "" }.joined()
    }

    /// ランと段落の間の要素のうち、ランの居場所を決める要素 (リンクなどは飛ばす)
    private func container(of run: XMLElement, paragraph: XMLElement) -> XMLNode? {
        var node = run.parent
        while let element = node as? XMLElement, element !== paragraph,
              element.uri == kind.namespace, let name = element.localName, kind.inlineWrappers.contains(name) {
            node = element.parent
        }
        return node
    }

    /// 書式の比較に使う文字列 (言語・校正の印など見た目に関係ないものは除く)
    private func styleKey(of run: XMLElement) -> String {
        var key = ""
        if let properties = (run.children ?? []).first(where: { isElement($0, "rPr") })?.copy() as? XMLElement {
            for name in ["lang", "altLang", "dirty", "err", "smtClean", "smtId", "noProof"] {
                properties.removeAttribute(forName: name)
            }
            for child in properties.children ?? [] where isElement(child, "lang") || isElement(child, "noProof") {
                child.detach()
            }
            // 属性も子も無い rPr は書式なしと同じ
            if !(properties.attributes ?? []).isEmpty || properties.childCount > 0 { key = properties.xmlString }
        }
        // リンクの中かどうかも書式として扱う
        var node = run.parent
        while let element = node as? XMLElement, let name = element.localName, kind.inlineWrappers.contains(name) {
            key += "|" + element.xmlString(options: []).prefix(200)
            node = element.parent
        }
        return key
    }

    private func collectParagraph(_ paragraph: XMLElement, part: Int) {
        let all = runs(in: paragraph).flatMap(splitMixedRun)
        // タブ・改行・図などのランと、居場所の違いで区切る
        var current: [XMLElement] = []
        var currentContainer: XMLNode?
        for run in all {
            if isTextRun(run) {
                let place = container(of: run, paragraph: paragraph)
                if let currentContainer, place !== currentContainer {
                    addSegment(current, part: part)
                    current = []
                }
                currentContainer = place
                current.append(run)
            } else if !(run.children ?? []).allSatisfy({ isElement($0, "rPr") }) {
                addSegment(current, part: part)
                current = []
                currentContainer = nil
            }
        }
        addSegment(current, part: part)
    }

    private func addSegment(_ runs: [XMLElement], part: Int) {
        guard !runs.isEmpty else { return }
        // 書式が同じ隣り合うランをまとめる
        var groups: [[XMLElement]] = []
        var keys: [String] = []
        for run in runs {
            let key = styleKey(of: run)
            if keys.last == key { groups[groups.count - 1].append(run) } else { groups.append([run]); keys.append(key) }
        }
        let texts = groups.map { $0.map(text(of:)).joined() }
        guard FileTranslation.needsTranslation(texts.joined()) else { return }

        // 文字数のいちばん多い書式を地の書式にする
        var counts: [String: Int] = [:]
        for (key, text) in zip(keys, texts) { counts[key, default: 0] += text.trimmingCharacters(in: .whitespaces).count }
        let baseKey = counts.max { $0.value < $1.value }?.key ?? keys[0]

        var body = ""
        var templates: [Int: XMLElement] = [0: groups[keys.firstIndex(of: baseKey)!][0]]
        var nextID = 1
        for (index, text) in texts.enumerated() {
            if keys[index] == baseKey || text.trimmingCharacters(in: .whitespaces).isEmpty {
                body += text
                continue
            }
            // 印の外側に空白を出す (モデルが空白を落としやすいため)
            let lead = String(text.prefix(while: { $0 == " " }))
            let trail = String(text.reversed().prefix(while: { $0 == " " }))
            let core = String(text.dropFirst(lead.count).dropLast(trail.count))
            templates[nextID] = groups[index][0]
            body += "\(lead)<i\(nextID)>\(core)</i\(nextID)>\(trail)"
            nextID += 1
        }
        segments.append(Segment(part: part, groups: groups, templates: templates, body: body))
    }

    // MARK: - 書き出し

    func write(translations: [String?], target: String, to url: URL) throws {
        for (segment, translation) in zip(segments, translations) {
            guard let translation else { continue }
            replace(segment, with: translation, target: target)
        }
        for (path, document) in parts {
            let data = document.xmlData(options: [.nodePreserveAll, .nodeCompactEmptyElement])
            try data.write(to: root.appendingPathComponent(path))
        }
        try Archive.create(from: root, to: url)
    }

    private func replace(_ segment: Segment, with translation: String, target: String) {
        let original = segment.groups.flatMap { $0 }
        guard let first = original.first,
              let paragraph = ancestorParagraph(of: first),
              let place = container(of: first, paragraph: paragraph) as? XMLElement else { return }
        // 最初のランの位置 (リンクの中ならリンクの前) に訳文のランを入れる
        var anchor: XMLNode = first
        while let parent = anchor.parent, parent !== place { anchor = parent }
        var index = anchor.index

        let known = Set(segment.templates.keys.filter { $0 != 0 })
        let runs = PlaceholderTags.parse(translation, known: known)
            ?? [PlaceholderTags.Run(text: PlaceholderTags.strip(translation), ids: [])]
        for run in runs where !run.text.isEmpty {
            let template = segment.templates[run.ids.last ?? 0] ?? segment.templates[0]!
            var node: XMLElement = makeRun(like: template, text: run.text, target: target)
            // リンクの中のランならリンクごと複製する
            var wrapper = template.parent
            while let element = wrapper as? XMLElement, element !== place {
                let copy = element.copy() as! XMLElement
                copy.setChildren([node])
                node = copy
                wrapper = element.parent
            }
            place.insertChild(node, at: index)
            index += 1
        }

        var wrappers: [XMLElement] = []
        for run in original {
            if let parent = run.parent as? XMLElement, parent !== place { wrappers.append(parent) }
            run.detach()
        }
        // 中が空になったリンクなどを消す
        for wrapper in wrappers where (wrapper.children ?? []).allSatisfy({ !($0 is XMLElement) || isElement($0, "rPr") }) {
            wrapper.detach()
        }
    }

    private func ancestorParagraph(of node: XMLNode) -> XMLElement? {
        var current = node.parent
        while let element = current as? XMLElement {
            if isElement(element, "p") { return element }
            current = element.parent
        }
        return nil
    }

    private func makeRun(like template: XMLElement, text: String, target: String) -> XMLElement {
        let run = template.copy() as! XMLElement
        let properties = (template.children ?? []).first { isElement($0, "rPr") }?.copy() as? XMLElement
        run.setChildren(nil)
        let prefix = template.prefix ?? ""
        let qualified = { (name: String) in prefix.isEmpty ? name : "\(prefix):\(name)" }
        switch kind {
        case .docx:
            if let properties { run.addChild(properties) }
        case .pptx:
            // PowerPoint は lang で日本語などのフォントを選ぶ
            let rPr = properties ?? XMLElement(name: qualified("rPr"), uri: kind.namespace)
            if let tag = Self.languageTag(target) {
                rPr.removeAttribute(forName: "lang")
                rPr.addAttribute(XMLNode.attribute(withName: "lang", stringValue: tag) as! XMLNode)
            }
            run.addChild(rPr)
        }
        let t = XMLElement(name: qualified("t"), uri: kind.namespace)
        t.stringValue = text
        if kind == .docx {
            t.addAttribute(XMLNode.attribute(withName: "xml:space", stringValue: "preserve") as! XMLNode)
        }
        run.addChild(t)
        return run
    }

    static func languageTag(_ code: String) -> String? {
        switch code {
        case "ja", "ja-easy": "ja-JP"
        case "en": "en-US"
        case "zh-hans": "zh-CN"
        case "zh-hant": "zh-TW"
        case "ko": "ko-KR"
        default: nil
        }
    }
}

/// ZIP の展開と作成 (macOS 付属のコマンドを使う)
enum Archive {
    static func extract(_ url: URL, to directory: URL) throws {
        try run("/usr/bin/ditto", ["-x", "-k", url.path, directory.path])
    }

    static func create(from directory: URL, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        // -X: 拡張属性を入れない、-D: フォルダの項目を入れない
        try run("/usr/bin/zip", ["-q", "-X", "-D", "-r", url.path, "."], in: directory)
    }

    private static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw FileTranslationError.archive(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
#endif
