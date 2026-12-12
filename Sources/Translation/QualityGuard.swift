import Foundation

/// 翻訳結果が壊れていないかを判定する。jammaru/sakutto の text/degenerate.ts を移植。
enum QualityGuard {
    private struct RepeatPattern {
        let minLength: Int
        let minCopies: Int
        let coverage: Double
    }

    private static let outputRepeat = RepeatPattern(minLength: 16, minCopies: 8, coverage: 0.8)
    /// 笑い声や掛け声など、ソース自体が繰り返しのもの
    private static let sourceRepeat = RepeatPattern(minLength: 4, minCopies: 3, coverage: 0.5)

    private static func compact(_ value: String) -> [Character] {
        Array(value.filter { !$0.isWhitespace })
    }

    private static func matches(_ value: String, _ pattern: RepeatPattern) -> Bool {
        let text = compact(value)
        guard text.count >= pattern.minLength else { return false }
        let need = Int((Double(text.count) * pattern.coverage).rounded(.up))
        for size in 1...8 {
            for offset in 0..<size {
                var run = 0
                var previous: ArraySlice<Character> = []
                var index = offset
                while index + size <= text.count {
                    let unit = text[index..<(index + size)]
                    if unit == previous {
                        run += size
                    } else {
                        previous = unit
                        run = size
                    }
                    if run >= need && run / size >= pattern.minCopies { return true }
                    index += size
                }
            }
        }
        return false
    }

    /// 同じ短い単位を延々と繰り返す出力か
    static func isDegenerateOutput(_ value: String) -> Bool { matches(value, outputRepeat) }

    static func isRepetitiveSource(_ value: String) -> Bool { matches(value.lowercased(), sourceRepeat) }

    /// 本物の翻訳である可能性がとても低いときだけ true。
    /// 出力が短い単位の繰り返しで、ソースはそうではなく、かつトークン上限まで生成したか
    /// ソースに比べて極端に長いとき。
    static func isBrokenTranslation(source: String, output: String, hitMaxTokens: Bool) -> Bool {
        guard isDegenerateOutput(output) else { return false }
        if isRepetitiveSource(source) || isDegenerateOutput(source) { return false }
        if hitMaxTokens { return true }
        return compact(output).count >= max(compact(source).count * 8, 48)
    }

    /// 使えない出力 (繰り返しの暴走 or 不可視文字の暴走)
    static func isUnusable(source: String, output: String, cleaned: String, hitMaxTokens: Bool) -> Bool {
        isBrokenTranslation(source: source, output: output, hitMaxTokens: hitMaxTokens)
            || isBrokenTranslation(source: source, output: cleaned, hitMaxTokens: hitMaxTokens)
            || TextSanitizer.isInvisibleRunaway(source: source, output: output, hitMaxTokens: hitMaxTokens)
    }
}

/// トークン数の見積もり。jammaru/sakutto の text/tokens.ts を簡略化したもの。
enum TokenEstimator {
    private static let defaultOutputFactor = 2.0
    private static let unlistedOutputFactor = 4.0
    private static let outputFactors: [String: Double] = [
        "ja": 2, "ja-easy": 2, "en": 2, "zh-hans": 2.5, "zh-hant": 2.5,
        "ca": 3, "de": 3, "es": 3, "fr": 3, "it": 3, "nl": 3, "pl": 3, "id": 3, "ms": 3,
        "ko": 3, "ru": 3, "vi": 3,
    ]

    static func outputFactor(_ target: String) -> Double {
        outputFactors[target.lowercased()] ?? unlistedOutputFactor
    }

    private static func isCJK(_ v: UInt32) -> Bool {
        (0x2E80...0x2EFF).contains(v) || (0x3000...0x303F).contains(v) || (0x3040...0x30FF).contains(v)
            || (0x3100...0x312F).contains(v) || (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFFEF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }

    /// 文字種ごとの重みで大まかなトークン数を見積もる (多めに見積もる方向)
    static func estimate(_ text: String) -> Int {
        var tokens = 0.0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if scalar.properties.isWhitespace { tokens += 0.1; continue }
            if (0x30...0x39).contains(v) { tokens += 1; continue }
            if v < 0x80 {
                tokens += scalar.properties.generalCategory == .otherPunctuation
                    || scalar.properties.generalCategory == .mathSymbol ? 0.5 : 0.3
                continue
            }
            if isCJK(v) { tokens += 1; continue }
            if v > 0xFFFF { tokens += 8; continue } // 絵文字などはバイトフォールバック
            if (0x0100...0x024F).contains(v) { tokens += 1.7; continue }
            if (0x0900...0x0DFF).contains(v) || (0x0E80...0x109F).contains(v) { tokens += 3.3; continue }
            tokens += 1.2
        }
        return max(1, Int(tokens.rounded(.up)))
    }

    /// 生成の max_tokens
    static func completionBudget(sourceTokens: Int, target: String) -> Int {
        max(32, Int((Double(sourceTokens) * outputFactor(target)).rounded(.up)) + 16)
    }
}
