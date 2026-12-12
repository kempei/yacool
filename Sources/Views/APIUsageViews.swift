import SwiftUI

/// API の料金の目安の 1 行表示 (翻訳画面の下に出す)。通常版の単価で計算した参考値
struct APIUsageBadge: View {
    let ledger: PlamoUsageLedger
    /// 狭い場所用 (今月の分だけ)
    var compact = false

    var body: some View {
        let session = PlamoPricing.yenIncludingTax(ledger.session)
        let month = PlamoPricing.yenIncludingTax(ledger.thisMonth)
        Label(compact ? "今月 \(PlamoPricing.format(month))" : "起動後 \(PlamoPricing.format(session))・今月 \(PlamoPricing.format(month))",
              systemImage: "yensign.circle")
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .help("PLaMo API の料金の目安 (税込)。お試し版を使っていても、通常版 (plamo-3.0-translate) の Standard プランの単価で計算しています。詳しくは設定 → 翻訳方法。")
    }
}

/// 設定画面の使用量と料金の目安
struct APIUsageSection: View {
    let ledger: PlamoUsageLedger

    var body: some View {
        Section {
            row("アプリを起動してから", ledger.session)
            row("今月 (\(monthLabel(ledger.currentMonthKey)))", ledger.thisMonth)
            if let previousKey, let previous = ledger.monthly[previousKey], !previous.isEmpty {
                row("先月 (\(monthLabel(previousKey)))", previous)
            }
        } header: {
            Text("PLaMo API の料金の目安")
        } footer: {
            Text("お試し版を使っていても、通常版 (plamo-3.0-translate) の Standard プランの単価 (100 万トークンあたり入力 \(Int(PlamoPricing.inputYenPerMillion)) 円・出力 \(Int(PlamoPricing.outputYenPerMillion)) 円、税抜) で計算した参考値です。表示は税込 (10%)。月は日本時間で区切ります。入力を直して途中で止めた翻訳は、API から使用量が返らないため文字数から見積もっています (「見積もり」の回数)。この端末で訳した分だけを数えます。")
        }
    }

    private func row(_ title: String, _ usage: PlamoUsage) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(PlamoPricing.format(PlamoPricing.yenIncludingTax(usage))) (税抜 \(PlamoPricing.format(PlamoPricing.yen(usage))))")
                    .monospacedDigit()
                Text(detail(usage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        } label: {
            Text(title)
        }
    }

    private func detail(_ usage: PlamoUsage) -> String {
        var text = "入力 \(usage.inputTokens.formatted()) / 出力 \(usage.outputTokens.formatted()) トークン・\(usage.requests.formatted()) 回"
        if usage.estimatedRequests > 0 { text += " (うち見積もり \(usage.estimatedRequests.formatted()) 回)" }
        return text
    }

    private var previousKey: String? {
        let parts = ledger.currentMonthKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        let (year, month) = parts[1] == 1 ? (parts[0] - 1, 12) : (parts[0], parts[1] - 1)
        return String(format: "%04d-%02d", year, month)
    }

    private func monthLabel(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return key }
        return "\(parts[0]) 年 \(parts[1]) 月"
    }
}
