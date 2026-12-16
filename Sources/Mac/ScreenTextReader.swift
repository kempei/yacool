#if os(macOS)
import AppKit
import ApplicationServices

/// 前面のアプリに表示されている文章
struct ScreenText: Sendable {
    enum Source: Sendable {
        /// 選択している文字列
        case selection
        /// Web の表示部分 (ブラウザのページ、メールの本文など)
        case webContent
        /// ウインドウ内のテキスト
        case window
        /// 画面の囲んだ範囲の画像から読み取った文字
        case capture
    }

    var text: String
    var source: Source
    var appName: String
    var windowTitle: String?
}

enum ScreenTextError: Error, LocalizedError {
    case notTrusted
    case noWindow(String)
    case noText(String)

    var errorDescription: String? {
        switch self {
        case .notTrusted:
            "ほかのアプリの文章を読むには、システム設定の「プライバシーとセキュリティ」→「アクセシビリティ」で Yacool を許可してください。"
        case .noWindow(let app):
            "\(app) のウインドウが見つかりませんでした。"
        case .noText(let app):
            "\(app) の画面から文章を読み取れませんでした。翻訳したい部分を選択してからもう一度お試しください。"
        }
    }
}

/// アクセシビリティ API で、前面のアプリに表示されている文章を読み取る。
/// 読む順番: 選択している文字列 → Web の表示部分 (いちばん長いもの) → ウインドウ内のテキスト。
/// AX の呼び出しは相手のアプリとの通信で待つことがあるので、メインスレッド以外から呼ぶ。
enum ScreenTextReader {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// 許可を求めるシステムのダイアログを出す (まだ許可していないとき)
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Chromium 系のブラウザ。アクセシビリティのツリーを作るよう明示的に頼む必要がある
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "org.chromium.Chromium",
    ]

    static func read(pid: pid_t, bundleID: String?, appName: String) throws -> ScreenText {
        guard isTrusted else { throw ScreenTextError.notTrusted }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2.0)

        // Chromium / Electron はアクセシビリティのツリーを頼まれたときだけ作る
        let isChromium = bundleID.map { chromiumBrowsers.contains($0) } ?? false
        var justEnabled = false
        if bool(app, "AXManualAccessibility") != true {
            justEnabled = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
        }
        if isChromium, bool(app, "AXEnhancedUserInterface") != true {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            justEnabled = true
        }

        let window = window(of: app)
        let title = window.flatMap { string($0, kAXTitleAttribute) }
        let webs = window.map(webAreas(in:)) ?? []

        // 1. 選択している文字列。Web の中の選択を優先し、アドレスバーや検索欄のような
        //    1 行の入力欄での選択 (URL など) は翻訳したいものではないので使わない
        for web in webs {
            if let selected = selectedWebText(web) {
                return ScreenText(text: selected, source: .selection, appName: appName, windowTitle: title)
            }
        }
        if let focused = element(app, kAXFocusedUIElementAttribute),
           !singleLineRoles.contains(string(focused, kAXRoleAttribute) ?? ""),
           let selected = string(focused, kAXSelectedTextAttribute),
           !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ScreenText(text: clean(selected), source: .selection, appName: appName, windowTitle: title)
        }

        guard let window else { throw ScreenTextError.noWindow(appName) }

        // 2. Web の表示部分。ツリーを作ってもらった直後は空のことがあるので少し待って読み直す
        for attempt in 0..<(justEnabled ? 8 : 1) {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.4) }
            let areas = attempt == 0 ? webs : webAreas(in: window)
            let texts = areas.map(webText).filter { !$0.isEmpty }
            if let longest = texts.max(by: { $0.count < $1.count }) {
                return ScreenText(text: longest, source: .webContent, appName: appName, windowTitle: title)
            }
        }

        // 3. ウインドウ内のテキスト (テキスト欄があればその中でいちばん長いもの、なければ表示されている文字)
        let text = windowText(window)
        guard !text.isEmpty else { throw ScreenTextError.noText(appName) }
        return ScreenText(text: text, source: .window, appName: appName, windowTitle: title)
    }

    /// 選択していても翻訳の対象にしない 1 行の入力欄
    private static let singleLineRoles: Set<String> = ["AXTextField", "AXComboBox", "AXSearchField"]

    /// Web の中で選択している文字列 (なければ nil)
    private static func selectedWebText(_ web: AXUIElement) -> String? {
        guard let range = value(web, "AXSelectedTextMarkerRange") else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(web, "AXStringForTextMarkerRange" as CFString, range, &result) == .success,
              let text = result as? String else { return nil }
        let cleaned = clean(text)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - 位置 (演出用)

    /// 前面のウインドウの位置 (主画面の左上が原点)
    static func windowFrame(pid: pid_t) -> CGRect? {
        guard isTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        return window(of: app).flatMap(frame)
    }

    /// 選択している文字列の位置 (主画面の左上が原点)。取れないアプリでは nil
    static func selectionFrame(pid: pid_t) -> CGRect? {
        guard isTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let window = window(of: app), let windowFrame = frame(window) else { return nil }

        var bounds: CGRect?
        if let web = webAreas(in: window).first(where: { selectedWebText($0) != nil }),
           let range = value(web, "AXSelectedTextMarkerRange") {
            bounds = rect(web, "AXBoundsForTextMarkerRange", range)
        } else if let focused = element(app, kAXFocusedUIElementAttribute),
                  !singleLineRoles.contains(string(focused, kAXRoleAttribute) ?? ""),
                  string(focused, kAXSelectedTextAttribute)?.isEmpty == false,
                  let range = value(focused, kAXSelectedTextRangeAttribute) {
            bounds = rect(focused, kAXBoundsForRangeParameterizedAttribute, range)
        }
        // スクロールして隠れている部分は除く
        guard let visible = bounds?.intersection(windowFrame), visible.width >= 4, visible.height >= 4 else { return nil }
        return visible
    }

    private static func rect(_ element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CGRect? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }

    // MARK: - 要素をたどる

    private static func window(of app: AXUIElement) -> AXUIElement? {
        element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute)
    }

    /// ウインドウの中の Web の表示部分。Web の中や、行の多い一覧 (メールの一覧など) には入らない
    private static func webAreas(in root: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        let skipped: Set<String> = ["AXTable", "AXOutline", "AXMenuBar", "AXToolbar"]
        while !queue.isEmpty, visited < 5000 {
            let (node, depth) = queue.removeFirst()
            visited += 1
            let role = string(node, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" {
                found.append(node)
                continue
            }
            if skipped.contains(role) || depth > 40 { continue }
            for child in children(node) { queue.append((child, depth + 1)) }
        }
        return found
    }

    /// Web の表示部分の文章。WebKit のテキストマーカーで丸ごと取る。
    /// 取れないときや、段落の改行が入っていないとき (Chromium) は文字の要素を位置で改行しながら集める
    private static func webText(_ web: AXUIElement) -> String {
        var marked = ""
        var range: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(web, "AXTextMarkerRangeForUIElement" as CFString, web, &range) == .success,
           let range {
            var value: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(web, "AXStringForTextMarkerRange" as CFString, range, &value) == .success,
               let text = value as? String {
                marked = clean(text)
            }
        }
        // 文字列全体の取得は、ブラウザによっては段落や見出しの区切りが空白になる。
        // 要素のまとまりごとに改行を入れて集めた方が行が多く、文字の量も大きく欠けていなければそちらを使う
        let collected = collectStaticText(web, limit: 20000)
        if collected.isEmpty { return marked }
        if marked.isEmpty { return collected }
        let markedLines = marked.split(separator: "\n").count
        let collectedLines = collected.split(separator: "\n").count
        if collectedLines > markedLines, collected.count * 10 >= marked.count * 6 { return collected }
        return marked
    }

    private static func windowText(_ window: AXUIElement) -> String {
        // テキスト欄 (メモ・テキストエディットなど)
        var best = ""
        var queue: [AXUIElement] = [window]
        var visited = 0
        while !queue.isEmpty, visited < 5000 {
            let node = queue.removeFirst()
            visited += 1
            let role = string(node, kAXRoleAttribute) ?? ""
            if role == "AXTextArea", let value = string(node, kAXValueAttribute), value.count > best.count {
                best = value
            }
            queue.append(contentsOf: children(node))
        }
        if best.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 { return clean(best) }
        return collectStaticText(window, limit: 8000)
    }

    /// 表示されている文字の要素を文書順に集める。
    /// 段落・見出し・リストの項目などのまとまりが変わり、表示が次の行に移ったところで改行を入れる。
    /// 文字を直接含むまとまり (段落など) の中の要素 (リンク・強調など) は段落の一部とみなし、途中で改行しない。
    private static func collectStaticText(_ root: AXUIElement, limit: Int) -> String {
        struct Piece { var text: String; var rect: CGRect; var block: Int; var lineBreak = false }
        var pieces: [Piece] = []
        var visited = 0
        var nextBlock = 0
        func walk(_ node: AXUIElement, role: String, depth: Int, block: Int, inline: Bool) {
            guard visited < limit, depth < 60 else { return }
            visited += 1
            if role == "AXStaticText" || role == "AXTextArea" {
                if let value = string(node, kAXValueAttribute) ?? string(node, kAXDescriptionAttribute) {
                    if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pieces.append(Piece(text: value, rect: frame(node) ?? .zero, block: block))
                    } else if value.contains("\n") {
                        // <br> は改行だけの文字の要素になる
                        pieces.append(Piece(text: "", rect: .zero, block: block, lineBreak: true))
                    }
                }
                if role == "AXStaticText" { return }
            }
            if role == "AXImage" || role == "AXButton" || role == "AXToolbar" || singleLineRoles.contains(role) { return }
            var childBlock = block
            if !inline && role != "AXLink" {
                nextBlock += 1
                childBlock = nextBlock
            }
            let kids = children(node).map { ($0, string($0, kAXRoleAttribute) ?? "") }
            // 直下の文字の 1 行の高さ。これがあれば段落のような、文字を直接含むまとまり
            let hasText = kids.contains { $0.1 == "AXStaticText" }
            let lineHeight = kids.filter { $0.1 == "AXStaticText" }
                .compactMap { frame($0.0)?.height }.filter { $0 > minVisibleHeight }.min()
            for (child, childRole) in kids {
                var childInline = inline
                if !childInline, hasText, childRole != "AXStaticText" {
                    // 段落の中の強調・リンクなどは文字 3 行分までの高さに収まる。それより大きいものは段落の外の別のまとまり。
                    // 画面の外にあって高さが分からない (0〜1 になる) ときは、中身が文字だけの小さな要素かどうかで決める
                    let height = frame(child)?.height ?? 0
                    if let lineHeight, height > minVisibleHeight {
                        childInline = height <= lineHeight * 3.2
                    } else {
                        var budget = 8
                        childInline = isSmallInline(child, depth: 0, budget: &budget)
                    }
                }
                walk(child, role: childRole, depth: depth + 1, block: childBlock, inline: childInline)
            }
        }
        walk(root, role: string(root, kAXRoleAttribute) ?? "", depth: 0, block: 0, inline: false)

        let noSpaceBefore: Set<Character> = [",", ".", ";", ":", "!", "?", ")", "]", "}", "%", "”", "’"]
        let noSpaceAfter: Set<Character> = ["(", "[", "{", "“", "‘", "$"]
        var text = ""
        var last: Piece?
        for piece in pieces {
            if piece.lineBreak {
                if !text.isEmpty && text.last != "\n" { text += "\n" }
                continue
            }
            if let last {
                let rect = piece.rect
                // 前の文字と同じ行に並んでいるか (高さの半分以上重なる)
                let overlap = min(rect.maxY, last.rect.maxY) - max(rect.minY, last.rect.minY)
                // Chromium は画面の外の要素を高さ 0〜1 で返すので、そのときは位置では決めず、まとまりの違いだけで改行する
                let known = rect.height > minVisibleHeight && last.rect.height > minVisibleHeight
                let sameRow = known && overlap >= min(rect.height, last.rect.height) * 0.5
                if piece.block != last.block && !sameRow {
                    if text.last != "\n" { text += "\n" }
                    // 段落の間に余白があるところは空行にして読みやすくする
                    let gap = rect.minY - last.rect.maxY
                    if known && gap > min(rect.height, last.rect.height) * 0.6 && !text.hasSuffix("\n\n") { text += "\n" }
                } else if let a = text.last, let b = piece.text.first,
                          !isCJK(a), !isCJK(b), !a.isWhitespace, !b.isWhitespace,
                          !noSpaceBefore.contains(b), !noSpaceAfter.contains(a) {
                    text += " "
                }
            }
            text += piece.text
            last = piece
        }
        return clean(text)
    }

    /// これ以下の高さは画面の外で切り取られた要素とみなし、位置を使わない
    private static let minVisibleHeight: CGFloat = 2

    /// 段落の中の強調・リンクのような、文字だけを含む小さな要素か
    private static func isSmallInline(_ node: AXUIElement, depth: Int, budget: inout Int) -> Bool {
        guard depth < 3 else { return false }
        for child in children(node) {
            budget -= 1
            if budget < 0 { return false }
            switch string(child, kAXRoleAttribute) ?? "" {
            case "AXStaticText", "AXImage":
                continue
            case "AXLink", "AXGroup":
                if !isSmallInline(child, depth: depth + 1, budget: &budget) { return false }
            default:
                return false
            }
        }
        return true
    }

    // MARK: - 属性の読み出し

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        (value(element, attribute) as? NSNumber)?.boolValue
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &point)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(origin: point, size: extent)
    }

    // MARK: - 整形

    private static func isCJK(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x3000...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
    }

    /// 改行の正規化、行末の空白と 3 行以上の空行を詰める
    static func clean(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{FFFC}", with: "")
        var lines: [String] = []
        var blank = 0
        for raw in normalized.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                blank += 1
                if blank <= 1 { lines.append("") }
            } else {
                blank = 0
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
