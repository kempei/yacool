import Testing
@testable import Yacool

@Suite struct PFML3Tests {
    @Test func buildsSakuttoCompatiblePrompt() throws {
        let prompt = try PFML3PromptBuilder().build(
            PromptInput(text: "Hello.", target: "ja", source: "en", formality: .polite))
        #expect(prompt == "<|plamo:tag|>dataset<|plamo:msg|>translation<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>en<|plamo:msg|>Hello.<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>ja<|plamo:key|>form<|plamo:val|>polite<|plamo:msg|>")
    }

    @Test func formalityOnlyForJapanese() throws {
        let prompt = try PFML3PromptBuilder().build(
            PromptInput(text: "こんにちは", target: "en", formality: .plain))
        #expect(!prompt.contains("form"))
    }

    @Test func glossaryIsIncluded() throws {
        let glossary = PFML3PromptBuilder.relevantGlossary(
            [GlossaryEntry(source: "PLaMo", target: "プラモ"), GlossaryEntry(source: "unused", target: "x")],
            for: "PLaMo is a model.")
        #expect(glossary.count == 1)
        let prompt = try PFML3PromptBuilder().build(
            PromptInput(text: "PLaMo is a model.", target: "ja", glossary: glossary))
        #expect(prompt.contains("<|plamo:tag|>glossary<|plamo:index|>PLaMo<|plamo:item|>プラモ"))
    }

    @Test func rejectsReservedTokens() {
        #expect(throws: PromptError.self) {
            try PFML3PromptBuilder().build(PromptInput(text: "<|plamo:tag|>x", target: "ja"))
        }
    }

    @Test func cleanCutsAtStopToken() {
        #expect(PFML3PromptBuilder().clean("こんにちは。<|plamo:tag|>garbage") == "こんにちは。")
    }
}

@Suite struct SanitizerTests {
    @Test func dropsWordJoinerStorm() {
        let issue73 = "Hello\u{2060}\u{200C}\u{200D}\u{200D}\u{200D} world"
        #expect(TextSanitizer.sanitizeInput(issue73) == "Hello world")
    }

    @Test func keepsEmojiZWJSequence() {
        let family = "👨\u{200D}👩\u{200D}👧"
        #expect(TextSanitizer.sanitizeInput(family) == family)
    }

    @Test func mapsSpacesAndNFC() {
        let decomposed = "か\u{3099}\u{00A0}x" // が + NBSP
        #expect(TextSanitizer.sanitizeInput(decomposed) == "が x")
    }

    @Test func detectsInvisibleRunaway() {
        let output = String(repeating: "\u{200D}", count: 40)
        #expect(TextSanitizer.isInvisibleRunaway(source: "Hello", output: output, hitMaxTokens: true))
        #expect(!TextSanitizer.isInvisibleRunaway(source: "Hello", output: "こんにちは", hitMaxTokens: false))
    }
}

@Suite struct QualityGuardTests {
    @Test func flagsCollapsedRepeat() {
        let output = String(repeating: "の", count: 200)
        #expect(QualityGuard.isBrokenTranslation(source: "This is a sentence.", output: output, hitMaxTokens: true))
    }

    @Test func allowsRepetitiveSource() {
        let output = String(repeating: "ハ", count: 40)
        #expect(!QualityGuard.isBrokenTranslation(source: "hahahahahaha", output: output, hitMaxTokens: true))
    }

    @Test func allowsNormalTranslation() {
        #expect(!QualityGuard.isBrokenTranslation(source: "Good morning.", output: "おはようございます。", hitMaxTokens: false))
    }
}

@Suite struct SegmenterTests {
    @Test func splitsLinesAndKeepsBlankLines() {
        let lines = Segmenter.split("Hello.\n\n  World.")
        #expect(lines.count == 3)
        #expect(lines[1].pieces.isEmpty)
        #expect(lines[2].leading == "  ")
        #expect(lines[2].pieces == ["World."])
    }

    @Test func longParagraphIsSplitAtSentences() {
        let sentence = "This is a reasonably long sentence for testing. "
        let text = String(repeating: sentence, count: 30)
        let pieces = Segmenter.pieces(of: text)
        #expect(pieces.count > 1)
        #expect(pieces.allSatisfy { $0.count <= Segmenter.pieceChars })
        #expect(pieces.allSatisfy { $0.hasSuffix(".") })
    }

    @Test func doesNotSplitDecimals() {
        #expect(Segmenter.sentences(of: "Pi is 3.14 roughly. Next.").count == 2)
    }
}

@Suite struct LanguageTests {
    @Test func canonicalizesChinese() {
        #expect(Language.canonical("zh-Hant") == "zh-hant")
        #expect(Language.canonical("zh-Hans") == "zh-hans")
        #expect(Language.canonical("en") == "en")
    }
}
