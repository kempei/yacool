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
            "ほかのアプリの文章を読むには、システム設定の「プライバシーとセキュリティ」→「アクセシビリティ」で Yaku を許可してください。"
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
        if marked.contains("\n") { return marked }
        let collected = collectStaticText(web, limit: 20000)
        return collected.isEmpty ? marked : collected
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

    /// 表示されている文字の要素を文書順に集め、画面上の位置で改行を入れる
    private static func collectStaticText(_ root: AXUIElement, limit: Int) -> String {
        var pieces: [(String, CGRect)] = []
        var visited = 0
        func walk(_ node: AXUIElement, depth: Int) {
            guard visited < limit, depth < 60 else { return }
            visited += 1
            let role = string(node, kAXRoleAttribute) ?? ""
            if role == "AXStaticText" || role == "AXTextArea" {
                if let value = string(node, kAXValueAttribute) ?? string(node, kAXDescriptionAttribute),
                   !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pieces.append((value, frame(node) ?? .zero))
                }
                if role == "AXStaticText" { return }
            }
            if role == "AXImage" || role == "AXButton" || role == "AXToolbar" || singleLineRoles.contains(role) { return }
            for child in children(node) { walk(child, depth: depth + 1) }
        }
        walk(root, depth: 0)

        var text = ""
        var last: CGRect?
        for (piece, rect) in pieces {
            if let last {
                let newLine = rect.minY >= last.maxY - min(last.height, rect.height) * 0.3 || rect.minX < last.minX - 40
                if newLine && rect != .zero {
                    text += "\n"
                } else if let a = text.last, let b = piece.first, !isCJK(a), !isCJK(b), !a.isWhitespace, !b.isWhitespace {
                    text += " "
                }
            }
            text += piece
            last = rect == .zero ? last : rect
        }
        return clean(text)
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
