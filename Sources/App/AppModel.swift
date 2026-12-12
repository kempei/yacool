import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 画面全体の状態。入力・言語設定・翻訳の実行とエンジンの読み込みを持つ。
@MainActor
@Observable
final class AppModel {
    let store = ModelStore()

    // 入力と出力
    var sourceText = "" { didSet { if sourceText != oldValue { scheduleTranslation() } } }
    private(set) var translatedText = ""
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
        guard TextSanitizer.hasTranslatableText(text) else {
            translatedText = ""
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
            await self.run(text: text, translator: translator, generation: current)
        }
    }

    func retranslate() {
        scheduleTranslation(delay: .zero)
    }

    private func run(text: String, translator: Translator, generation current: Int) async {
        var source = sourceLanguage
        var target = targetLanguage
        if source == nil {
            let detected = Language.detect(text)
            detectedSource = detected
            source = detected
            // 自動検出の結果が翻訳先と同じなら、日本語 ⇄ 英語に切り替える
            if autoSwapTarget, let detected, detected == target || (detected == "ja" && target == "ja-easy") {
                target = detected == "ja" ? "en" : "ja"
            }
        } else {
            detectedSource = nil
        }
        if source == target { source = nil }

        let request = TranslationRequest(
            text: text,
            source: source,
            target: target,
            formality: (target == "ja" || target == "ja-easy") ? formality : nil,
            glossary: glossary)

        isTranslating = true
        errorMessage = nil
        do {
            let outcome = try await translator.translate(request) { [weak self] partial in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    self.translatedText = partial
                }
            }
            guard generation == current else { return }
            translatedText = outcome.text
            failedPieces = outcome.failedPieces
        } catch is CancellationError {
            return
        } catch {
            guard generation == current else { return }
            errorMessage = error.localizedDescription
        }
        if generation == current { isTranslating = false }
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
        sourceLanguage = newSource
        targetLanguage = newTarget
        sourceText = output
    }

    func clear() {
        sourceText = ""
    }

    func copyTranslation() {
        #if canImport(UIKit)
        UIPasteboard.general.string = translatedText
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translatedText, forType: .string)
        #endif
    }

    func pasteSource() {
        #if canImport(UIKit)
        if let text = UIPasteboard.general.string { sourceText = text }
        #elseif canImport(AppKit)
        if let text = NSPasteboard.general.string(forType: .string) { sourceText = text }
        #endif
    }
}
