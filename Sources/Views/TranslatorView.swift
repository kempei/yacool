import SwiftUI

/// 原文と訳文を左右に並べる翻訳画面
struct TranslatorView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var copied = false
    /// 左右に並べているときの原文と訳文の同期スクロール
    @State private var sync = ScrollSync()
    /// 縦に並べているとき、どちらを読んでいるか。訳文をスクロールし始めたら原文側をたたんで訳文を広げ、
    /// 原文をスクロールし始めたら原文側を少し広げる
    @State private var reading = Reading.both

    enum Reading { case both, source, translation }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 640
            let _ = sync.enabled = wide
            let collapsed = !wide && reading == .translation
            VStack(spacing: 0) {
                if !collapsed {
                    header
                    Divider()
                    LanguageBar()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    Divider()
                }
                if wide {
                    HStack(spacing: 0) {
                        sourcePane
                        Divider()
                        targetPane
                    }
                } else {
                    // 訳文の読んでいる位置を保つため、たたんでも訳文は同じビューのまま
                    GeometryReader { panes in
                        VStack(spacing: 0) {
                            if collapsed {
                                collapsedSourceBar
                            } else {
                                sourcePane
                                    .frame(height: panes.size.height * (reading == .source ? 0.68 : 0.5))
                            }
                            Divider()
                            targetPane
                        }
                    }
                }
            }
        }
        .onChange(of: model.sourceText.isEmpty) { _, empty in
            if empty { setReading(.both) }
        }
        #if os(macOS)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, FileTranslation.isSupported(url) else { return false }
            model.translateFile(url)
            return true
        }
        .sheet(item: Binding(get: { model.fileJob }, set: { if $0 == nil { model.dismissFileJob() } })) { job in
            FileTranslationSheet(job: job)
                .interactiveDismissDisabled(job.isRunning)
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完了") { showSettings = false }
                        }
                    }
            }
        }
        #endif
    }

    // MARK: - ヘッダー

    private var header: some View {
        HStack(spacing: 10) {
            Text("Yaku")
                .font(.title3.bold())
            engineBadge
            Spacer()
            #if os(macOS)
            Button {
                if let url = FileTranslation.chooseFile() { model.translateFile(url) }
            } label: {
                Label("ファイルを翻訳", systemImage: "doc.text")
            }
            .buttonStyle(.borderless)
            .help("PDF・Word・PowerPoint のファイルを訳して「名前_ja」のように保存する (⌘O)。ウインドウにドロップしても訳せます")
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("設定")
            #else
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("設定")
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// 今の翻訳方法。押すと切り替えられる
    private var engineBadge: some View {
        @Bindable var model = model
        return Menu {
            Picker("翻訳方法", selection: $model.textEngine) {
                ForEach(EngineKind.allCases) { kind in
                    Label(engineTitle(kind), systemImage: kind.systemImage).tag(kind)
                }
            }
            .pickerStyle(.inline)
        } label: {
            engineLabel
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("翻訳方法を切り替える")
    }

    private func engineTitle(_ kind: EngineKind) -> String {
        switch kind {
        case .local: "端末内: \(model.localModelName ?? "モデル")"
        case .api: model.hasAPIKey ? "PLaMo API" : "PLaMo API (キー未設定)"
        }
    }

    @ViewBuilder
    private var engineLabel: some View {
        let name = model.localModelName ?? ""
        if model.textEngine == .api {
            Label("PLaMo API", systemImage: "cloud")
                .badgeStyle(model.hasAPIKey ? .blue : .red)
        } else {
            switch model.engineState {
            case .loading:
                Label("\(name) を読み込み中", systemImage: "hourglass")
                    .badgeStyle(.orange)
            case .ready:
                Label(name, systemImage: "lock.shield")
                    .badgeStyle(.green)
            case .failed:
                Label("読み込み失敗", systemImage: "exclamationmark.triangle")
                    .badgeStyle(.red)
            case .idle:
                Label("端末内のモデル", systemImage: "lock.shield")
                    .badgeStyle(.secondary)
            }
        }
    }

    // MARK: - 原文

    private var sourcePane: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                SourceTextView(sync: sync, onUserScroll: { setReading(.source) })
                if model.sourceText.isEmpty {
                    Text("翻訳するテキストを入力")
                        .font(.system(size: 20))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            HStack(spacing: 14) {
                Button {
                    model.pasteSource()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                }
                .help("ペースト")
                .accessibilityLabel("ペースト")
                if !model.sourceText.isEmpty {
                    Button {
                        model.clear()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .help("消去")
                    .accessibilityLabel("消去")
                }
                Toggle(isOn: $model.keepFormatting) {
                    Label(model.keepFormatting ? "書式を保持: オン" : "書式を保持: オフ",
                          systemImage: model.keepFormatting ? "doc.richtext.fill" : "doc.plaintext")
                        .font(.caption.weight(model.keepFormatting ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(model.keepFormatting ? Color.white : Color.secondary)
                        .background(
                            Capsule().fill(model.keepFormatting ? Color.accentColor : Color.secondary.opacity(0.15)))
                        .contentShape(Capsule())
                }
                .toggleStyle(.button)
                .buttonStyle(.plain)
                .help("オンにすると、HTML やリッチテキストを太字・リンク・見出しなどの書式付きで貼り付けて翻訳します。オフならテキストだけを貼ります。")
                .accessibilityHint("HTML を書式付きで貼り付けるかどうか")
                Spacer()
                Text("\(model.sourceText.count) 文字")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 原文側をたたんだときに出す 1 行。押すと元に戻す
    private var collapsedSourceBar: some View {
        Button {
            setReading(.both)
        } label: {
            HStack(spacing: 8) {
                Text(model.sourceText.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Label("原文", systemImage: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("原文と言語の選択を表示")
    }

    /// 訳文を指でスクロールし始めたら原文側をたたむ (縦に並べているときだけ)。
    /// 訳文が画面に収まっているときはたたまない。
    private func translationScrollBegan(contentHeight: CGFloat, viewportHeight: CGFloat) {
        guard contentHeight > viewportHeight + 1 else { return }
        setReading(.translation)
    }

    private func setReading(_ new: Reading) {
        guard reading != new else { return }
        withAnimation(.snappy) { reading = new }
    }

    // MARK: - 訳文

    private var targetPane: some View {
        VStack(spacing: 0) {
            if #available(macOS 15, iOS 18, *), let document = model.document {
                SyncedTranslationScroll(document: document, sync: sync, onUserScroll: translationScrollBegan)
            } else {
                ScrollView {
                    Group {
                        if let document = model.document {
                            TranslationDocumentView(document: document)
                        } else {
                            Text(placeholder)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .font(.system(size: 20))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 16)
                }
                .onUserScroll(translationScrollBegan)
            }
            if let error = model.errorMessage {
                HStack(spacing: 8) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    if model.document?.errorMessage != nil {
                        Button("再試行") { model.retranslate() }
                            .buttonStyle(.borderless)
                    }
                }
                .font(.caption)
                .padding(.horizontal, 16)
            } else if model.failedPieces > 0 && !model.isTranslating {
                Label("\(model.failedPieces) 箇所はうまく翻訳できなかったため原文のまま表示しています", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
            }
            HStack(spacing: 14) {
                if model.isTranslating {
                    ProgressView()
                        .controlSize(.small)
                }
                if let document = model.document {
                    RemainingChunksNote(document: document)
                }
                Spacer()
                if model.textEngine == .api {
                    APIUsageBadge(ledger: model.apiUsage)
                }
                Button {
                    model.copyTranslation()
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(model.translatedText.isEmpty)
                .help("訳文をコピー")
                .accessibilityLabel("訳文をコピー")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.secondary.opacity(0.08))
    }

    private var placeholder: String {
        if model.textEngine == .api { return "翻訳" }
        return switch model.engineState {
        case .loading: "モデルを読み込んでいます…"
        case .failed(let message): message
        default: "翻訳"
        }
    }
}

/// 翻訳元・翻訳先の言語選択と入れ替えボタン
struct LanguageBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 8) {
            Menu {
                Picker("翻訳元", selection: $model.sourceLanguage) {
                    Text("言語を検出").tag(String?.none)
                    Divider()
                    ForEach(Language.all) { language in
                        Text(language.name).tag(Optional(language.code))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(sourceLabel)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

            Button {
                model.swapLanguages()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
            }
            .buttonStyle(.borderless)
            .help("言語と内容を入れ替え")
            .accessibilityLabel("言語を入れ替え")

            Menu {
                Picker("翻訳先", selection: $model.targetLanguage) {
                    ForEach(Language.targets) { language in
                        Text(language.name).tag(language.code)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(Language.named(model.effectiveTarget)?.name ?? model.effectiveTarget)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

            if model.effectiveTarget == "ja" || model.effectiveTarget == "ja-easy" {
                Menu {
                    Picker("文体", selection: $model.formality) {
                        Text("自動").tag(Formality?.none)
                        ForEach(Formality.allCases, id: \.self) { formality in
                            Text(formality.displayName).tag(Optional(formality))
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "textformat")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("文体 (\(model.formality?.displayName ?? "自動"))")
                .accessibilityLabel("文体")
            }
        }
    }

    private var sourceLabel: String {
        if let code = model.sourceLanguage {
            return Language.named(code)?.name ?? code
        }
        if let detected = model.detectedSource, let language = Language.named(detected) {
            return "\(language.name) (検出)"
        }
        return "言語を検出"
    }
}

private extension View {
    func badgeStyle(_ color: Color) -> some View {
        self
            .font(.caption)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}

extension View {
    /// 指でスクロールし始めたときに、内容と表示領域の高さを渡して呼ぶ (iOS 18 / macOS 15 以降)
    @ViewBuilder
    func onUserScroll(_ action: @escaping (_ contentHeight: CGFloat, _ viewportHeight: CGFloat) -> Void) -> some View {
        if #available(macOS 15, iOS 18, *) {
            onScrollPhaseChange { _, phase, context in
                if phase == .interacting {
                    action(context.geometry.contentSize.height, context.geometry.containerSize.height)
                }
            }
        } else {
            self
        }
    }
}
