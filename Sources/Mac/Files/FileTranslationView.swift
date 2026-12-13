#if os(macOS)
import AppKit
import SwiftUI

extension FileTranslation {
    /// 訳すファイルを選んでもらう
    @MainActor
    static func chooseFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "翻訳するファイル"
        panel.prompt = "翻訳"
        panel.message = "PDF・Word (.docx)・PowerPoint (.pptx) を選んでください。訳したファイルは同じフォルダに「名前_ja」のように保存します。"
        panel.allowedContentTypes = contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// ファイルの翻訳の進み具合と結果
struct FileTranslationSheet: View {
    @Environment(AppModel.self) private var model
    let job: FileTranslationJob

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: job.source.path))
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.source.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Label(job.engineKind.displayName, systemImage: job.engineKind.systemImage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            status

            HStack {
                if job.engineKind == .api {
                    APIUsageBadge(ledger: model.apiUsage)
                }
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    @ViewBuilder
    private var status: some View {
        switch job.phase {
        case .reading:
            ProgressView("ファイルを読み込んでいます…")
                .progressViewStyle(.linear)
        case .translating:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: job.fraction)
                Text("翻訳しています… \(job.completed) / \(job.total) 段落")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        case .writing:
            ProgressView("ファイルを書き出しています…")
                .progressViewStyle(.linear)
        case .done(let url):
            VStack(alignment: .leading, spacing: 6) {
                Label("「\(url.lastPathComponent)」に保存しました", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if job.failedPieces > 0 {
                    Text("うまく訳せなかった \(job.failedPieces) か所は原文のまま残しています。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let note = job.note {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if job.source.pathExtension.lowercased() == "pdf" {
                    Text("PDF は元のページの上に訳文を重ねて描いています (白い四角の上に描くので、背景の色は隠れます)。PdfCraft を入れると、文字そのものを書き換えられます。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case .cancelled:
            Label("翻訳を中止しました", systemImage: "xmark.circle")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch job.phase {
        case .reading, .translating, .writing:
            Button("中止") { job.cancel() }
                .keyboardShortcut(.cancelAction)
        case .done(let url):
            Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("開く") {
                NSWorkspace.shared.open(url)
                model.dismissFileJob()
            }
            .keyboardShortcut(.defaultAction)
            Button("閉じる") { model.dismissFileJob() }
                .keyboardShortcut(.cancelAction)
        case .failed, .cancelled:
            Button("閉じる") { model.dismissFileJob() }
                .keyboardShortcut(.defaultAction)
        }
    }
}
#endif
