#if os(macOS)
import AppKit
import SwiftUI

/// 設定の「PDF の翻訳」: PdfCraft を使える (有効) かを出し、無効なら入れ方を示す
struct PdfCraftSettingsSection: View {
    static let downloadPage = URL(string: "https://github.com/storytold/pdfcraft/releases/latest")!

    @AppStorage(PdfCraft.pathDefaultsKey) private var chosenPath = ""
    @State private var found: URL?
    @State private var chooseError: String?
    @State private var installer = PdfCraftInstaller()

    var body: some View {
        Section {
            LabeledContent("PdfCraft") {
                if found != nil {
                    Label("有効", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("無効", systemImage: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
            }

            if let found {
                LabeledContent("場所") {
                    HStack {
                        Text(found.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(found.path)
                        Button("変更…") { choose() }
                        if !chosenPath.isEmpty {
                            Button("自動で探す") { chosenPath = "" }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PdfCraft を使うことで PDF 翻訳の見た目が向上します。")
                        .font(.callout)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("1. 「入れる」を押す (PdfCraft のコマンド約 100 MB を GitHub から取ってきます)")
                        Text("2. 終わると自動で有効になります (PdfCraft.app は要りません)")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    switch installer.state {
                    case .downloading(let fraction):
                        HStack {
                            ProgressView(value: fraction)
                            Text("\(Int(fraction * 100))%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("中止") { installer.cancel() }
                        }
                    case .installing:
                        ProgressView("確かめて入れています…")
                            .progressViewStyle(.linear)
                    case .idle, .failed:
                        HStack {
                            Button {
                                installer.install { refresh() }
                            } label: {
                                Label("入れる", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.borderedProminent)
                            Link("配布ページ", destination: Self.downloadPage)
                            Spacer()
                            Button("場所を選ぶ…") { choose() }
                        }
                    }
                    if case .failed(let message) = installer.state {
                        Text("入れられませんでした: \(message)")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let chooseError {
                        Text(chooseError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("PDF の翻訳")
        }
        .onAppear { refresh() }
        .onChange(of: chosenPath) { refresh() }
        // PdfCraft を入れてから戻ってきたときに見つけ直す
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        found = PdfCraft.locate()
        if found != nil { chooseError = nil }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "PdfCraft を選ぶ"
        panel.message = "PdfCraft のコマンド (pdfcraft-cli) を選んでください。"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var target = url
        // PdfCraft.app を選んだときは中のコマンドを使う
        if url.pathExtension == "app" {
            target = url.appendingPathComponent("Contents/MacOS/pdfcraft-cli")
        }
        guard FileManager.default.isExecutableFile(atPath: target.path) else {
            chooseError = "選んだものに pdfcraft-cli が見つかりませんでした。PdfCraft.app にはコマンドが入っていないので、「入れる」を使ってください。"
            return
        }
        chooseError = nil
        chosenPath = target.path
    }
}
#endif
