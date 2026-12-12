#if os(macOS)
import SwiftUI

/// クイック翻訳のパネルの中身
struct QuickTranslateView: View {
    @Environment(QuickTranslator.self) private var quick
    @State private var showOriginal = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(minWidth: 320, minHeight: 200)
    }

    // MARK: - 上: どこから読んだか

    private var header: some View {
        HStack(spacing: 8) {
            if let screen = quick.screenText {
                Image(systemName: icon(for: screen.source))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label(for: screen.source) + " — " + screen.appName)
                        .font(.caption.weight(.semibold))
                    if let title = screen.windowTitle, !title.isEmpty {
                        Text(title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } else {
                Text("クイック翻訳")
                    .font(.caption.weight(.semibold))
            }
            Spacer()
            if let languages = quick.languages, quick.screenText != nil {
                Text(languageLabel(languages))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - 中: 訳文

    @ViewBuilder
    private var content: some View {
        switch quick.phase {
        case .idle, .reading:
            VStack(spacing: 10) {
                ProgressView()
                Text("画面の文章を読み取っています…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: quick.needsPermission ? "lock.shield" : "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if quick.needsPermission {
                    HStack {
                        Button("システム設定を開く") { quick.openAccessibilitySettings() }
                        Button("もう一度読み取る") { quick.reread() }
                    }
                } else {
                    Button("もう一度読み取る") { quick.reread() }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .translating, .done:
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let document = quick.document {
                        TranslationDocumentView(document: document, fontSize: 15)
                        if let error = document.errorMessage {
                            HStack(spacing: 8) {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.red)
                                Button("再試行") { quick.switchEngine(quick.engine) }
                                    .buttonStyle(.borderless)
                            }
                            .font(.caption)
                        }
                    }
                    if !quick.sourceText.isEmpty {
                        DisclosureGroup("原文", isExpanded: $showOriginal) {
                            Text(quick.sourceText)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        }
                        .font(.caption)
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - 下: 操作

    private var footer: some View {
        HStack(spacing: 12) {
            if quick.document?.isTranslating == true {
                ProgressView().controlSize(.small)
            }
            if let document = quick.document {
                RemainingChunksNote(document: document)
                    .font(.caption2)
            }
            if let failed = quick.document?.failedPieces, failed > 0 {
                Label("\(failed) か所は原文のまま", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            Spacer()
            if quick.engine == .api {
                APIUsageBadge(ledger: quick.apiUsage, compact: true)
            }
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
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("翻訳方法を切り替えて訳し直す")
            Button {
                quick.reread()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("もう一度読み取って翻訳する (\(quick.shortcut.displayName))")
            Button {
                quick.openInMainWindow()
            } label: {
                Image(systemName: "macwindow")
            }
            .help("原文を Yaku のウインドウで開く")
            .disabled(quick.sourceText.isEmpty)
            Button {
                quick.copyTranslation()
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            .help("訳文をコピー")
            .disabled(quick.translatedText.isEmpty)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - 表示用

    private func icon(for source: ScreenText.Source) -> String {
        switch source {
        case .selection: "text.cursor"
        case .webContent: "doc.richtext"
        case .window: "macwindow"
        }
    }

    private func label(for source: ScreenText.Source) -> String {
        switch source {
        case .selection: "選択範囲"
        case .webContent: "表示中の本文"
        case .window: "ウインドウの文章"
        }
    }

    private func languageLabel(_ languages: (source: String?, target: String)) -> String {
        let source = languages.source.flatMap { Language.named($0)?.name } ?? "自動"
        let target = Language.named(languages.target)?.name ?? languages.target
        return "\(source) → \(target)"
    }
}
#endif
