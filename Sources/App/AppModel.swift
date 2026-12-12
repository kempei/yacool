import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum QuickTranslateError: Error, LocalizedError {
    case modelNotReady
    var errorDescription: String? { "翻訳モデルを読み込み中です。少し待ってからもう一度お試しください。" }
}

/// 画面全体の状態。入力・言語設定・翻訳の実行とエンジンの読み込みを持つ。
@MainActor
@Observable
final class AppModel {
    let store = ModelStore()

    // 入力と出力
    var sourceText = "" { didSet { if sourceText != oldValue { scheduleTranslation() } } }
    /// 書式付きの原文 (書式を保持する設定で HTML / RTF を貼ったとき)。書式が無ければ nil
    private(set) var sourceDocument: NSAttributedString?
    /// 入力欄の内容をモデル側から置き換えた回数。入力欄はこれが変わったら内容を取り直す
    private(set) var sourceRevision = 0
    private(set) var translatedText = ""
    /// 書式付きの訳文 (原文が書式付きのとき)
    private(set) var translatedRich: AttributedString?
    private var richResult: (plan: RichPlan, outputs: [String])?
    private(set) var isTranslating = false
    private(set) var failedPieces = 0
    private(set) var errorMessage: String?
    private(set) var detectedSource: String?

    // 言語
    /// nil なら自動検出
    var sourceLanguage: String? { didSet { save(); retranslate() } }
    var targetLanguage: String { didSet { save(); retranslate() } }
    /// 自動検出で翻訳先と同じ言語だったときに英日を自動で入れ替える
    var autoSwapTarget = true { didSet { save() } }

    // オプション
    var formality: Formality? { didSet { save(); retranslate() } }
    var glossary: [GlossaryEntry] { didSet { save(); retranslate() } }
    /// HTML / RTF を貼ったときに書式を保つか (オフならテキストだけを貼る)
    var keepFormatting: Bool {
        didSet {
            save()
            // オフにしたら今の原文も書式を外す
            if !keepFormatting, sourceDocument != nil { setSource(nil, text: sourceText) }
        }
    }

    // エンジン
    enum EngineState: Equatable {
        case idle
        case loading(String)
        case ready(String)
        case failed(String)
    }
    private(set) var engineState: EngineState = .idle
    private var translator: Translator?
    private var translationTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    /// 古い翻訳の途中経過が新しい結果を上書きしないための世代番号
    private var generation = 0

    static let maxCharacters = 5000

    init() {
        let defaults = UserDefaults.standard
        sourceLanguage = defaults.string(forKey: "sourceLanguage")
        targetLanguage = defaults.string(forKey: "targetLanguage") ?? "ja"
        autoSwapTarget = defaults.object(forKey: "autoSwapTarget") as? Bool ?? true
        formality = defaults.string(forKey: "formality").flatMap(Formality.init(rawValue:))
        keepFormatting = defaults.bool(forKey: "keepFormatting")
        if let data = defaults.data(forKey: "glossary"),
           let entries = try? JSONDecoder().decode([GlossaryEntry].self, from: data) {
            glossary = entries
        } else {
            glossary = []
        }
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(sourceLanguage, forKey: "sourceLanguage")
        defaults.set(targetLanguage, forKey: "targetLanguage")
        defaults.set(autoSwapTarget, forKey: "autoSwapTarget")
        defaults.set(formality?.rawValue, forKey: "formality")
        defaults.set(keepFormatting, forKey: "keepFormatting")
        defaults.set(try? JSONEncoder().encode(glossary), forKey: "glossary")
    }

    /// 初回起動時などに必要ならモデルをダウンロードする
    var needsSetup: Bool { store.firstReadyModel == nil }

    // MARK: - エンジン

    /// 選択中のモデルを読み込む。選択中のモデルが未ダウンロードならダウンロード済みのものを使う
    func loadSelectedModel() {
        guard let entry = store.selectedModel, store.isReady(entry) else {
            if let fallback = store.firstReadyModel {
                store.selectedModelID = fallback.id
                loadSelectedModel()
            }
            return
        }
        if case .ready(let id) = engineState, id == entry.id { return }
        if case .loading(let id) = engineState, id == entry.id { return }

        loadTask?.cancel()
        translationTask?.cancel()
        translator = nil
        engineState = .loading(entry.id)
        let path = store.fileURL(for: entry).path
        loadTask = Task { [weak self] in
            do {
                let engine = try await Task.detached(priority: .userInitiated) {
                    try LlamaEngine(modelPath: path, contextTokens: entry.contextTokens)
                }.value
                guard let self, !Task.isCancelled else { return }
                self.translator = Translator(engine: engine, model: entry)
                self.engineState = .ready(entry.id)
                self.retranslate()
            } catch {
                self?.engineState = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - 翻訳

    /// 入力の 0.5 秒後に翻訳する (DeepL のように打ち終わりを待つ)
    private func scheduleTranslation(delay: Duration = .milliseconds(500)) {
        translationTask?.cancel()
        generation += 1
        let current = generation
        let text = String(sourceText.prefix(Self.maxCharacters))
        // 書式付きなら、書式を印に置き換えた行に分ける
        var plan: RichPlan?
        if keepFormatting, let document = sourceDocument {
            let length = min(document.length, (text as NSString).length)
            plan = RichPlan(document: document.attributedSubstring(from: NSRange(location: 0, length: length)))
        }
        guard TextSanitizer.hasTranslatableText(text) else {
            translatedText = ""
            translatedRich = nil
            richResult = nil
            detectedSource = nil
            failedPieces = 0
            isTranslating = false
            errorMessage = nil
            return
        }
        guard let translator else { return }

        translationTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.run(text: text, plan: plan, translator: translator, generation: current)
        }
    }

    func retranslate() {
        scheduleTranslation(delay: .zero)
    }

    /// 翻訳要求を組み立てる。source が nil なら言語を検出し、必要なら日本語 ⇄ 英語を入れ替える
    func makeRequest(text: String, source fixedSource: String?) -> (request: TranslationRequest, detected: String?) {
        var source = fixedSource
        var target = targetLanguage
        var detected: String?
        if source == nil {
            detected = Language.detect(text)
            source = detected
            // 自動検出の結果が翻訳先と同じなら、日本語 ⇄ 英語に切り替える
            if autoSwapTarget, let detected, detected == target || (detected == "ja" && target == "ja-easy") {
                target = detected == "ja" ? "en" : "ja"
            }
        }
        if source == target { source = nil }
        let request = TranslationRequest(
            text: text,
            source: source,
            target: target,
            formality: (target == "ja" || target == "ja-easy") ? formality : nil,
            glossary: glossary)
        return (request, detected)
    }

    /// 画面の入力欄とは別に翻訳する (クイック翻訳用)。言語は常に自動検出
    var canTranslate: Bool { translator != nil }

    func translateDetached(
        _ text: String,
        onUpdate: @escaping @Sendable (String) -> Void
    ) async throws -> (outcome: TranslationOutcome, request: TranslationRequest) {
        guard let translator else { throw QuickTranslateError.modelNotReady }
        let (request, _) = makeRequest(text: text, source: nil)
        let outcome = try await translator.translate(request, onUpdate: onUpdate)
        return (outcome, request)
    }

    private func run(text: String, plan: RichPlan?, translator: Translator, generation current: Int) async {
        let (request, detected) = makeRequest(text: text, source: sourceLanguage)
        detectedSource = sourceLanguage == nil ? detected : nil

        isTranslating = true
        errorMessage = nil
        do {
            if let plan {
                let result = try await translator.translate(lines: plan.segmenterLines, request: request) { [weak self] partial in
                    Task { @MainActor in
                        guard let self, self.generation == current else { return }
                        self.showRich(plan: plan, outputs: partial)
                    }
                }
                guard generation == current else { return }
                showRich(plan: plan, outputs: result.lines)
                failedPieces = result.failedPieces
            } else {
                let outcome = try await translator.translate(request) { [weak self] partial in
                    Task { @MainActor in
                        guard let self, self.generation == current else { return }
                        self.translatedText = partial
                        self.translatedRich = nil
                        self.richResult = nil
                    }
                }
                guard generation == current else { return }
                translatedText = outcome.text
                translatedRich = nil
                richResult = nil
                failedPieces = outcome.failedPieces
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == current else { return }
            errorMessage = error.localizedDescription
        }
        if generation == current { isTranslating = false }
    }

    private func showRich(plan: RichPlan, outputs: [String]) {
        let rich = plan.render(outputs)
        translatedRich = rich
        translatedText = String(rich.characters)
        richResult = (plan, outputs)
    }

    // MARK: - 原文の更新

    /// モデル側から原文を置き換える (ペースト・消去・入れ替えなど)
    func setSource(_ document: NSAttributedString?, text: String) {
        let formatted = document.flatMap { keepFormatting && RichText.hasFormatting($0) ? $0 : nil }
        let documentChanged = (formatted == nil) != (sourceDocument == nil) || formatted.map { !$0.isEqual(sourceDocument) } ?? false
        sourceDocument = formatted
        sourceRevision += 1
        if sourceText != text {
            sourceText = text
        } else if documentChanged {
            retranslate()
        }
    }

    /// 入力欄で編集されたとき
    func sourceEdited(_ document: NSAttributedString) {
        let formatted = keepFormatting && RichText.hasFormatting(document) ? document : nil
        let documentChanged = (formatted == nil) != (sourceDocument == nil) || formatted.map { !$0.isEqual(sourceDocument) } ?? false
        sourceDocument = formatted
        if sourceText != document.string {
            sourceText = document.string
        } else if documentChanged {
            scheduleTranslation()
        }
    }

    /// 実際に使う翻訳先 (自動入れ替え後)
    var effectiveTarget: String {
        if sourceLanguage == nil, autoSwapTarget, let detected = detectedSource,
           detected == targetLanguage || (detected == "ja" && targetLanguage == "ja-easy") {
            return detected == "ja" ? "en" : "ja"
        }
        return targetLanguage
    }

    /// 原文と訳文を入れ替える
    func swapLanguages() {
        let newSource = effectiveTarget == "ja-easy" ? "ja" : effectiveTarget
        let newTarget = sourceLanguage ?? detectedSource ?? (targetLanguage == "ja" ? "en" : "ja")
        let output = translatedText
        let rich = richResult.map { RichPlan.platformString(plan: $0.plan, outputs: $0.outputs) }
        sourceLanguage = newSource
        targetLanguage = newTarget
        setSource(rich, text: output)
    }

    func clear() {
        setSource(nil, text: "")
    }

    func copyTranslation() {
        if let richResult {
            RichText.copy(RichPlan.platformString(plan: richResult.plan, outputs: richResult.outputs))
            return
        }
        #if canImport(UIKit)
        UIPasteboard.general.string = translatedText
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translatedText, forType: .string)
        #endif
    }

    /// ペーストボタン: 入力欄の内容をクリップボードの内容で置き換える
    func pasteSource() {
        if let content = RichText.readPasteboard(keepFormatting: keepFormatting) {
            setSource(content, text: content.string)
        }
    }
}
