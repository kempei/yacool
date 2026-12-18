import SwiftUI

struct SettingsView: View {
    var body: some View {
        #if os(macOS)
        TabView {
            EngineSettingsView()
                .tabItem { Label("翻訳方法", systemImage: "arrow.triangle.branch") }
            ModelSettingsView()
                .tabItem { Label("モデル", systemImage: "cpu") }
            GlossarySettingsView()
                .tabItem { Label("用語集", systemImage: "book") }
            GeneralSettingsView()
                .tabItem { Label("一般", systemImage: "gearshape") }
        }
        .padding()
        #else
        Form {
            Section {
                NavigationLink {
                    EngineSettingsView().navigationTitle("翻訳方法")
                } label: {
                    Label("翻訳方法", systemImage: "arrow.triangle.branch")
                }
                NavigationLink {
                    ModelSettingsView().navigationTitle("端末内のモデル")
                } label: {
                    Label("端末内のモデル", systemImage: "cpu")
                }
                NavigationLink {
                    GlossarySettingsView().navigationTitle("用語集")
                } label: {
                    Label("用語集", systemImage: "book")
                }
            }
            GeneralSettingsView.content
        }
        .navigationTitle("設定")
        #endif
    }
}

// MARK: - 翻訳方法

struct EngineSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var keyInput = ""
    @State private var editingKey = false
    @State private var status: KeyStatus = .none
    /// PLaMo API を使う前の同意
    @State private var consentRequest: APIConsentRequest?

    enum KeyStatus: Equatable {
        case none
        case checking
        case ok(String)
        case failed(String)
    }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                ForEach(TranslationPurpose.available) { purpose in
                    Picker(purpose.displayName, selection: Binding(
                        get: { model.defaultEngine(for: purpose) },
                        set: { kind in
                            if kind == .api, !model.apiConsentGiven {
                                consentRequest = APIConsentRequest(run: { model.setDefaultEngine(.api, for: purpose) })
                            } else {
                                model.setDefaultEngine(kind, for: purpose)
                            }
                        })
                    ) {
                        ForEach(EngineKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                }
            } header: {
                Text("用途ごとの既定")
            } footer: {
                Text(purposeFooter)
            }

            Section {
                if model.hasAPIKey && !editingKey {
                    LabeledContent("API キー") {
                        HStack {
                            Text("設定済み")
                                .foregroundStyle(.secondary)
                            Button("変更…") {
                                keyInput = ""
                                status = .none
                                editingKey = true
                            }
                            Button("削除", role: .destructive) {
                                try? model.setAPIKey("")
                                status = .none
                            }
                        }
                    }
                } else {
                    SecureField("API キー", text: $keyInput, prompt: Text("PLaMo API キーを貼り付け"))
                        .autocorrectionDisabled()
                    HStack {
                        Button("確認して保存") { checkAndSave() }
                            .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || status == .checking)
                        if editingKey {
                            Button("キャンセル") {
                                editingKey = false
                                keyInput = ""
                                status = .none
                            }
                        }
                    }
                }
                switch status {
                case .none:
                    EmptyView()
                case .checking:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("接続を確認しています…").foregroundStyle(.secondary)
                    }
                case .ok(let sample):
                    Label("接続できました (Hello. → \(sample))", systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                Picker("モデル", selection: $model.apiModel) {
                    ForEach(PlamoAPIModel.allCases) { apiModel in
                        Text(apiModel.displayName).tag(apiModel)
                    }
                }
                if let url = URL(string: "https://plamo.preferredai.jp/api") {
                    Link("PLaMo API について (登録・料金)", destination: url)
                }
            } header: {
                Text("PLaMo API")
            } footer: {
                Text("PLaMo API では、原文を Preferred Networks のサーバー (国内) に送って翻訳します。お試し版のモデルは 2027 年 1 月 31 日まで無料で、無料プランでも送った文章と訳文は学習に使われません。期間が過ぎると通常版に切り替わり、無料プランで通常版を使うと学習に使われることがあるため、個人情報や機密情報は送らないでください。長い文章は区画に分け、表示した部分とその少し先だけを送ります。1 時間以内に訳した文章は覚えておき、もう一度訳すときに送らないので、料金は重なりません (アプリを終了すると消えます)。API キーはこの端末のキーチェーンに保存します。")
            }
            APIUsageSection(ledger: model.apiUsage)
        }
        .formStyle(.grouped)
        .apiConsentSheet($consentRequest) { model.setAPIConsent(true) }
    }

    private var purposeFooter: String {
        #if os(macOS)
        "テキスト翻訳はメイン画面、クイック翻訳はショートカットキーで前面のアプリの文章を訳すときに使います。どちらも画面上のメニューでその場で切り替えられます。"
        #else
        "メイン画面のメニューでその場で切り替えることもできます。"
        #endif
    }

    private func checkAndSave() {
        // キーを確かめるにも API に送るので、先に同意をもらう
        guard model.apiConsentGiven else {
            consentRequest = APIConsentRequest(run: { checkAndSave() })
            return
        }
        let key = keyInput
        status = .checking
        Task {
            do {
                let sample = try await model.testAPIKey(key)
                try model.setAPIKey(key)
                keyInput = ""
                editingKey = false
                status = .ok(sample)
            } catch {
                status = .failed(error.localizedDescription)
            }
        }
    }
}

// MARK: - 一般

struct GeneralSettingsView: View {
    var body: some View {
        Form { Self.content }
            .formStyle(.grouped)
    }

    @MainActor
    static var content: some View { GeneralSettingsContent() }
}

private struct GeneralSettingsContent: View {
    @Environment(AppModel.self) private var model
    @State private var showLicenses = false

    var body: some View {
        @Bindable var model = model
        Section {
            Toggle("翻訳先と同じ言語が入力されたら日本語⇄英語を自動で切り替える", isOn: $model.autoSwapTarget)
            Picker("日本語の文体", selection: $model.formality) {
                Text("自動").tag(Formality?.none)
                ForEach(Formality.allCases, id: \.self) { formality in
                    Text(formality.displayName).tag(Optional(formality))
                }
            }
        } header: {
            Text("翻訳")
        }
        GlassStyleSettingsSection()
        #if os(macOS)
        QuickTranslateSettingsSection()
        PdfCraftSettingsSection()
        UpdateSettingsSection()
        #endif
        Section {
            LabeledContent("推論エンジン", value: "llama.cpp")
            #if os(macOS)
            LabeledContent("ライセンス") {
                Button("表示…") { showLicenses = true }
            }
            .sheet(isPresented: $showLicenses) { LicensesSheet() }
            #else
            NavigationLink("ライセンス") { LicensesView() }
            #endif
            Text("Built with PLaMo. PLaMo 3 Translate は Preferred Networks, Inc. の PLaMo Community License で提供されています。端末内のモデルで訳すときは、文章を端末の外に送りません。PLaMo API を使うときだけ、文章を Preferred Networks の PLaMo API に送ります。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("このアプリについて")
        }
    }
}

// MARK: - モデル

struct ModelSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showAddCustom = false

    var body: some View {
        let store = model.store
        Form {
            Section {
                ForEach(store.models) { entry in
                    ModelRow(entry: entry)
                }
            } header: {
                Text("翻訳モデル")
            } footer: {
                Text("ダウンロード済みのモデルを選ぶと切り替わります。使用中の容量: \(ByteCountFormatter.string(fromByteCount: store.storageUsed(), countStyle: .file))")
            }

            Section {
                Button {
                    showAddCustom = true
                } label: {
                    Label("URL からモデルを追加", systemImage: "plus")
                }
            } footer: {
                Text("より良いモデルが公開されたら、GGUF ファイルの URL を指定して追加できます。プロンプト形式が同じモデル (例: PLaMo 3 Translate の新しい版) に対応しています。")
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showAddCustom) {
            AddCustomModelView()
        }
    }
}

private struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let entry: ModelEntry
    @State private var confirmDelete = false

    var body: some View {
        let store = model.store
        let state = store.state(of: entry)
        let selected = store.selectedModelID == entry.id

        HStack(alignment: .top, spacing: 12) {
            Image(systemName: selected && state == .ready ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected && state == .ready ? Color.accentColor : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.displayName).font(.headline)
                Text(entry.summary).font(.caption).foregroundStyle(.secondary)
                if let url = entry.licenseURL {
                    Link(entry.licenseName, destination: url).font(.caption2)
                } else {
                    Text(entry.licenseName).font(.caption2).foregroundStyle(.secondary)
                }
                statusView(state)
            }
            Spacer()
            actions(state)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if state == .ready { store.selectedModelID = entry.id }
        }
        .confirmationDialog("\(entry.displayName) を削除しますか?", isPresented: $confirmDelete) {
            Button("ダウンロードしたファイルを削除", role: .destructive) { store.delete(entry) }
            if entry.isCustom {
                Button("一覧からも削除", role: .destructive) { store.removeCustomModel(entry) }
            }
        }
    }

    @ViewBuilder
    private func statusView(_ state: ModelState) -> some View {
        switch state {
        case .downloading(let received, let total):
            ProgressView(value: Double(received), total: Double(max(total, 1))) {
                Text("\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                    .font(.caption2)
                    .monospacedDigit()
            }
        case .verifying:
            Text("検証中…").font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.red)
        case .ready, .notDownloaded:
            EmptyView()
        }
    }

    @ViewBuilder
    private func actions(_ state: ModelState) -> some View {
        let store = model.store
        switch state {
        case .notDownloaded, .failed:
            HStack {
                Button("ダウンロード") { store.download(entry) }
                if entry.isCustom {
                    Button(role: .destructive) { store.removeCustomModel(entry) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        case .downloading:
            Button("キャンセル") { store.cancelDownload(entry) }
        case .verifying:
            EmptyView()
        case .ready:
            HStack {
                if store.selectedModelID != entry.id {
                    Button("使う") { store.selectedModelID = entry.id }
                }
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .disabled(store.selectedModelID == entry.id && store.models.filter(store.isReady).count == 1)
            }
        }
    }
}

private struct AddCustomModelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var urlText = ""
    @State private var sha256 = ""
    @State private var contextTokens = 2048
    @State private var format: PromptFormat = .pfml3

    private var url: URL? {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)),
              url.scheme == "https", url.pathExtension.lowercased() == "gguf" else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("表示名", text: $name)
                TextField("GGUF の URL (https://…/*.gguf)", text: $urlText)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                TextField("SHA-256 (任意・検証用)", text: $sha256)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Picker("プロンプト形式", selection: $format) {
                    ForEach(PromptFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Stepper("コンテキスト長: \(contextTokens)", value: $contextTokens, in: 1024...8192, step: 1024)
                Text("Hugging Face の場合は「resolve/<コミット>/<ファイル名>」形式の URL にすると、後から中身が変わりません。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .navigationTitle("モデルを追加")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") {
                        if let url {
                            model.store.addCustomModel(
                                name: name, url: url, sha256: sha256,
                                contextTokens: contextTokens, format: format)
                        }
                        dismiss()
                    }
                    .disabled(url == nil)
                }
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 380)
        #endif
    }
}

// MARK: - 用語集

struct GlossarySettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var source = ""
    @State private var target = ""

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                HStack {
                    TextField("原文の語", text: $source)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("訳語", text: $target)
                    Button {
                        model.glossary.append(GlossaryEntry(source: source, target: target))
                        source = ""
                        target = ""
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(source.trimmingCharacters(in: .whitespaces).isEmpty
                              || target.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("原文にこの語が含まれるとき、指定した訳語を使うようモデルに伝えます。")
            }

            if !model.glossary.isEmpty {
                Section("登録済み") {
                    ForEach(model.glossary) { entry in
                        HStack {
                            Text(entry.source)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            Text(entry.target)
                            Spacer()
                            Button(role: .destructive) {
                                model.glossary.removeAll { $0.id == entry.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

#if os(macOS)
// MARK: - アップデート (Mac のみ)

private struct UpdateSettingsSection: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        @Bindable var updater = updater
        Section {
            LabeledContent("バージョン") {
                HStack {
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                        .foregroundStyle(.secondary)
                    Button("アップデートを確認…") { updater.check() }
                        .disabled(!updater.canCheck)
                }
            }
            Toggle("新しい版を自動で確認する", isOn: $updater.checksAutomatically)
            Toggle("自動でダウンロードし、終了したときに入れ替える", isOn: $updater.installsAutomatically)
                .disabled(!updater.checksAutomatically)
        } header: {
            Text("アップデート")
        } footer: {
            Text(footer)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .disabled(!AppUpdater.isAvailable)
    }

    private var footer: String {
        guard AppUpdater.isAvailable else { return "開発中のビルドでは、アップデートを確認しません。" }
        let text = "1 日 1 回、GitHub に新しい版があるかを確かめます。文章や設定は送りません。"
        guard let date = updater.lastCheck else { return text }
        return text + "最後に確認: \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

// MARK: - クイック翻訳 (Mac のみ)

private struct QuickTranslateSettingsSection: View {
    @Environment(QuickTranslator.self) private var quick
    @State private var trusted = ScreenTextReader.isTrusted
    @State private var canCapture = ScreenCapture.isPermitted

    var body: some View {
        @Bindable var quick = quick
        Section {
            Toggle("ショートカットキーで前面のアプリの文章を翻訳する", isOn: $quick.isEnabled)
            Picker("ショートカットキー", selection: $quick.shortcut) {
                shortcuts(except: quick.isCaptureEnabled ? quick.captureShortcut : nil)
            }
            .disabled(!quick.isEnabled)
            if quick.isEnabled && quick.registrationFailed {
                Label("このショートカットはほかのアプリが使っています。別のキーを選んでください。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
            LabeledContent("アクセシビリティ") {
                if trusted {
                    Label("許可されています", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Text("未許可").foregroundStyle(.secondary)
                        Button("許可する…") {
                            ScreenTextReader.requestTrust()
                            quick.openSettings(for: .accessibility)
                        }
                    }
                }
            }
        } header: {
            Text("クイック翻訳")
        } footer: {
            Text("ブラウザで表示中のページやメールの本文など、前面のアプリの文章を読み取って小さなウインドウに訳文を表示します。文字を選択しているときは選択した部分だけを翻訳します。画面の文章を読むために、アクセシビリティの許可が必要です。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .task {
            // システム設定で許可されたら表示を更新する
            while !Task.isCancelled {
                trusted = ScreenTextReader.isTrusted
                canCapture = ScreenCapture.isPermitted
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
        Section {
            Toggle("ショートカットキーで画面の範囲を囲んで翻訳する", isOn: $quick.isCaptureEnabled)
            Picker("ショートカットキー", selection: $quick.captureShortcut) {
                shortcuts(except: quick.isEnabled ? quick.shortcut : nil)
            }
            .disabled(!quick.isCaptureEnabled)
            if quick.isCaptureEnabled && quick.captureRegistrationFailed {
                Label("このショートカットはほかで使われています。別のキーを選んでください。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }
            LabeledContent("画面収録") {
                if canCapture {
                    Label("許可されています", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    HStack {
                        Text("未許可").foregroundStyle(.secondary)
                        Button("許可する…") {
                            quick.requestCapturePermission()
                            quick.openSettings(for: .screenRecording)
                        }
                    }
                }
            }
        } header: {
            Text("画面の範囲を翻訳")
        } footer: {
            Text("画像の中の文字や動画の字幕など、選択できない文字を、画面をドラッグで囲んで翻訳します。文字の読み取りはこの Mac の中で行い、画像を外に送ることはありません。画面収録の許可が必要です。許可して Yacool を開き直すと、画面の取り込みについての確認がもう 1 つ出ます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// もう一方の機能で使っているキーは選べないようにする
    private func shortcuts(except used: HotKey.Shortcut?) -> some View {
        ForEach(HotKey.Shortcut.allCases.filter { $0 != used }) { shortcut in
            Text(shortcut.displayName).tag(shortcut)
        }
    }
}
#endif
