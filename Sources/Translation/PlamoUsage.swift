import Foundation
import Observation

/// PLaMo API の使用量 (トークン数)
struct PlamoUsage: Codable, Equatable, Sendable {
    var inputTokens = 0
    var outputTokens = 0
    /// 送った翻訳の回数
    var requests = 0
    /// そのうち、途中で止めて使用量が返ってこず、文字数から見積もった回数
    var estimatedRequests = 0

    static func + (lhs: PlamoUsage, rhs: PlamoUsage) -> PlamoUsage {
        PlamoUsage(
            inputTokens: lhs.inputTokens + rhs.inputTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            requests: lhs.requests + rhs.requests,
            estimatedRequests: lhs.estimatedRequests + rhs.estimatedRequests)
    }

    static func += (lhs: inout PlamoUsage, rhs: PlamoUsage) { lhs = lhs + rhs }

    var isEmpty: Bool { requests == 0 }
}

/// 1 回の翻訳の使用量の知らせ
struct PlamoUsageEvent: Sendable {
    var inputCharacters: Int
    var outputCharacters: Int
    /// API が返した使用量。途中で止めた (返ってこなかった) ときは nil
    var usage: PlamoUsage?
}

/// 通常版 (plamo-3.0-translate) の Standard プランの単価。
/// https://plamo.preferredai.jp/api#pricing (2026-12-13 時点、100 万トークンあたり・税抜)
enum PlamoPricing {
    static let inputYenPerMillion = 60.0
    static let outputYenPerMillion = 250.0
    static let taxRate = 0.10

    /// 税抜の料金 (円)
    static func yen(_ usage: PlamoUsage) -> Double {
        Double(usage.inputTokens) * inputYenPerMillion / 1_000_000
            + Double(usage.outputTokens) * outputYenPerMillion / 1_000_000
    }

    /// 税込の料金 (円)
    static func yenIncludingTax(_ usage: PlamoUsage) -> Double {
        yen(usage) * (1 + taxRate)
    }

    /// 表示用 (1 円未満は小数 2 桁)
    static func format(_ yen: Double) -> String {
        if yen < 10 { return String(format: "¥%.2f", yen) }
        if yen < 100 { return String(format: "¥%.1f", yen) }
        return "¥" + yen.rounded().formatted(.number.grouping(.automatic))
    }
}

/// API の使用量の記録。アプリを起動してからの分と、月ごとの累計 (端末に保存) を持つ。
/// 料金はお試し版を使っていても、通常版の単価で計算した参考値。
@MainActor
@Observable
final class PlamoUsageLedger {
    /// アプリを起動してからの使用量
    private(set) var session = PlamoUsage()
    /// 月ごとの使用量 ("2026-12" → 使用量)
    private(set) var monthly: [String: PlamoUsage]

    /// 途中で止めた翻訳の見積もりに使う、1 文字あたりのトークン数 (実際の使用量から更新する)
    private var measured = (inputCharacters: 0, inputTokens: 0, outputCharacters: 0, outputTokens: 0)
    private static let defaultInputTokensPerCharacter = 0.4
    private static let defaultOutputTokensPerCharacter = 0.8

    private let defaults: UserDefaults
    private let now: () -> Date
    private static let storageKey = "plamoUsage.monthly"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        monthly = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([String: PlamoUsage].self, from: $0) } ?? [:]
    }

    /// 料金の区切りの月 (日本時間)
    static func monthKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    var currentMonthKey: String { Self.monthKey(now()) }

    /// 今月の使用量
    var thisMonth: PlamoUsage { monthly[currentMonthKey] ?? PlamoUsage() }

    func record(_ event: PlamoUsageEvent) {
        var usage: PlamoUsage
        if let measuredUsage = event.usage {
            usage = measuredUsage
            usage.requests = 1
            usage.estimatedRequests = 0
            measured.inputCharacters += event.inputCharacters
            measured.inputTokens += measuredUsage.inputTokens
            measured.outputCharacters += event.outputCharacters
            measured.outputTokens += measuredUsage.outputTokens
        } else {
            usage = PlamoUsage(
                inputTokens: Int((Double(event.inputCharacters) * inputTokensPerCharacter).rounded(.up)),
                outputTokens: Int((Double(event.outputCharacters) * outputTokensPerCharacter).rounded(.up)),
                requests: 1,
                estimatedRequests: 1)
        }
        session += usage
        monthly[currentMonthKey, default: PlamoUsage()] += usage
        if let data = try? JSONEncoder().encode(monthly) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private var inputTokensPerCharacter: Double {
        measured.inputCharacters > 100
            ? Double(measured.inputTokens) / Double(measured.inputCharacters) : Self.defaultInputTokensPerCharacter
    }

    private var outputTokensPerCharacter: Double {
        measured.outputCharacters > 100
            ? Double(measured.outputTokens) / Double(measured.outputCharacters) : Self.defaultOutputTokensPerCharacter
    }
}
