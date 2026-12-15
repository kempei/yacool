import SwiftUI

/// 初回起動時のモデルダウンロード画面
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var agreed = false

    private var entry: ModelEntry { ModelCatalog.plamo08B }

    var body: some View {
        let state = model.store.state(of: entry)
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "character.book.closed.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 40)

                VStack(spacing: 8) {
                    Text("Yacool へようこそ")
                        .font(.largeTitle.bold())
                    Text("端末の中だけで翻訳します。テキストが外部に送られることはありません。")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(entry.displayName, systemImage: "cpu")
                            .font(.headline)
                        Text("翻訳モデル (約 \(ByteCountFormatter.string(fromByteCount: entry.size ?? 0, countStyle: .file))) を Hugging Face の公式リポジトリから一度だけダウンロードします。Wi-Fi での利用をおすすめします。")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Divider()
                        Text("このモデルは Preferred Networks, Inc. の PLaMo Community License で提供されています。利用前にライセンスを確認してください。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let url = entry.licenseURL {
                            Link("PLaMo Community License を読む", destination: url)
                                .font(.footnote)
                        }
                        Toggle("ライセンスを確認し、同意しました", isOn: $agreed)
                            .font(.callout)
                    }
                    .padding(4)
                }
                .frame(maxWidth: 520)

                switch state {
                case .downloading(let received, let total):
                    VStack(spacing: 8) {
                        ProgressView(value: Double(received), total: Double(max(total, 1)))
                        HStack {
                            Text("\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                                .monospacedDigit()
                            Spacer()
                            Button("キャンセル") { model.store.cancelDownload(entry) }
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 520)
                case .verifying:
                    ProgressView("ファイルを検証しています…")
                case .failed(let message):
                    VStack(spacing: 12) {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                        downloadButton(title: "再試行")
                    }
                case .ready:
                    ProgressView("準備しています…")
                case .notDownloaded:
                    downloadButton(title: "ダウンロードして始める")
                }

                Text("Built with PLaMo")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private func downloadButton(title: String) -> some View {
        Button {
            model.store.download(entry)
        } label: {
            Label(title, systemImage: "arrow.down.circle.fill")
                .frame(maxWidth: 320)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(!agreed)
    }
}
