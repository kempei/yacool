import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 原文の入力欄。ペーストを自前で扱い、書式を保持する設定なら HTML / RTF を書式付きで、
/// そうでなければテキストだけを貼る。書式付きの原文はそのまま表示・編集できる。
struct SourceTextView: View {
    @Environment(AppModel.self) private var model
    /// 訳文と同期してスクロールするとき
    var sync: ScrollSync?
    /// 指でスクロールし始めたとき (iPhone / iPad だけ。内容が表示領域に収まっているときは呼ばない)
    var onUserScroll: (() -> Void)?
    /// 下に浮かせたボタンの列の分だけ、文章を下まで送れるようにする余白
    var bottomInset: CGFloat = 0

    var body: some View {
        Representable(model: model, revision: model.sourceRevision, keepFormatting: model.keepFormatting, sync: sync,
                      onUserScroll: onUserScroll, bottomInset: bottomInset)
    }
}

/// 入力欄 (TextKit 1) の行の位置。位置は「何行目の、行内のどのあたりか」で表す (ScrollSync と同じ)
@MainActor
private struct SourceLineGeometry {
    let layoutManager: NSLayoutManager
    let container: NSTextContainer
    /// 各行の先頭の文字位置 (UTF-16)
    let lineStarts: [Int]
    let length: Int
    /// テキストの領域の上端 (スクロールする内容の座標)
    let originY: CGFloat
    /// スクロールする内容全体の高さ (下の余白を含む)
    let contentHeight: CGFloat

    static func lineStarts(of string: NSString) -> [Int] {
        var starts = [0]
        for index in 0..<string.length where string.character(at: index) == 0x0A {
            starts.append(index + 1)
        }
        return starts
    }

    /// 行の上端 (スクロールする内容の座標)。最後の行の次は文章の下端
    func top(ofLine line: Int) -> CGFloat {
        guard line < lineStarts.count, lineStarts[line] < length else {
            return originY + layoutManager.usedRect(for: container).maxY
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: lineStarts[line])
        return originY + layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
    }

    func position(atY y: CGFloat) -> Double {
        let firstTop = top(ofLine: 0)
        if y < firstTop { return ScrollSync.positionBeforeFirst(y: y, firstTop: firstTop) }
        let lastBottom = top(ofLine: lineStarts.count)
        if y >= lastBottom {
            return ScrollSync.positionAfterLast(
                y: y, lastBottom: lastBottom, lastLine: Double(lineStarts.count), content: max(contentHeight, lastBottom))
        }
        guard length > 0 else { return 0 }
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: 0, y: y - originY), in: container)
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        let line = max((lineStarts.lastIndex { $0 <= character } ?? 0), 0)
        let lineTop = top(ofLine: line)
        let height = top(ofLine: line + 1) - lineTop
        let fraction = height > 0 ? min(max((y - lineTop) / height, 0), 1) : 0
        return Double(line) + Double(fraction)
    }

    func y(for position: Double) -> CGFloat {
        let firstTop = top(ofLine: 0)
        if position < 0 { return ScrollSync.yBeforeFirst(position: position, firstTop: firstTop) }
        if position >= Double(lineStarts.count) {
            let lastBottom = top(ofLine: lineStarts.count)
            return ScrollSync.yAfterLast(
                position: position, lastBottom: lastBottom, lastLine: Double(lineStarts.count),
                content: max(contentHeight, lastBottom))
        }
        let line = min(Int(position), lineStarts.count - 1)
        let lineTop = top(ofLine: line)
        let fraction = CGFloat(min(max(position - Double(line), 0), 1))
        return lineTop + fraction * (top(ofLine: line + 1) - lineTop)
    }
}

/// 入力欄に表示する内容
@MainActor
private func displayedDocument(_ model: AppModel) -> NSAttributedString {
    model.sourceDocument ?? RichText.plain(model.sourceText)
}

#if canImport(UIKit)

private final class PastingTextView: UITextView {
    var keepFormatting = false
    var onEdit: ((NSAttributedString) -> Void)?

    override func paste(_ sender: Any?) {
        guard let content = RichText.readPasteboard(keepFormatting: keepFormatting) else {
            super.paste(sender)
            return
        }
        let range = selectedRange
        textStorage.replaceCharacters(in: range, with: content)
        selectedRange = NSRange(location: range.location + content.length, length: 0)
        typingAttributes = RichText.baseAttributes
        onEdit?(attributedText)
    }
}

private struct Representable: UIViewRepresentable {
    let model: AppModel
    let revision: Int
    let keepFormatting: Bool
    let sync: ScrollSync?
    var onUserScroll: (() -> Void)?
    var bottomInset: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PastingTextView {
        // 行の位置を求めるため TextKit 1 を使う
        let view = PastingTextView(usingTextLayoutManager: false)
        view.backgroundColor = .clear
        view.font = RichText.baseFont
        view.textColor = RichText.textColor
        view.allowsEditingTextAttributes = false
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.keyboardDismissMode = .interactive
        view.delegate = context.coordinator
        view.onEdit = { [weak coordinator = context.coordinator] text in coordinator?.edited(text) }
        view.typingAttributes = RichText.baseAttributes
        // キーボードを閉じるボタン
        let bar = UIToolbar()
        bar.items = [
            UIBarButtonItem(systemItem: .flexibleSpace),
            UIBarButtonItem(title: "閉じる", primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() }),
        ]
        bar.sizeToFit()
        view.inputAccessoryView = bar
        view.attributedText = displayedDocument(model)
        context.coordinator.revision = revision
        context.coordinator.view = view
        context.coordinator.attach(sync)
        context.coordinator.onUserScroll = onUserScroll
        if #available(iOS 26, *) {
            // 浮かせたボタンの列の下で、文章の端をやわらかくぼかす
            view.bottomEdgeEffect.style = .soft
        }
        applyBottomInset(view)
        return view
    }

    private func applyBottomInset(_ view: UITextView) {
        guard view.contentInset.bottom != bottomInset else { return }
        view.contentInset.bottom = bottomInset
        view.verticalScrollIndicatorInsets.bottom = bottomInset
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.onUserScroll = onUserScroll
        applyBottomInset(view)
        view.keepFormatting = keepFormatting
        if context.coordinator.revision != revision {
            context.coordinator.revision = revision
            view.attributedText = displayedDocument(model)
            view.typingAttributes = RichText.baseAttributes
            context.coordinator.lineStarts = nil
        }
        context.coordinator.attach(sync)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let model: AppModel
        var revision = -1
        weak var view: UITextView?
        weak var sync: ScrollSync?
        var lineStarts: [Int]?

        init(model: AppModel) { self.model = model }

        func edited(_ text: NSAttributedString) {
            lineStarts = nil
            model.sourceEdited(text)
        }

        func textViewDidChange(_ textView: UITextView) {
            edited(textView.attributedText)
        }

        var onUserScroll: (() -> Void)?

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            sync?.sourceDidScroll()
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            let visible = scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
            if scrollView.contentSize.height > visible + 1 { onUserScroll?() }
        }

        func attach(_ sync: ScrollSync?) {
            guard self.sync !== sync else { return }
            self.sync = sync
            sync?.sourcePosition = { [weak self] in
                guard let self, let view = self.view, let geometry = self.geometry() else { return nil }
                let inset = view.adjustedContentInset
                let anchor = ScrollSync.anchor(
                    offset: view.contentOffset.y + inset.top,
                    viewport: view.bounds.height - inset.top - inset.bottom, content: view.contentSize.height)
                return geometry.position(atY: anchor)
            }
            sync?.scrollSource = { [weak self] position in
                guard let self, let view = self.view, let geometry = self.geometry() else { return }
                let inset = view.adjustedContentInset
                let offset = ScrollSync.offset(
                    forAnchor: geometry.y(for: position),
                    viewport: view.bounds.height - inset.top - inset.bottom, content: view.contentSize.height)
                view.setContentOffset(CGPoint(x: view.contentOffset.x, y: offset - inset.top), animated: false)
            }
        }

        private func geometry() -> SourceLineGeometry? {
            guard let view, let layoutManager = view.textLayoutManager == nil ? view.layoutManager : nil else { return nil }
            let string = view.textStorage.string as NSString
            if lineStarts == nil { lineStarts = SourceLineGeometry.lineStarts(of: string) }
            return SourceLineGeometry(
                layoutManager: layoutManager, container: view.textContainer, lineStarts: lineStarts ?? [0],
                length: string.length, originY: view.textContainerInset.top,
                contentHeight: view.contentSize.height)
        }
    }
}

#elseif canImport(AppKit)

private final class PastingTextView: NSTextView {
    var keepFormatting = false

    override func paste(_ sender: Any?) {
        guard let content = RichText.readPasteboard(keepFormatting: keepFormatting) else {
            super.paste(sender)
            return
        }
        insert(content)
    }

    /// 「スタイルなしでペースト」(⌥⇧⌘V) は常にテキストだけ
    override func pasteAsPlainText(_ sender: Any?) {
        guard let content = RichText.readPasteboard(keepFormatting: false) else { return }
        insert(content)
    }

    private func insert(_ content: NSAttributedString) {
        let range = selectedRange()
        guard shouldChangeText(in: range, replacementString: content.string) else { return }
        textStorage?.replaceCharacters(in: range, with: content)
        setSelectedRange(NSRange(location: range.location + content.length, length: 0))
        typingAttributes = RichText.baseAttributes
        didChangeText()
    }
}

private struct Representable: NSViewRepresentable {
    let model: AppModel
    let revision: Int
    let keepFormatting: Bool
    let sync: ScrollSync?
    var onUserScroll: (() -> Void)?
    var bottomInset: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        // 行の位置を求めるため TextKit 1 を使う
        let view = PastingTextView(usingTextLayoutManager: false)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.drawsBackground = false
        view.isRichText = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.font = RichText.baseFont
        view.textContainerInset = NSSize(width: 12, height: 16)
        // 長い文章でも、見えている付近だけを配置する
        view.layoutManager?.allowsNonContiguousLayout = true
        view.typingAttributes = RichText.baseAttributes
        view.delegate = context.coordinator
        view.textStorage?.setAttributedString(displayedDocument(model))
        scroll.documentView = view
        context.coordinator.revision = revision
        context.coordinator.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.boundsChanged(_:)),
            name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        context.coordinator.attach(sync)
        scroll.automaticallyAdjustsContentInsets = false
        applyBottomInset(scroll)
        return scroll
    }

    private func applyBottomInset(_ scroll: NSScrollView) {
        guard scroll.contentInsets.bottom != bottomInset else { return }
        scroll.contentInsets.bottom = bottomInset
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        applyBottomInset(scroll)
        guard let view = scroll.documentView as? PastingTextView else { return }
        view.keepFormatting = keepFormatting
        if context.coordinator.revision != revision {
            context.coordinator.revision = revision
            view.textStorage?.setAttributedString(displayedDocument(model))
            view.typingAttributes = RichText.baseAttributes
            context.coordinator.lineStarts = nil
        }
        context.coordinator.attach(sync)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: AppModel
        var revision = -1
        weak var scroll: NSScrollView?
        weak var sync: ScrollSync?
        var lineStarts: [Int]?

        init(model: AppModel) { self.model = model }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, let storage = view.textStorage else { return }
            lineStarts = nil
            model.sourceEdited(NSAttributedString(attributedString: storage))
        }

        @objc func boundsChanged(_ notification: Notification) {
            sync?.sourceDidScroll()
        }

        func attach(_ sync: ScrollSync?) {
            guard self.sync !== sync else { return }
            self.sync = sync
            sync?.sourcePosition = { [weak self] in
                guard let self, let scroll = self.scroll, let document = scroll.documentView,
                      let geometry = self.geometry() else { return nil }
                let anchor = ScrollSync.anchor(
                    offset: scroll.contentView.bounds.minY,
                    viewport: scroll.contentView.bounds.height, content: document.frame.height)
                return geometry.position(atY: anchor)
            }
            sync?.scrollSource = { [weak self] position in
                guard let self, let scroll = self.scroll, let document = scroll.documentView,
                      let geometry = self.geometry() else { return }
                let y = ScrollSync.offset(
                    forAnchor: geometry.y(for: position),
                    viewport: scroll.contentView.bounds.height, content: document.frame.height)
                scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }

        private func geometry() -> SourceLineGeometry? {
            guard let view = scroll?.documentView as? NSTextView, view.textLayoutManager == nil,
                  let layoutManager = view.layoutManager, let container = view.textContainer else { return nil }
            let string = view.string as NSString
            if lineStarts == nil { lineStarts = SourceLineGeometry.lineStarts(of: string) }
            return SourceLineGeometry(
                layoutManager: layoutManager, container: container, lineStarts: lineStarts ?? [0],
                length: string.length, originY: view.textContainerOrigin.y,
                contentHeight: view.frame.height)
        }
    }
}

#endif
