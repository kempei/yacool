import Foundation

/// モデルへの入力と出力から不可視文字の暴走要因を取り除く。
/// jammaru/sakutto の text/sanitize.ts の方針を簡略化して移植したもの。
///
/// PLaMo 3 Translate は WORD JOINER / ZWNJ / ZWJ などの不可視文字を max_tokens まで
/// コピーし続けることがあるため、入力では意味を持たない不可視文字を落とす。
/// 絵文字の ZWJ シーケンスや結合文字を使う文字体系の ZWJ/ZWNJ、RTL 文中の双方向制御文字は残す。
enum TextSanitizer {
    enum Mode: Sendable { case careful, aggressive }

    static let zwj: UInt32 = 0x200D
    static let zwnj: UInt32 = 0x200C
    private static let maxInvisibleRun = 4

    private static let alwaysDrop: Set<UInt32> = [
        0x00AD, 0x034F, 0x115F, 0x1160, 0x180B, 0x180C, 0x180D, 0x180E, 0x180F,
        0x200B, 0x2060, 0x2061, 0x2062, 0x2063, 0x2064, 0x2065,
        0x206A, 0x206B, 0x206C, 0x206D, 0x206E, 0x206F,
        0x3164, 0xFEFF, 0xFFA0, 0xFFF9, 0xFFFA, 0xFFFB,
    ]

    private static let bidi: Set<UInt32> = [
        0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
        0x2066, 0x2067, 0x2068, 0x2069,
    ]

    // MARK: - 文字の分類

    private static func isC0OrC1(_ v: UInt32) -> Bool { v < 0x20 || (0x7F...0x9F).contains(v) }

    private static func isPrivateUse(_ v: UInt32) -> Bool {
        (0xE000...0xF8FF).contains(v) || (0xF0000...0xFFFFD).contains(v) || (0x100000...0x10FFFD).contains(v)
    }

    private static func isVariationSelector(_ v: UInt32) -> Bool {
        (0xFE00...0xFE0F).contains(v) || (0xE0100...0xE01EF).contains(v)
    }

    private static func isTag(_ v: UInt32) -> Bool { v == 0xE0001 || (0xE0020...0xE007F).contains(v) }

    private static func isSkinTone(_ v: UInt32) -> Bool { (0x1F3FB...0x1F3FF).contains(v) }

    /// Extended_Pictographic の近似 (Swift の Unicode.Scalar.Properties には無いため範囲で判定)
    private static func isPictographic(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        if (0x1F000...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v) { return true }
        if (0x2300...0x23FF).contains(v) || (0x2B00...0x2BFF).contains(v) { return true }
        return s.properties.isEmoji && v > 0xFF && !(0x30...0x39).contains(v)
    }

    private static func isEmojiNeighbor(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        if v == 0xFE0E || v == 0xFE0F || isSkinTone(v) || v == 0x20E3 { return true }
        if (0x1F1E6...0x1F1FF).contains(v) { return true } // regional indicator
        return isPictographic(s)
    }

    private static func isRTL(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (0x0590...0x08FF).contains(v) || (0xFB1D...0xFDFF).contains(v)
            || (0xFE70...0xFEFF).contains(v) || (0x10800...0x10FFF).contains(v)
            || (0x1E800...0x1EFFF).contains(v)
    }

    /// ZWJ/ZWNJ を意味のある形で使う文字体系 (アラビア・ヘブライ・インド系・東南アジア系など)
    private static func isJoiningScript(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return (0x0590...0x08FF).contains(v)   // ヘブライ〜アラビア拡張
            || (0x0900...0x0DFF).contains(v)   // インド系
            || (0x0F00...0x109F).contains(v)   // チベット・ミャンマー
            || (0x1780...0x18AF).contains(v)   // クメール・モンゴル
            || (0x1900...0x1AAF).contains(v)
            || (0x1B00...0x1C4F).contains(v)
            || (0xA800...0xA82F).contains(v)
            || (0xA980...0xA9DF).contains(v)
            || (0xAA00...0xAADF).contains(v)
            || (0x11000...0x116CF).contains(v)
    }

    private static func isLetter(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    private static func isMark(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    private static func isVisible(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol,
             .nonspacingMark, .spacingMark, .enclosingMark:
            true
        default:
            false
        }
    }

    private static func mapSpace(_ s: Unicode.Scalar) -> String? {
        switch s.value {
        case 0x09: return " "
        case 0x0A, 0x0D, 0x2028, 0x2029: return "\n"
        default: return s.properties.generalCategory == .spaceSeparator ? " " : nil
        }
    }

    // MARK: - 前処理

    private static func normalize(_ text: String) -> [Unicode.Scalar] {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return Array(unified.precomposedStringWithCanonicalMapping.unicodeScalars)
    }

    private static func previousNonJoiner(_ scalars: [Unicode.Scalar], _ index: Int) -> Unicode.Scalar? {
        var i = index - 1
        while i >= 0 {
            let v = scalars[i].value
            if v != zwj, v != zwnj, !isVariationSelector(v), !isSkinTone(v) { return scalars[i] }
            i -= 1
        }
        return nil
    }

    private static func nextNonJoiner(_ scalars: [Unicode.Scalar], _ index: Int) -> Unicode.Scalar? {
        var i = index + 1
        while i < scalars.count {
            let v = scalars[i].value
            if v != zwj, v != zwnj, !isVariationSelector(v) { return scalars[i] }
            i += 1
        }
        return nil
    }

    private static func keepJoiner(_ scalars: [Unicode.Scalar], _ index: Int, mode: Mode) -> Bool {
        let point = scalars[index].value
        let prev = previousNonJoiner(scalars, index)
        let next = nextNonJoiner(scalars, index)
        // 絵文字の ZWJ シーケンス (家族・職業など)
        if point == zwj, let prev, let next, isEmojiNeighbor(prev), isEmojiNeighbor(next) { return true }
        // ヴィラーマ・結合記号の直後 (マラヤーラム語のチッル文字など)
        if index > 0, isMark(scalars[index - 1]), isJoiningScript(scalars[index - 1]) { return true }
        if mode == .aggressive { return false }
        guard let prev, let next else { return false }
        return isLetter(prev) && isJoiningScript(prev) && isLetter(next) && isJoiningScript(next)
    }

    private static func keepVariationSelector(_ point: UInt32, previous: Unicode.Scalar?, mode: Mode) -> Bool {
        guard let previous else { return false }
        if point == 0xFE0E || point == 0xFE0F {
            return isVisible(previous) || isEmojiNeighbor(previous)
        }
        if mode == .aggressive { return false }
        return isVisible(previous)
    }

    private static func inEmojiTagSequence(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        var i = index
        while i >= 0, isTag(scalars[i].value) { i -= 1 }
        guard i >= 0, isPictographic(scalars[i]) else { return false }
        var j = index
        while j < scalars.count {
            if scalars[j].value == 0xE007F { return true }
            if !isTag(scalars[j].value) { return false }
            j += 1
        }
        return false
    }

    private static func isDefaultIgnorable(_ s: Unicode.Scalar) -> Bool {
        alwaysDrop.contains(s.value) || s.properties.isDefaultIgnorableCodePoint
    }

    /// 翻訳前のテキストを整える (NFC 化・空白の正規化・不要な不可視文字の除去)。冪等。
    static func sanitizeInput(_ text: String, mode: Mode = .careful) -> String {
        let scalars = normalize(text)
        let hasRTL = scalars.contains(where: isRTL)
        var output = String.UnicodeScalarView()

        for (index, scalar) in scalars.enumerated() {
            let v = scalar.value
            if let space = mapSpace(scalar) {
                output.append(contentsOf: space.unicodeScalars)
                continue
            }
            if isC0OrC1(v) || isPrivateUse(v) { continue }
            let previous: Unicode.Scalar? = index > 0 ? scalars[index - 1] : nil

            if v == zwj || v == zwnj {
                if keepJoiner(scalars, index, mode: mode) { output.append(scalar) }
                continue
            }
            if bidi.contains(v) {
                if mode == .careful && hasRTL { output.append(scalar) }
                continue
            }
            if isVariationSelector(v) {
                if keepVariationSelector(v, previous: previous, mode: mode) { output.append(scalar) }
                continue
            }
            if isTag(v) {
                if inEmojiTagSequence(scalars, index) { output.append(scalar) }
                continue
            }
            if isDefaultIgnorable(scalar) { continue }
            output.append(scalar)
        }
        return String(output)
    }

    /// モデル出力から暴走した不可視文字や制御文字を取り除く。
    static func sanitizeModelOutput(_ text: String) -> String {
        let scalars = normalize(text)
        let hasRTL = scalars.contains(where: isRTL)

        var keep: [Bool] = scalars.enumerated().map { index, scalar in
            let v = scalar.value
            if v == 0x09 || v == 0x0A { return true }
            if isC0OrC1(v) || isPrivateUse(v) || alwaysDrop.contains(v) { return false }
            let previous: Unicode.Scalar? = index > 0 ? scalars[index - 1] : nil
            if v == zwj || v == zwnj { return keepJoiner(scalars, index, mode: .careful) }
            if bidi.contains(v) { return hasRTL }
            if isVariationSelector(v) { return keepVariationSelector(v, previous: previous, mode: .careful) }
            if isTag(v) { return inEmojiTagSequence(scalars, index) }
            if isDefaultIgnorable(scalar) { return false }
            return true
        }

        // 長く連続した ZWJ/ZWNJ/双方向制御/タグ文字は暴走とみなして落とす
        func isInvisibleRun(_ v: UInt32) -> Bool { v == zwj || v == zwnj || bidi.contains(v) || isTag(v) }
        var cursor = 0
        while cursor < scalars.count {
            guard isInvisibleRun(scalars[cursor].value) else { cursor += 1; continue }
            let start = cursor
            var protected = false
            while cursor < scalars.count, isInvisibleRun(scalars[cursor].value) {
                if keep[cursor] && isTag(scalars[cursor].value) { protected = true }
                cursor += 1
            }
            if !protected && cursor - start > maxInvisibleRun {
                for i in start..<cursor { keep[i] = false }
            }
        }

        var kept: [Unicode.Scalar] = []
        for (index, scalar) in scalars.enumerated() where keep[index] { kept.append(scalar) }
        while let last = kept.last, last.value == zwj || last.value == zwnj {
            if last.value == zwj, kept.count >= 2, isMark(kept[kept.count - 2]) { break }
            kept.removeLast()
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: kept)
        return String(view)
    }

    /// 不可視文字・空白を除いて目に見える内容があるか
    static func hasTranslatableText(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if isC0OrC1(v) || isPrivateUse(v) || alwaysDrop.contains(v) { continue }
            if v == zwj || v == zwnj || bidi.contains(v) || isVariationSelector(v) || isTag(v) { continue }
            if isDefaultIgnorable(scalar) || mapSpace(scalar) != nil { continue }
            if isVisible(scalar) { return true }
        }
        return false
    }

    static func visibleContent(_ text: String) -> String {
        var view = String.UnicodeScalarView()
        for scalar in sanitizeInput(text).unicodeScalars where isVisible(scalar) { view.append(scalar) }
        return String(view)
    }

    /// 実際のソースに対して、見える文字がほとんど無い出力 (不可視文字の暴走) か
    static func isInvisibleRunaway(source: String, output: String, hitMaxTokens: Bool) -> Bool {
        guard hasTranslatableText(source) else { return false }
        let visibleCount = visibleContent(output).unicodeScalars.count
        let compact = output.unicodeScalars.filter { !$0.properties.isWhitespace }.count
        if visibleCount == 0 { return compact > 0 }
        let validTags = sanitizeModelOutput(output).unicodeScalars.filter { isTag($0.value) }.count
        let hidden = max(0, compact - visibleCount)
        let significant = max(0, hidden - validTags)
        if significant >= max(16, visibleCount * 8) { return true }
        return hitMaxTokens && significant >= 16 && significant > visibleCount * 4
    }
}
