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

    var body: some View {
        Representable(model: model, revision: model.sourceRevision, keepFormatting: model.keepFormatting)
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

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PastingTextView {
        let view = PastingTextView()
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
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        view.keepFormatting = keepFormatting
        if context.coordinator.revision != revision {
            context.coordinator.revision = revision
            view.attributedText = displayedDocument(model)
            view.typingAttributes = RichText.baseAttributes
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let model: AppModel
        var revision = -1

        init(model: AppModel) { self.model = model }

        func edited(_ text: NSAttributedString) { model.sourceEdited(text) }

        func textViewDidChange(_ textView: UITextView) {
            edited(textView.attributedText)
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

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let view = PastingTextView()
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
        view.typingAttributes = RichText.baseAttributes
        view.delegate = context.coordinator
        view.textStorage?.setAttributedString(displayedDocument(model))
        scroll.documentView = view
        context.coordinator.revision = revision
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? PastingTextView else { return }
        view.keepFormatting = keepFormatting
        if context.coordinator.revision != revision {
            context.coordinator.revision = revision
            view.textStorage?.setAttributedString(displayedDocument(model))
            view.typingAttributes = RichText.baseAttributes
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: AppModel
        var revision = -1

        init(model: AppModel) { self.model = model }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, let storage = view.textStorage else { return }
            model.sourceEdited(NSAttributedString(attributedString: storage))
        }
    }
}

#endif
