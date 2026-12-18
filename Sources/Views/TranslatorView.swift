import SwiftUI

/// 原文と訳文を左右 (狭い画面では上下) に並べる翻訳画面
struct TranslatorView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var copied = false
    /// 左右に並べているときの原文と訳文の同期スクロール
    @State private var sync = ScrollSync()
    /// 縦に並べているとき、どちらを読んでいるか。訳文をスクロールし始めたら原文側をたたんで訳文を広げ、
    /// 原文をスクロールし始めたら原文側を少し広げる
    @State private var reading = Reading.both
    /// 翻訳が終わった回数 (iPhone で軽く振動させるため)
    @State private var finishedCount = 0
    /// 言語の行と「原文」バーをガラスで形を変えながら入れ替えるため
    @Namespace private var glassSpace
    /// PLaMo API に切り替える前の同意
    @State private var consentRequest: APIConsentRequest?
    @AppStorage(GlassStyle.defaultsKey) private var glassStyle = GlassStyle.color
    @Environment(\.colorScheme) private var colorScheme
    #if os(macOS)
    /// 幅に余裕があれば「ファイルを翻訳」を文字でも出す
    @State private var roomy = true
    #endif

    enum Reading { case both, source, translation }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 640
            let _ = sync.enabled = wide
            let collapsed = !wide && reading == .translation
            VStack(spacing: 0) {
                #if os(iOS)
                if !collapsed {
                    header
                    if !floatingBars { Divider() }
                }
                #endif
                #if os(iOS)
                topBar(collapsed: collapsed)
                if !floatingBars { Divider() }
                #endif
                if wide {
                    // 行をそろえてスクロールするので、上下の余白は左右で同じにする
                    HStack(spacing: 0) {
                        sourcePane
                        targetPane
                            .padding(.trailing, 14)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 14)
                } else {
                    // 訳文の読んでいる位置を保つため、たたんでも訳文は同じビューのまま
                    GeometryReader { panes in
                        VStack(spacing: 0) {
                            if !collapsed {
                                sourcePane
                                    .frame(height: panes.size.height * (reading == .source ? 0.68 : 0.5))
                            }
                            targetPane
                                .padding(.horizontal, 10)
                                .padding(.top, collapsed ? 2 : 6)
                                .padding(.bottom, 6)
                        }
                    }
                }
            }
        }
        .background { TranslatorCanvas().ignoresSafeArea() }
        .apiConsentSheet($consentRequest) { model.setAPIConsent(true) }
        .onAppear {
            // 前回 API を使っていて、まだ同意していないとき (同意画面を入れる前の版から更新した場合)
            if model.textEngine == .api, !model.apiConsentGiven {
                consentRequest = APIConsentRequest(run: {}, cancel: { model.textEngine = .local })
            }
        }
        .onChange(of: model.sourceText.isEmpty) { _, empty in
            if empty { setReading(.both) }
        }
        .onChange(of: model.isTranslating) { was, now in
            if was, !now, model.errorMessage == nil, !model.translatedText.isEmpty { finishedCount += 1 }
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
        .sensoryFeedback(.impact(weight: .light), trigger: finishedCount)
        #endif
        #if os(macOS)
        .navigationTitle("Yacool")
        .quietToolbar()
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.width >= 900, initial: true) { _, new in roomy = new }
            }
        }
        .toolbar { macToolbar }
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

    #if os(iOS)
    private var header: some View {
        HStack(spacing: 10) {
            Text("Yacool")
                .font(.title3.bold())
                .lineLimit(1)
                .fixedSize()
            engineBadge
                .layoutPriority(-1)
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel("設定")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
    #endif

    #if os(macOS)
    /// Mac ではヘッダーの代わりにウインドウのツールバーに置く (macOS 26 ではガラスで浮く)
    @ToolbarContentBuilder
    private var macToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            engineBadge
        }
        ToolbarItem(placement: .principal) {
            LanguageBar(glass: floatingBars, compact: true)
                .padding(.horizontal, floatingBars ? 6 : 0)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                if let url = FileTranslation.chooseFile() { model.translateFile(url) }
            } label: {
                if roomy {
                    Label("ファイルを翻訳", systemImage: "doc.text").labelStyle(.titleAndIcon)
                } else {
                    Label("ファイルを翻訳", systemImage: "doc.text").labelStyle(.iconOnly)
                }
            }
            .help("PDF・Word・PowerPoint のファイルを訳して「名前_ja」のように保存する (⌘O)。ウインドウにドロップしても訳せます")
            SettingsLink {
                Label("設定", systemImage: "gearshape")
            }
            .help("設定")
        }
    }
    #endif

    /// 今の翻訳方法。押すと切り替えられる
    private var engineBadge: some View {
        @Bindable var model = model
        let menu = Menu {
            Picker("翻訳方法", selection: Binding(
                get: { model.textEngine },
                set: { kind in
                    if kind == .api, !model.apiConsentGiven {
                        consentRequest = APIConsentRequest(run: { model.textEngine = .api })
                    } else {
                        model.textEngine = kind
                    }
                })
            ) {
                ForEach(EngineKind.allCases) { kind in
                    Label(engineTitle(kind), systemImage: kind.systemImage).tag(kind)
                }
            }
            .pickerStyle(.inline)
        } label: {
            engineLabel
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("翻訳方法を切り替える")
        return Group {
            if #available(iOS 26, macOS 26, *) {
                // API のときは色付きのガラス、端末内のモデルのときは透明なガラス
                if let tint = engineTint {
                    menu.buttonStyle(.glassProminent).tint(tint)
                } else {
                    menu.buttonStyle(.glass)
                }
            } else {
                menu.buttonStyle(.plain)
            }
        }
    }

    /// ガラスに付ける色。端末内のモデルが使える状態なら色を付けない
    private var engineTint: Color? {
        if model.textEngine == .api { return model.hasAPIKey ? .blue : .red }
        return switch model.engineState {
        case .loading: .orange
        case .failed: .red
        case .ready, .idle: nil
        }
    }

    private func engineTitle(_ kind: EngineKind) -> String {
        switch kind {
        case .local: "端末内: \(model.localModelName ?? "モデル")"
        case .api: model.hasAPIKey ? "PLaMo API" : "PLaMo API (キー未設定)"
        }
    }

    private var engineInfo: (title: String, icon: String, color: Color) {
        let name = model.localModelName ?? ""
        if model.textEngine == .api { return ("PLaMo API", "cloud", model.hasAPIKey ? .blue : .red) }
        return switch model.engineState {
        case .loading: ("\(name) を読み込み中", "hourglass", .orange)
        case .ready: (name, "lock.shield", .green)
        case .failed: ("読み込み失敗", "exclamationmark.triangle", .red)
        case .idle: ("端末内のモデル", "lock.shield", .secondary)
        }
    }

    @ViewBuilder
    private var engineLabel: some View {
        let info = engineInfo
        let loading = if model.textEngine == .local, case .loading = model.engineState { true } else { false }
        let label = Label(info.title, systemImage: info.icon)
            .symbolEffect(.pulse, options: .repeating, isActive: loading)
        if #available(iOS 26, macOS 26, *) {
            label
                .font(.caption.weight(.medium))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(engineTint == nil ? info.color : .white)
        } else {
            label.badgeStyle(info.color)
        }
    }

    // MARK: - 言語の行 / 「原文」バー

    @ViewBuilder
    private func topBar(collapsed: Bool) -> some View {
        if #available(iOS 26, macOS 26, *) {
            // 言語の行と「原文」バーを同じガラスの形として扱い、入れ替わるときに形を変える
            GlassEffectContainer {
                Group {
                    if collapsed {
                        collapsedSourceBar
                            .glassEffect(glassStyle.bar(dark: colorScheme == .dark).interactive(), in: .capsule)
                            .glassEffectID("topBar", in: glassSpace)
                    } else {
                        LanguageBar(glass: true)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .glassEffect(glassStyle.bar(dark: colorScheme == .dark), in: .capsule)
                            .glassEffectID("topBar", in: glassSpace)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else if collapsed {
            collapsedSourceBar
        } else {
            LanguageBar(glass: false)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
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

    // MARK: - 下のボタンの列

    /// 26 以降は文章の上に浮かせたガラスのカプセル、それより前は文章の下の 1 行
    private var floatingBars: Bool {
        if #available(iOS 26, macOS 26, *) { true } else { false }
    }

    /// 浮かせたボタンの列の分、文章を下まで送れるようにする余白
    private var barInset: CGFloat { floatingBars ? 64 : 0 }

    /// 原文・訳文の欄に下のボタンの列を付ける
    @ViewBuilder
    private func pane<Content: View, Leading: View, Trailing: View>(
        showLeading: Bool = true,
        /// いつでも見せておくか。そうでなければ、Mac では下の端にマウスを寄せたときだけ出す
        pinned: Bool = false,
        @ViewBuilder content: () -> Content,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        if #available(iOS 26, macOS 26, *) {
            EdgeRevealed(pinned: pinned) {
                content()
            } bar: {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 8) {
                        if showLeading {
                            HStack(spacing: 16) { leading() }
                                .barCapsule()
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 14) { trailing() }
                            .barCapsule()
                    }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        } else {
            VStack(spacing: 0) {
                content()
                HStack(spacing: 14) {
                    leading()
                    Spacer()
                    trailing()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
    }

    // MARK: - 原文

    private var sourcePane: some View {
        @Bindable var model = model
        return pane(pinned: model.sourceText.isEmpty) {
            ZStack(alignment: .topLeading) {
                SourceTextView(sync: sync, onUserScroll: { setReading(.source) }, bottomInset: barInset)
                if model.sourceText.isEmpty {
                    Text("翻訳するテキストを入力")
                        .font(.system(size: 20))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
        } leading: {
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
                    .contentTransition(.symbolEffect(.replace))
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
        } trailing: {
            Text("\(model.sourceText.count) 文字")
                .font(.caption)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 訳文

    private var targetPane: some View {
        VStack(spacing: 0) {
            pane(showLeading: showsRemainingNote, pinned: showsRemainingNote || model.textEngine == .api || copied) {
                Group {
                    if #available(macOS 15, iOS 18, *), let document = model.document {
                        SyncedTranslationScroll(document: document, sync: sync, bottomInset: barInset,
                                                onUserScroll: translationScrollBegan)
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
                            .padding(.bottom, barInset)
                        }
                        .softBottomEdge()
                        .onUserScroll(translationScrollBegan)
                    }
                }
                .meltingEdges()
                .safeAreaInset(edge: .top, spacing: 0) { messages }
            } leading: {
                if let document = model.document {
                    RemainingChunksNote(document: document)
                }
            } trailing: {
                if model.isTranslating {
                    // 翻訳中はアイコンを脈打たせる
                    Image(systemName: "translate")
                        .symbolEffect(.pulse, options: .repeating)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("翻訳中")
                        .transition(.opacity)
                }
                if model.textEngine == .api {
                    APIUsageBadge(ledger: model.apiUsage, compact: floatingBars)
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
                        .contentTransition(.symbolEffect(.replace))
                }
                .disabled(model.translatedText.isEmpty)
                .help("訳文をコピー")
                .accessibilityLabel("訳文をコピー")
            }
            .animation(.snappy, value: model.isTranslating)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TranslationSlab(active: model.isTranslating) }
    }

    /// API で表示していない部分を残しているときの案内を出すか (RemainingChunksNote と同じ条件)
    private var showsRemainingNote: Bool {
        guard let document = model.document else { return false }
        return document.lazy && !document.isComplete && !document.isTranslating && document.errorMessage == nil
    }

    /// エラーや、原文のまま残した箇所の案内
    @ViewBuilder
    private var messages: some View {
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
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if model.failedPieces > 0 && !model.isTranslating {
            Label("\(model.failedPieces) 箇所はうまく翻訳できなかったため原文のまま表示しています", systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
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
    /// ガラスのカプセルの中に置くとき。ボタンの枠を付けない
    var glass = false
    /// ツールバーに置くとき。幅を言葉の長さに合わせる
    var compact = false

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
                    .frame(minWidth: compact ? 64 : nil, maxWidth: compact ? nil : .infinity)
            }
            .menuStyle(.button)
            .menuButtonStyle(glass: glass)
            .frame(maxWidth: compact ? nil : .infinity)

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
                    .frame(minWidth: compact ? 64 : nil, maxWidth: compact ? nil : .infinity)
            }
            .menuStyle(.button)
            .menuButtonStyle(glass: glass)
            .frame(maxWidth: compact ? nil : .infinity)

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

/// 文章と、その上に浮かせる操作の行。Mac では、ふだんは文章だけを見せ、下の端にマウスを寄せると操作が現れる
private struct EdgeRevealed<Content: View, Bar: View>: View {
    let pinned: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let bar: Bar
    #if os(macOS)
    @State private var near = false
    @State private var hiding: Task<Void, Never>?
    /// 下の端から、この高さまで寄せたら出す
    private static var reach: CGFloat { 96 }
    #endif

    var body: some View {
        #if os(macOS)
        // VoiceOver ではマウスを寄せられないので、いつも出しておく
        let shown = pinned || near || NSWorkspace.shared.isVoiceOverEnabled
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                content
                bar
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 10)
                    .allowsHitTesting(shown)
            }
            .animation(.smooth(duration: 0.25), value: shown)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): reveal(point.y > proxy.size.height - Self.reach)
                case .ended: reveal(false)
                }
            }
        }
        #else
        ZStack(alignment: .bottom) {
            content
            bar
        }
        #endif
    }

    #if os(macOS)
    /// 離れても少しの間は残す (通り過ぎるたびに出入りしないように)
    private func reveal(_ now: Bool) {
        if now {
            hiding?.cancel()
            hiding = nil
            if !near { near = true }
        } else if near, hiding == nil {
            hiding = Task {
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled else { return }
                near = false
                hiding = nil
            }
        }
    }
    #endif
}

@available(iOS 26, macOS 26, *)
private extension GlassStyle {
    /// 言語の行のガラス。(下のボタンの列は文章の上に重なるので、透明にすると読めない。いつも曇らせておく)
    func bar(dark: Bool) -> Glass {
        self == .clear ? .clear.tint(dark ? .black.opacity(0.4) : .white.opacity(0.4)) : .regular
    }
}

private extension View {
    #if os(macOS)
    /// ツールバーを原文の地の色になじませ、題名は隠す (アプリの名前は Dock とメニューバーに出ている)
    @ViewBuilder
    func quietToolbar() -> some View {
        if #available(macOS 15, *) {
            toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            self
        }
    }
    #endif

    @ViewBuilder
    func menuButtonStyle(glass: Bool) -> some View {
        if glass {
            self.buttonStyle(.borderless)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    /// 文章の上に浮かせるボタンの列のガラスのカプセル
    @available(iOS 26, macOS 26, *)
    func barCapsule() -> some View {
        self
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular.interactive(), in: .capsule)
    }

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
    /// 26 以降は、スクロールする文章の下の端をやわらかくぼかす (上に浮かせたボタンの列を読みやすくする)
    @ViewBuilder
    func softBottomEdge() -> some View {
        if #available(iOS 26, macOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            self
        }
    }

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
