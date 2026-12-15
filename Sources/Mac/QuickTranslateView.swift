#if os(macOS)
import SwiftUI

/// クイック翻訳のパネルの中身。ふだんは訳文だけを見せ、
/// 上の端にマウスを寄せると見出しが、下の端に寄せると操作の行が、ガラスを広げて現れる
struct QuickTranslateView: View {
    @Environment(QuickTranslator.self) private var quick
    @State private var showOriginal = false
    @State private var copied = false

    private var active: Bool {
        quick.phase == .reading || quick.document?.isTranslating == true
    }

    private var growsUp: Bool { quick.layout?.growsUp ?? false }

    /// 短い文は大きく見せる
    private var fontSize: CGFloat { quick.sourceText.count <= 60 ? 21 : 17 }

    var body: some View {
        VStack(spacing: 0) {
            if quick.showsHeader { header.transition(.opacity) }
            text
            if quick.showsFooter { footer.transition(.opacity) }
        }
        .background { QuickPanelBackdrop(active: active) }
        .clipShape(shape)
        .background { shadow }
        .frame(width: quick.layout?.width)
        // 行が広がっても訳文の位置が動かないように、広がる分の場所を空けておく
        .padding(.top, growsUp || quick.showsHeader ? 0 : QuickPanelLayout.headerHeight)
        .padding(.bottom, !growsUp || quick.showsFooter ? 0 : QuickPanelLayout.footerHeight)
        .padding(QuickPanelLayout.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: growsUp ? .bottom : .top)
        .ignoresSafeArea()
        .onChange(of: quick.sourceText) { showOriginal = false }
        .onChange(of: active) { quick.fitCard() }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuickPanelGlass.radius, style: .continuous)
    }

    /// ガラスの下は暗くせず、外側だけに落とす影
    private var shadow: some View {
        shape.fill(.black.opacity(0.32))
            .blur(radius: 14)
            .offset(y: 7)
            .mask {
                Rectangle().padding(-QuickPanelLayout.margin)
                    .overlay { shape.blendMode(.destinationOut) }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }

    private var text: some View {
        ScrollView {
            content
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    quick.fitCard(contentHeight: height)
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: quick.cardHeight)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
            }
        }
        .overlay(alignment: .top) { handle(hidden: quick.showsHeader) }
        .overlay(alignment: .bottom) { handle(hidden: quick.showsFooter) }
    }

    /// 端に何かあることを知らせる短い光。マウスがパネルに乗っている間だけ出す
    private func handle(hidden: Bool) -> some View {
        Capsule()
            .fill(QuickPanelPalette.line)
            .frame(width: 34, height: 3)
            .padding(7)
            .opacity(quick.pointerInside && !hidden ? 0.75 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: - 上: どこから読んだか

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                if let icon = quick.appIcon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "character.bubble").resizable().scaledToFit().foregroundStyle(QuickPanelPalette.line)
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(quick.appName ?? "クイック翻訳")
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if let languages = quick.languages, quick.screenText != nil {
                languageBadge(languages)
            }
            Button { quick.closePanel() } label: { Image(systemName: "xmark") }
                .buttonStyle(QuickPanelButtonStyle())
                .help("閉じる")
                .accessibilityLabel("閉じる")
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(height: QuickPanelLayout.headerHeight, alignment: .bottom)
    }

    private var subtitle: String {
        guard let screen = quick.screenText else {
            if case .failed = quick.phase { return "読み取れませんでした" }
            return "読み取っています…"
        }
        // 選択範囲なら、どこの文章かは見ればわかるので題名は省く
        guard screen.source != .selection, let title = screen.windowTitle, !title.isEmpty else {
            return label(for: screen.source)
        }
        return label(for: screen.source) + " · " + title
    }

    private func languageBadge(_ languages: (source: String?, target: String)) -> some View {
        HStack(spacing: 5) {
            Text(languages.source.flatMap { Language.named($0)?.name } ?? "自動")
                .foregroundStyle(.secondary)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(QuickPanelPalette.line)
            Text(Language.named(languages.target)?.name ?? languages.target)
        }
        .font(.system(size: 11, weight: .medium))
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.primary.opacity(0.06), in: .capsule)
    }

    // MARK: - 中: 訳文

    @ViewBuilder
    private var content: some View {
        switch quick.phase {
        case .idle, .reading:
            QuickPanelSkeleton()
        case .failed(let message):
            failure(message)
        case .translating, .done:
            VStack(alignment: .leading, spacing: 14) {
                if showOriginal {
                    Text(quick.sourceText)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            Capsule().fill(QuickPanelPalette.line).frame(width: 3)
                        }
                        .transition(.opacity)
                }
                if let document = quick.document {
                    TranslationDocumentView(document: document, fontSize: fontSize, reveals: true, revealHeld: !quick.panelShown)
                        .lineSpacing(6)
                        .id(ObjectIdentifier(document))
                    if let error = document.errorMessage {
                        HStack(spacing: 8) {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.red)
                            Button("再試行") { quick.switchEngine(quick.engine) }
                                .buttonStyle(.borderless)
                        }
                        .font(.caption)
                    }
                    RemainingChunksNote(document: document)
                    if document.failedPieces > 0 {
                        Label("\(document.failedPieces) か所は原文のまま", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: quick.needsPermission ? "lock.shield" : "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            .font(.system(size: 14))
            HStack {
                if quick.needsPermission {
                    Button("システム設定を開く") { quick.openAccessibilitySettings() }
                }
                Button("もう一度読み取る") { quick.reread() }
            }
        }
    }

    // MARK: - 下: 操作

    private var footer: some View {
        HStack(spacing: 4) {
            Menu {
                Picker("翻訳方法", selection: Binding(get: { quick.engine }, set: { quick.switchEngine($0) })) {
                    ForEach(EngineKind.allCases) { kind in
                        Label(kind.displayName, systemImage: kind.systemImage).tag(kind)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(quick.engine.displayName, systemImage: quick.engine.systemImage)
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(.primary.opacity(0.06), in: .capsule)
            .help("翻訳方法を切り替えて訳し直す")
            if quick.engine == .api {
                APIUsageBadge(ledger: quick.apiUsage, compact: true)
            }
            Spacer(minLength: 4)
            Button {
                withAnimation(.snappy(duration: 0.25)) { showOriginal.toggle() }
            } label: {
                Image(systemName: showOriginal ? "text.quote.rtl" : "text.quote")
            }
            .help(showOriginal ? "原文を隠す" : "原文を表示")
            .accessibilityLabel(showOriginal ? "原文を隠す" : "原文を表示")
            .disabled(quick.sourceText.isEmpty)
            Button { quick.reread() } label: { Image(systemName: "arrow.clockwise") }
                .help("もう一度読み取って翻訳する (\(quick.shortcut.displayName))")
                .accessibilityLabel("もう一度読み取る")
            Button { quick.openInMainWindow() } label: { Image(systemName: "macwindow") }
                .help("原文を Yaku のウインドウで開く")
                .accessibilityLabel("Yaku のウインドウで開く")
                .disabled(quick.sourceText.isEmpty)
            Button {
                quick.copyTranslation()
                withAnimation(.snappy) { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    withAnimation(.snappy) { copied = false }
                }
            } label: {
                Label(copied ? "コピー済み" : "コピー", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .contentTransition(.symbolEffect(.replace))
                    .fixedSize()
            }
            .buttonStyle(QuickPanelCopyButtonStyle())
            .padding(.leading, 6)
            .help("訳文をコピー")
            .disabled(quick.translatedText.isEmpty)
        }
        .buttonStyle(QuickPanelButtonStyle())
        .padding(.horizontal, 14)
        .frame(height: QuickPanelLayout.footerHeight)
    }

    // MARK: - 表示用

    private func label(for source: ScreenText.Source) -> String {
        switch source {
        case .selection: "選択範囲"
        case .webContent: "表示中の本文"
        case .window: "ウインドウの文章"
        }
    }
}
#endif
