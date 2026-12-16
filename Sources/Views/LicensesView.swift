import SwiftUI

/// アプリに同梱しているライセンス文の一覧と本文
struct LicensesView: View {
    struct Entry: Identifiable, Hashable {
        let title: String
        let detail: String
        let file: String
        var id: String { file }
    }

    static var entries: [Entry] {
        #if os(macOS)
        common + [Entry(title: "Sparkle", detail: "自動更新 (MIT License)", file: "Sparkle-LICENSE")]
        #else
        common
        #endif
    }

    private static let common: [Entry] = [
        Entry(title: "PLaMo Community License（日本語）", detail: "翻訳モデル PLaMo 3 Translate", file: "PLaMo-Community-License-ja"),
        Entry(title: "PLaMo Community License (English)", detail: "翻訳モデル PLaMo 3 Translate", file: "PLaMo-Community-License-en"),
        Entry(title: "llama.cpp", detail: "推論エンジン (MIT License)", file: "llama.cpp-LICENSE"),
        Entry(title: "sakutto", detail: "翻訳の品質を保つ仕組みの移植元 (MIT License)", file: "sakutto-LICENSE"),
    ]

    var body: some View {
        List(Self.entries) { entry in
            NavigationLink(value: entry) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                    Text(entry.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("ライセンス")
        .navigationDestination(for: Entry.self) { entry in
            LicenseTextView(entry: entry)
        }
    }
}

private struct LicenseTextView: View {
    let entry: LicensesView.Entry

    private var text: String {
        Bundle.main.url(forResource: entry.file, withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map(Self.reflow)
            ?? "ライセンス文を読み込めませんでした。"
    }

    /// 固定の幅で折り返された行をつなげて、画面の幅で折り返せるようにする。
    /// 長い行の次に、字下げも箇条書きの記号もない行が続くときだけ折り返しとみなす
    /// (1 行 1 項目で字下げで構造を表している文はそのまま残る)
    static func reflow(_ text: String) -> String {
        var result: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let startsBlock = line.isEmpty || line.first?.isWhitespace == true
                || line.hasPrefix("- ") || line.hasPrefix("* ") || line.first?.isNumber == true
            if let previous = result.last, previous.count >= 60, !startsBlock {
                let joiner = (previous.last?.isASCII == true && line.first?.isASCII == true) ? " " : ""
                result[result.count - 1] = previous + joiner + line
            } else {
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(entry.title)
    }
}

#if os(macOS)
/// Mac の設定画面から開くシート
struct LicensesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LicensesView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("閉じる") { dismiss() }
                    }
                }
        }
        .frame(width: 560, height: 480)
    }
}
#endif
