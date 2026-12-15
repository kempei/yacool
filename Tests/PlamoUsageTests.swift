import Foundation
import Testing
@testable import Yacool

/// API の料金の目安
@MainActor
struct PlamoUsageTests {
    private func makeLedger(_ date: String) -> (PlamoUsageLedger, UserDefaults) {
        let defaults = UserDefaults(suiteName: "PlamoUsageTests-\(UUID().uuidString)")!
        let now = ISO8601DateFormatter().date(from: date)!
        return (PlamoUsageLedger(defaults: defaults, now: { now }), defaults)
    }

    @Test func pricesWithStandardRates() {
        // 入力 100 万トークン 60 円、出力 100 万トークン 250 円 (税抜)
        let usage = PlamoUsage(inputTokens: 1_000_000, outputTokens: 2_000_000)
        #expect(PlamoPricing.yen(usage) == 560)
        #expect(abs(PlamoPricing.yenIncludingTax(usage) - 616) < 0.0001)
        #expect(PlamoPricing.format(0.0123) == "¥0.01")
        #expect(PlamoPricing.format(12.34) == "¥12.3")
    }

    @Test func monthBoundaryIsJapanTime() {
        // 2026-12-31 15:00 UTC は日本時間で 2027-01-01 0:00
        #expect(PlamoUsageLedger.monthKey(ISO8601DateFormatter().date(from: "2026-12-31T14:59:00Z")!) == "2026-12")
        #expect(PlamoUsageLedger.monthKey(ISO8601DateFormatter().date(from: "2026-12-31T15:00:00Z")!) == "2027-01")
    }

    @Test func recordsSessionAndMonthAndPersists() {
        let (ledger, defaults) = makeLedger("2026-12-13T03:00:00Z")
        ledger.record(PlamoUsageEvent(inputCharacters: 200, outputCharacters: 100,
                                      usage: PlamoUsage(inputTokens: 80, outputTokens: 50)))
        ledger.record(PlamoUsageEvent(inputCharacters: 200, outputCharacters: 100,
                                      usage: PlamoUsage(inputTokens: 80, outputTokens: 50)))
        #expect(ledger.session == PlamoUsage(inputTokens: 160, outputTokens: 100, requests: 2))
        #expect(ledger.thisMonth == ledger.session)

        // 次に起動したとき: 今月の分は残り、起動後の分は 0 から
        let reopened = PlamoUsageLedger(defaults: defaults, now: { ISO8601DateFormatter().date(from: "2026-12-20T03:00:00Z")! })
        #expect(reopened.thisMonth.inputTokens == 160)
        #expect(reopened.session.isEmpty)
        // 翌月は 0 から
        let nextMonth = PlamoUsageLedger(defaults: defaults, now: { ISO8601DateFormatter().date(from: "2027-01-05T03:00:00Z")! })
        #expect(nextMonth.thisMonth.isEmpty)
        #expect(nextMonth.monthly["2026-12"]?.requests == 2)
    }

    @Test func estimatesInterruptedRequestsFromMeasuredRatio() {
        let (ledger, _) = makeLedger("2026-12-13T03:00:00Z")
        // まだ実測がないときは既定の比率 (入力 0.4・出力 0.8 トークン/文字)
        ledger.record(PlamoUsageEvent(inputCharacters: 100, outputCharacters: 10, usage: nil))
        #expect(ledger.session == PlamoUsage(inputTokens: 40, outputTokens: 8, requests: 1, estimatedRequests: 1))
        // 実測 (入力 0.25・出力 0.5 トークン/文字) のあとはその比率で見積もる
        ledger.record(PlamoUsageEvent(inputCharacters: 400, outputCharacters: 200,
                                      usage: PlamoUsage(inputTokens: 100, outputTokens: 100)))
        ledger.record(PlamoUsageEvent(inputCharacters: 100, outputCharacters: 10, usage: nil))
        #expect(ledger.session == PlamoUsage(inputTokens: 40 + 100 + 25, outputTokens: 8 + 100 + 5,
                                             requests: 3, estimatedRequests: 2))
    }
}
