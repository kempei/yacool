import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum QuickTranslateError: Error, LocalizedError {
    case modelNotReady
    var errorDescription: String? { "端末内の翻訳モデルを読み込み中です。少し待ってからもう一度お試しください。" }
}

/// PLaMo API に送る前の同意がまだないとき
struct APIConsentRequired: Error, LocalizedError {
    var errorDescription: String? { "PLaMo API に文章を送るには、送信への同意が必要です。設定の「翻訳方法」から PLaMo API を選び直してください。" }
}

/// 画面全体の状態。入力・言語設定・翻訳の実行とエンジンの読み込みを持つ。
@MainActor
@Observable
final class AppModel {
    /// ショートカットや URL から翻訳画面に文章を入れるため (アプリに 1 つだけ)
    @MainActor static weak var shared: AppModel?
    let store = ModelStore()

    // 入力と出力
    var sourceText = "" { didSet { if sourceText != oldValue { scheduleTranslation() } } }
    /// 書式付きの原文 (書式を保持する設定で HTML / RTF を貼ったとき)。書式が無ければ nil
    private(set) var sourceDocument: NSAttributedString?
    /// 入力欄の内容をモデル側から置き換えた回数。入力欄はこれが変わったら内容を取り直す
    private(set) var sourceRevision = 0
    /// 訳文 (区画に分けて訳す)。入力が空なら nil
    private(set) var document: TranslationDocument?
    /// 翻訳を始められなかった理由 (API キー未設定など)
    private var setupError: String?
    private(set) var detectedSource: String?

    var translatedText: String { document?.translatedText ?? "" }
    var isTranslating: Bool { document?.isTranslating ?? false }
    var failedPieces: Int { document?.failedPieces ?? 0 }
    var errorMessage: String? { setupError ?? document?.errorMessage }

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

    /// 用途ごとの既定の翻訳方法
    private(set) var defaultEngines: [TranslationPurpose: EngineKind] = [:]
    /// メイン画面で今使っている翻訳方法 (起動時と既定を変えたときに既定に戻る)
    var textEngine: EngineKind = .local { didSet { if textEngine != oldValue { retranslate() } } }

    // PLaMo API
    var apiModel: PlamoAPIModel {
        didSet {
            UserDefaults.standard.set(apiModel.rawValue, forKey: "plamoAPIModel")
            apiTranslator = nil
            if textEngine == .api { retranslate() }
        }
    }
    private(set) var hasAPIKey = false
    /// PLaMo API に文章を送ることに同意したか (App Store の審査ガイドライン 5.1.2(i): 外部の AI に送る前に許可を得る)
    private(set) var apiConsentGiven = UserDefaults.standard.bool(forKey: APIConsentView.defaultsKey)

    func setAPIConsent(_ given: Bool) {
        apiConsentGiven = given
        UserDefaults.standard.set(given, forKey: APIConsentView.defaultsKey)
        if given, textEngine == .api { retranslate() }
    }
    private var apiTranslator: APITranslator?
    /// API の訳文。キーやモデルを変えても残し、メイン画面・クイック翻訳・ファイルの翻訳で使い回す
    private let apiCache = TranslationCache()
    /// API の使用量と料金の目安
    let apiUsage = PlamoUsageLedger()

    /// API の使用量を記録する (別スレッドから呼ばれる)
    private var usageRecorder: @Sendable (PlamoUsageEvent) -> Void {
        let ledger = apiUsage
        return { event in Task { @MainActor in ledger.record(event) } }
    }
    private var translationTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    /// 古い翻訳の途中経過が新しい結果を上書きしないための世代番号
    private var generation = 0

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
        apiModel = defaults.string(forKey: "plamoAPIModel").flatMap(PlamoAPIModel.init(rawValue:)) ?? .trial
        for purpose in TranslationPurpose.allCases {
            defaultEngines[purpose] = defaults.string(forKey: purpose.defaultsKey).flatMap(EngineKind.init(rawValue:)) ?? .local
        }
        textEngine = defaultEngines[.text] ?? .local
        #if os(iOS)
        APIKeyStore.migrateToSharedGroup()
        #endif
        hasAPIKey = APIKeyStore.load() != nil
    }

    // MARK: - 翻訳方法

    func defaultEngine(for purpose: TranslationPurpose) -> EngineKind {
        defaultEngines[purpose] ?? .local
    }

    func setDefaultEngine(_ kind: EngineKind, for purpose: TranslationPurpose) {
        defaultEngines[purpose] = kind
        UserDefaults.standard.set(kind.rawValue, forKey: purpose.defaultsKey)
        if purpose == .text { textEngine = kind }
    }

    /// API キーを保存する (空なら削除)
    func setAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            APIKeyStore.delete()
        } else {
            try APIKeyStore.save(trimmed)
        }
        hasAPIKey = !trimmed.isEmpty
        apiTranslator = nil
        if textEngine == .api { retranslate() }
    }

    /// API キーで短い文を訳してみる (設定画面の「接続を確認」)
    func testAPIKey(_ key: String) async throws -> String {
        let client = PlamoAPIClient(apiKey: key.trimmingCharacters(in: .whitespacesAndNewlines), model: apiModel)
        let result = try await client.translate(
            text: "Hello.", source: "en", target: "ja", formality: nil, glossary: [], onPartial: { _ in },
            onUsage: usageRecorder)
        return result.text
    }

    /// 翻訳方法に応じた翻訳器。使えないときはその理由をエラーで返す
    func engine(_ kind: EngineKind) throws -> any TranslationEngine {
        switch kind {
        case .local:
            guard let translator else { throw QuickTranslateError.modelNotReady }
            return translator
        case .api:
            guard apiConsentGiven else { throw APIConsentRequired() }
            if let apiTranslator { return apiTranslator }
            guard let key = APIKeyStore.load() else {
                hasAPIKey = false
                throw PlamoAPIError.missingKey
            }
            let created = APITranslator(client: PlamoAPIClient(apiKey: key, model: apiModel), cache: apiCache, onUsage: usageRecorder)
            apiTranslator = created
            return created
        }
    }

    /// 端末内のモデルの名前 (読み込み済みなら)
    var localModelName: String? { store.selectedModel?.displayName }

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

    /// 入力の 0.5 秒後に翻訳する (打ち終わりを待つ)
    private func scheduleTranslation(delay: Duration = .milliseconds(500)) {
        translationTask?.cancel()
        // 前の訳文は表示したまま、翻訳 (API の送信) だけを止める
        document?.cancel()
        generation += 1
        let current = generation
        let text = sourceText
        guard TextSanitizer.hasTranslatableText(text) else {
            document = nil
            detectedSource = nil
            setupError = nil
            return
        }
        let kind = textEngine
        let engine: any TranslationEngine
        do {
            engine = try self.engine(kind)
            setupError = nil
        } catch QuickTranslateError.modelNotReady {
            return  // 読み込みが終わったら翻訳する
        } catch {
            setupError = error.localizedDescription
            return
        }
        // 書式付きなら、書式を印に置き換えた行に分ける
        let plan = keepFormatting ? sourceDocument.map { RichPlan(document: $0) } : nil

        translationTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.generation == current else { return }
            let next = self.makeDocument(text: text, plan: plan, engine: engine, kind: kind,
                                         source: self.sourceLanguage, reusing: self.document)
            self.detectedSource = self.sourceLanguage == nil ? next.detectedSource : nil
            self.document = next
            next.start()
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

    /// 文章を区画に分けて訳す準備をする。API なら表示している部分だけを訳す
    func makeDocument(
        text: String,
        plan: RichPlan? = nil,
        engine: any TranslationEngine,
        kind: EngineKind,
        source: String?,
        reusing previous: TranslationDocument? = nil
    ) -> TranslationDocument {
        let (request, detected) = makeRequest(text: text, source: source)
        return TranslationDocument(
            text: text, plan: plan, request: request, detectedSource: detected,
            engine: engine, lazy: kind == .api, reusing: previous)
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

    #if os(macOS)
    // MARK: - ファイルの翻訳

    /// 実行中・直前のファイルの翻訳
    private(set) var fileJob: FileTranslationJob?

    /// PDF・Word・PowerPoint を、メイン画面で選んでいる翻訳方法で訳す
    func translateFile(_ url: URL) {
        if fileJob?.isRunning == true { return }
        let kind = textEngine
        let job = FileTranslationJob(source: url, engineKind: kind)
        fileJob = job
        guard FileTranslation.isSupported(url) else {
            job.fail(FileTranslationError.unsupported.localizedDescription)
            return
        }
        do {
            let engine = try self.engine(kind)
            job.start(engine: engine) { [weak self] sample in
                guard let self else { return TranslationRequest(text: sample, source: nil, target: "ja", formality: nil, glossary: []) }
                return self.makeRequest(text: sample, source: self.sourceLanguage).request
            }
        } catch {
            job.fail(error.localizedDescription)
        }
    }

    func dismissFileJob() {
        fileJob?.cancel()
        fileJob = nil
    }
    #endif

    /// 原文と訳文を入れ替える
    func swapLanguages() {
        let newSource = effectiveTarget == "ja-easy" ? "ja" : effectiveTarget
        let newTarget = sourceLanguage ?? detectedSource ?? (targetLanguage == "ja" ? "en" : "ja")
        let output = translatedText
        let rich = document.flatMap { document in
            document.plan.map { RichPlan.platformString(plan: $0, outputs: document.allLines) }
        }
        sourceLanguage = newSource
        targetLanguage = newTarget
        setSource(rich, text: output)
    }

    func clear() {
        setSource(nil, text: "")
    }

    func copyTranslation() {
        if let document, let plan = document.plan {
            RichText.copy(RichPlan.platformString(plan: plan, outputs: document.allLines))
            return
        }
        #if canImport(UIKit)
        UIPasteboard.general.string = translatedText
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translatedText, forType: .string)
        #endif
    }

    /// ショートカットなど、アプリの外から受け取った文章を訳す
    func translateExternal(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        setSource(nil, text: text)
    }

    /// yaku:// の URL を開いたとき。translate-clipboard: クリップボードを訳す、translate?text=…: その文章を訳す
    func handle(_ url: URL) {
        guard url.scheme == "yaku" else { return }
        switch url.host() {
        case "translate-clipboard":
            pasteSource()
        case "translate":
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "text" }?.value
            if let text { translateExternal(text) }
        default:
            break
        }
    }

    /// ペーストボタン: 入力欄の内容をクリップボードの内容で置き換える
    func pasteSource() {
        if let content = RichText.readPasteboard(keepFormatting: keepFormatting) {
            setSource(content, text: content.string)
        }
    }
}
