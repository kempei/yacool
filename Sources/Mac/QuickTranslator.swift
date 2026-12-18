#if os(macOS)
import AppKit
import Observation
import SwiftUI

/// クイック翻訳: ショートカットキーで前面のアプリの文章を読み取り、浮かぶパネルに訳文を出す。
/// 画面の範囲を囲んで、画像の中の文字を訳すこともできる。
@MainActor
@Observable
final class QuickTranslator {
    enum Phase: Equatable {
        case idle
        case reading
        case translating
        case done
        case failed(String)
        /// 画面収録の許可がそろった
        case ready
    }

    // 表示する内容
    private(set) var phase: Phase = .idle
    private(set) var screenText: ScreenText?
    private(set) var sourceText = ""
    /// 訳文 (区画に分けて訳す。API なら表示している部分だけ)
    private(set) var document: TranslationDocument?
    private(set) var languages: (source: String?, target: String)?
    /// 読み取るのに足りない許可
    enum Permission { case accessibility, screenRecording }
    private(set) var neededPermission: Permission?
    /// 画面の範囲を囲んで読み取っている (そうでなければ前面のアプリの文章)
    private(set) var isCapture = false
    /// このパネルで使っている翻訳方法 (ショートカットを押すたびに設定の既定に戻る)
    private(set) var engine: EngineKind = .local

    // 設定
    var isEnabled: Bool { didSet { save(); applyShortcut() } }
    var shortcut: HotKey.Shortcut { didSet { save(); applyShortcut() } }
    private(set) var registrationFailed = false
    var isCaptureEnabled: Bool { didSet { save(); applyShortcut() } }
    var captureShortcut: HotKey.Shortcut { didSet { save(); applyShortcut() } }
    private(set) var captureRegistrationFailed = false

    private let model: AppModel
    /// API の料金の目安
    var apiUsage: PlamoUsageLedger { model.apiUsage }
    private var hotKey: HotKey?
    private var captureHotKey: HotKey?
    @ObservationIgnored private let picker = ScreenRegionPicker()
    /// 画面を撮っている途中
    @ObservationIgnored private var isCapturing = false
    @ObservationIgnored private var preparedReader = false
    @ObservationIgnored private var permissionTask: Task<Void, Never>?
    private var panel: QuickTranslatePanel?
    @ObservationIgnored private let effects = QuickTranslateEffects()
    /// 位置を調べている途中で、閉じたり押し直したりしたときに見分ける番号
    @ObservationIgnored private var presentation = 0
    /// パネルを出している (消える途中は含まない)
    @ObservationIgnored private var isPresented = false
    /// パネルの中身が見え始めた (訳文はここから順に出す)
    private(set) var panelShown = false
    /// 読み取っているアプリ (見出しに出す)
    private(set) var appName: String?
    private(set) var appIcon: NSImage?
    /// ガラスと光に差す色
    private(set) var tint = QuickPanelTint.plain
    /// パネルを出す場所と大きさ
    private(set) var layout: QuickPanelLayout?
    /// 訳文の部分の高さ (中身に合わせて変わる)
    private(set) var cardHeight = QuickPanelLayout.initialHeight
    /// 中身を全部見せるのに要る高さ
    @ObservationIgnored private var contentHeight: CGFloat = 0
    /// マウスを上の端・下の端に寄せているときだけ出す、見出しと操作の行
    private(set) var showsHeader = false
    private(set) var showsFooter = false
    /// ガラスの台がせり上がっている (出ている間は true)
    private(set) var isRaised = false
    /// 閉じるボタンに吸い込まれている途中
    private(set) var isShrinking = false
    /// マウスがパネルの上にある (端にあるものの手がかりを出す)
    private(set) var pointerInside = false
    @ObservationIgnored private var hideHeader: Task<Void, Never>?
    @ObservationIgnored private var hideFooter: Task<Void, Never>?
    @ObservationIgnored private var mouseMonitors: [Any] = []
    /// 操作の行のメニューを開いている間は、マウスが離れても行をしまわない
    @ObservationIgnored private var menuOpen = false
    /// メニューを開いている (選択した文字の右クリックメニューも含む)
    @ObservationIgnored private var tracksMenu = false
    /// 外側をクリックして閉じたときに訳していた文章と、閉じた時刻
    @ObservationIgnored private var dismissed: (screen: ScreenText, pid: pid_t, at: ContinuousClock.Instant)?
    /// 読み取っているアプリ
    @ObservationIgnored private var readingPID: pid_t?
    /// パネルのウインドウを置いた場所。手で動かすとウインドウだけがここからずれる
    private(set) var canvas: CGRect = .zero
    /// 手で動かすか大きさを変えたら、閉じるまでその場所に置く
    @ObservationIgnored private var userPlaced = false
    /// 手で大きさを変えたら、閉じるまで中身に合わせて伸び縮みさせない
    @ObservationIgnored private var userSized = false
    /// つかんだときの、ウインドウの場所と訳文の部分の場所
    @ObservationIgnored private var dragStart: (window: CGPoint, text: CGRect)?
    @ObservationIgnored private var resizing = false
    private var task: Task<Void, Never>?
    private var generation = 0
    /// Yacool 以外で最後に前面にいたアプリ (パネルを操作中にもう一度押したときに読み直す相手)
    private var lastExternalApp: NSRunningApplication?

    init(model: AppModel) {
        self.model = model
        let defaults = UserDefaults.standard
        isEnabled = defaults.object(forKey: "quickTranslateEnabled") as? Bool ?? true
        let saved = defaults.string(forKey: "quickTranslateShortcut").flatMap(HotKey.Shortcut.init(rawValue:)) ?? .controlY
        shortcut = saved
        isCaptureEnabled = defaults.object(forKey: "captureTranslateEnabled") as? Bool ?? true
        captureShortcut = defaults.string(forKey: "captureTranslateShortcut").flatMap(HotKey.Shortcut.init(rawValue:))
            ?? (saved == .controlShiftY ? .controlOptionY : .controlShiftY)
        hotKey = HotKey { [weak self] in self?.trigger() }
        captureHotKey = HotKey { [weak self] in self?.capture() }
        applyShortcut()
        // 画面収録を許可すると macOS がアプリを開き直すので、起動したときに続きから始める
        if defaults.bool(forKey: Self.capturePermissionKey) { finishCapturePermission() }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    self?.lastExternalApp = app
                }
            }
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = front
        }
    }

    private func save() {
        UserDefaults.standard.set(isEnabled, forKey: "quickTranslateEnabled")
        UserDefaults.standard.set(shortcut.rawValue, forKey: "quickTranslateShortcut")
        UserDefaults.standard.set(isCaptureEnabled, forKey: "captureTranslateEnabled")
        UserDefaults.standard.set(captureShortcut.rawValue, forKey: "captureTranslateShortcut")
    }

    private func applyShortcut() {
        // 先に両方外す (互いのキーを入れ替えたときに、片方が登録できなくならないように)
        hotKey?.unregister()
        captureHotKey?.unregister()
        registrationFailed = !(hotKey?.register(isEnabled ? shortcut : nil) ?? false)
        captureRegistrationFailed = !(captureHotKey?.register(isCaptureEnabled ? captureShortcut : nil) ?? false)
        prepareReader()
    }

    /// 最初の読み取りで待たせないように、起動して落ち着いたころに文字認識を準備しておく
    private func prepareReader() {
        guard isCaptureEnabled, !preparedReader else { return }
        preparedReader = true
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(3))
            await ImageTextReader.prepare()
        }
    }

    // MARK: - 実行

    /// ショートカットが押されたとき
    func trigger() {
        let me = ProcessInfo.processInfo.processIdentifier
        var target = NSWorkspace.shared.frontmostApplication
        if target?.processIdentifier == me { target = lastExternalApp }
        picker.cancel()
        isCapture = false
        engine = model.defaultEngine(for: .quick)
        present(reading: target)
        guard let target else {
            phase = .failed("翻訳するアプリが見つかりませんでした。")
            return
        }
        read(from: target)
    }

    /// パネルの「読み直す」
    func reread() {
        if isCapture {
            capture()
            return
        }
        present(reading: lastExternalApp)
        guard let app = lastExternalApp else {
            phase = .failed("翻訳するアプリが見つかりませんでした。翻訳したいアプリを前面にしてから \(shortcut.displayName) を押してください。")
            return
        }
        read(from: app)
    }

    /// 画面の範囲を囲んでもらい、その中の文字を訳す。囲んでいる途中でもう一度押すとやめる
    func capture() {
        if picker.isActive {
            picker.cancel()
            return
        }
        guard !isCapturing else { return }
        guard ScreenCapture.isPermitted else {
            requestCapturePermission()
            failCapture(ScreenCapture.Failure.notPermitted)
            return
        }
        isCapturing = true
        Task {
            defer { isCapturing = false }
            do {
                let shots = try await ScreenCapture.captureScreens()
                picker.begin(shots) { [weak self] region in
                    if let region { self?.read(region) }
                }
            } catch {
                failCapture(error)
            }
        }
    }

    // MARK: - 画面収録の許可

    private static let capturePermissionKey = "capturePermissionRequested"

    /// 画面収録の許可を求める。
    /// macOS は、設定での許可のほかに「画面を直接取り込んでよいか」を、初めて撮るときにも確かめる。
    /// あとから不意に出ないように、許可されたらすぐ試しに 1 枚撮り、2 つの確認を続けて済ませてもらう
    func requestCapturePermission() {
        UserDefaults.standard.set(true, forKey: Self.capturePermissionKey)
        ScreenCapture.requestPermission()
        finishCapturePermission()
    }

    private func finishCapturePermission() {
        permissionTask?.cancel()
        permissionTask = Task { [weak self] in
            // 設定で許可されるのを待つ (開き直したあとなら、すぐに進む)
            let limit = ContinuousClock.now + .seconds(600)
            repeat {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, ContinuousClock.now < limit else { return }
            } while !ScreenCapture.isPermitted
            UserDefaults.standard.removeObject(forKey: Self.capturePermissionKey)
            guard (try? await ScreenCapture.captureScreens()) != nil, let self, !Task.isCancelled,
                  !self.picker.isActive, self.phase != .reading else { return }
            self.beginCapture(app: nil)
            self.screenText = nil
            self.sourceText = ""
            self.phase = .ready
            self.presentation += 1
            self.show(from: nil)
        }
    }

    /// 囲む前に失敗したことをパネルで知らせる
    private func failCapture(_ error: any Error) {
        beginCapture(app: nil)
        screenText = nil
        sourceText = ""
        if !ScreenCapture.isPermitted { neededPermission = .screenRecording }
        phase = .failed(error.localizedDescription)
        presentation += 1
        show(from: nil)
    }

    #if DEBUG
    /// 画面を撮るため、アプリを読み取らずに、渡した文章の訳文をパネルに出す
    func showDemo(_ text: String, at rect: CGRect) {
        beginCapture(app: nil)
        translate(ScreenText(text: text, source: .capture, appName: "見本"))
        presentation += 1
        show(from: rect)
    }
    #endif

    /// 前の翻訳を片付けて、囲んだ範囲の読み取りに切り替える
    private func beginCapture(app: NSRunningApplication?) {
        task?.cancel()
        generation += 1
        document?.close()
        document = nil
        isCapture = true
        neededPermission = nil
        engine = model.defaultEngine(for: .quick)
        appIcon = app?.icon
        appName = app?.localizedName
        tint = QuickPanelTint(icon: app?.icon)
    }

    private func read(_ region: ScreenRegionPicker.Region) {
        let app = ScreenCapture.app(at: CGPoint(x: region.rect.midX, y: region.rect.midY))
        beginCapture(app: app)
        phase = .reading
        screenText = nil
        sourceText = ""
        let current = generation
        let name = app?.localizedName ?? "画面"
        let image = region.image
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, any Error> in
                do { return .success(try await ImageTextReader.read(image)) } catch { return .failure(error) }
            }.value
            guard let self, self.generation == current, !Task.isCancelled else { return }
            self.effects.finishScan()
            switch result {
            case .success(let text) where !text.isEmpty:
                self.translate(ScreenText(text: text, source: .capture, appName: name))
            case .success:
                self.phase = .failed("囲んだ範囲に文字が見つかりませんでした。文字が入るように、少し広めに囲んでみてください。")
            case .failure(let error):
                self.phase = .failed(error.localizedDescription)
            }
        }
        presentation += 1
        let shown = presentation
        if isPresented, !userPlaced { panelShown = false }
        Task { await scanAndShow(region.rect, isSelection: true, presentation: shown) }
    }

    /// 翻訳方法を切り替えて、読み取った文章を訳し直す
    func switchEngine(_ kind: EngineKind) {
        engine = kind
        guard let screen = screenText else { return }
        task?.cancel()
        generation += 1
        translate(screen)
    }

    private func read(from app: NSRunningApplication) {
        task?.cancel()
        generation += 1
        let current = generation
        // 閉じてすぐに押し直したのかを見分ける (出したまま押したときは、いつも読み直す)
        let dismissed = dismissed
        self.dismissed = nil
        neededPermission = nil
        document?.close()
        document = nil

        guard ScreenTextReader.isTrusted else {
            ScreenTextReader.requestTrust()
            neededPermission = .accessibility
            screenText = nil
            phase = .failed(ScreenTextError.notTrusted.localizedDescription)
            effects.finishScan()
            return
        }

        phase = .reading
        appIcon = app.icon
        tint = QuickPanelTint(icon: app.icon)
        appName = app.localizedName
        screenText = nil
        sourceText = ""
        let pid = app.processIdentifier
        readingPID = pid
        let bundleID = app.bundleIdentifier
        let name = app.localizedName ?? "アプリ"
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ScreenTextReader.read(pid: pid, bundleID: bundleID, appName: name) }
            }.value
            guard let self, self.generation == current, !Task.isCancelled else { return }
            self.effects.finishScan()
            switch result {
            case .failure(let error):
                self.screenText = nil
                self.sourceText = ""
                if case ScreenTextError.notTrusted = error { self.neededPermission = .accessibility }
                self.phase = .failed(error.localizedDescription)
            case .success(let screen):
                if let dismissed, dismissed.pid == pid,
                   Self.restores(dismissed.screen, insteadOf: screen, after: ContinuousClock.now - dismissed.at) {
                    self.translate(dismissed.screen)
                } else {
                    self.translate(screen)
                }
            }
        }
    }

    /// 外側をクリックして閉じると、相手のアプリの選択も外れることがある。
    /// すぐに押し直したら、ページ全体ではなく、さっき選んでいた文章をもう一度見せる
    static func restores(_ closed: ScreenText, insteadOf screen: ScreenText, after elapsed: Duration) -> Bool {
        closed.source == .selection && screen.source != .selection
            && closed.windowTitle == screen.windowTitle && elapsed < .seconds(10)
    }

    private func translate(_ screen: ScreenText) {
        document?.close()
        document = nil
        screenText = screen
        let text = screen.text
        sourceText = text
        guard TextSanitizer.hasTranslatableText(text) else {
            phase = .failed("翻訳できる文章が見つかりませんでした。")
            return
        }
        do {
            let translator = try model.engine(engine)
            let next = model.makeDocument(text: text, engine: translator, kind: engine, source: nil)
            languages = (next.request.source, next.request.target)
            document = next
            phase = .done
            next.start()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: - 操作

    var translatedText: String { document?.translatedText ?? "" }

    func copyTranslation() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(translatedText, forType: .string)
    }

    /// 原文を本体のウインドウに入れて開く
    func openInMainWindow() {
        model.setSource(nil, text: sourceText)
        NSApp.activate()
        if let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            // ウインドウを閉じていたら、アプリを開き直して新しいウインドウを出してもらう
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// システム設定の、許可の画面を開く
    func openSettings(for permission: Permission) {
        let pane = switch permission {
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
            NSWorkspace.shared.open(url)
        }
    }

    /// - intoButton: 閉じるボタンに吸い込まれるように消す (ボタンで閉じたとき)
    func closePanel(intoButton: Bool = false) {
        task?.cancel()
        generation += 1
        presentation += 1
        effects.finishScan()
        stopTrackingMouse()
        guard isPresented else {
            document?.close()
            return
        }
        isPresented = false
        userPlaced = false
        userSized = false
        dragStart = nil
        resizing = false
        let shrinks = intoButton && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = shrinks ? 0.26 : 0.18
        withAnimation(.easeIn(duration: duration)) {
            if shrinks { isShrinking = true } else { isRaised = false }
        }
        let current = presentation
        Task {
            try? await Task.sleep(for: .seconds(duration + 0.01))
            // 消える途中でまた出したら、片付けは新しいほうに任せる
            guard presentation == current else { return }
            panel?.orderOut(nil)
            // 消えていく間に訳文が原文に戻って見えないように、翻訳は消えてから止める
            document?.close()
            isRaised = false
            isShrinking = false
            hideRows()
        }
    }

    // MARK: - パネル

    /// 読み取る場所を調べて光らせ、そこからパネルを出す。読み取りと翻訳はこれを待たずに進める
    private func present(reading app: NSRunningApplication?) {
        presentation += 1
        let current = presentation
        // 出したまま押し直したときは、新しい場所へ移ってから次の訳文を見せる
        if isPresented, !userPlaced { panelShown = false }
        guard let app, ScreenTextReader.isTrusted else {
            show(from: nil)
            return
        }
        let pid = app.processIdentifier
        Task { [weak self] in
            async let window = Task.detached(priority: .userInitiated) { ScreenTextReader.windowFrame(pid: pid) }.value
            let selection = await Self.selectionFrame(pid: pid, within: .milliseconds(200))
            let frame = await window
            guard let self, self.presentation == current else { return }
            let height = NSScreen.screens.first?.frame.height ?? 0
            let target = selection.map { $0.insetBy(dx: -6, dy: -4) } ?? frame
            let rect = target.map { QuickTranslateEffects.flip($0, primaryHeight: height) }
            await self.scanAndShow(rect, isSelection: selection != nil, presentation: current)
        }
    }

    /// rect (画面の座標) を光でなぞってから、そのそばにパネルを出す
    private func scanAndShow(_ rect: CGRect?, isSelection: Bool, presentation current: Int) async {
        let started = ContinuousClock.now
        if let rect {
            effects.startScan(rect, tint: tint)
            // もう読み終えていても、1 回はなぞる
            if phase != .reading { effects.finishScan() }
        }
        // 光を先に見せながら、文章の長さがわかるのを少しだけ待つ (大きさと位置を決めるため)
        repeat {
            try? await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now - started < .milliseconds(phase == .reading ? 350 : 120)
        guard presentation == current else { return }
        show(from: rect, isSelection: isSelection)
    }

    /// 選択範囲の位置。相手のアプリの返事が遅ければ待たずに nil にする
    private static func selectionFrame(pid: pid_t, within limit: Duration) async -> CGRect? {
        let (stream, continuation) = AsyncStream.makeStream(of: CGRect?.self)
        Task.detached(priority: .userInitiated) {
            continuation.yield(ScreenTextReader.selectionFrame(pid: pid))
            continuation.finish()
        }
        Task.detached {
            try? await Task.sleep(for: limit)
            continuation.yield(nil)
            continuation.finish()
        }
        for await frame in stream { return frame }
        return nil
    }

    private func show(from rect: CGRect?, isSelection: Bool = false) {
        let panel = makePanel()
        if isPresented, userPlaced {
            panel.orderFrontRegardless()
            return
        }
        let center = rect.map { CGPoint(x: $0.midX, y: $0.midY) }
        let screen = center.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } } ?? NSScreen.main
        // まだ読み終えていなければ、長いページとみなして広めにする
        let size = phase == .reading ? CGSize(width: 600, height: 480) : QuickPanelLayout.estimate(text: sourceText)
        let layout = QuickPanelLayout.place(
            target: rect, isSelection: isSelection, size: size, visible: screen?.visibleFrame ?? .zero)

        // 出したまま押し直したら、いまの場所で沈めてから新しい場所に出す
        let wasPresented = isPresented
        isPresented = true
        panelShown = false
        stopTrackingMouse()
        let current = presentation
        Task {
            if wasPresented {
                withAnimation(.easeIn(duration: 0.12)) { isRaised = false }
                try? await Task.sleep(for: .seconds(0.13))
                guard presentation == current else { return }
            }
            hideRows()
            isShrinking = false
            isRaised = false
            self.layout = layout
            cardHeight = layout.frame(height: min(size.height, QuickPanelLayout.initialHeight)).height
            canvas = layout.windowFrame.integral
            panel.setFrame(canvas, display: true)
            panel.orderFrontRegardless()
            // 沈んだ状態を 1 度描いてから、せり上げる
            try? await Task.sleep(for: .milliseconds(20))
            guard presentation == current else { return }
            withAnimation(.spring(duration: 0.45, bounce: 0.24)) { isRaised = true }
            try? await Task.sleep(for: .seconds(0.16))
            // 出てくる途中で閉じたり、別の場所へ移ったりしていなければ
            guard presentation == current else { return }
            panelShown = true
            fitCard()
            trackMouse()
        }
    }

    /// 中身の高さに合わせてガラスを伸び縮みさせる。訳している間は伸ばすだけにして、ちらつかせない
    func fitCard(contentHeight: CGFloat) {
        self.contentHeight = contentHeight
        fitCard()
    }

    func fitCard() {
        guard let layout, panelShown, !userSized else { return }
        var height = layout.frame(height: contentHeight).height
        if phase == .reading || document?.isTranslating == true { height = max(height, cardHeight) }
        guard abs(height - cardHeight) > 0.5 else { return }
        withAnimation(.spring(duration: 0.4, bounce: 0.12)) { cardHeight = height }
    }

    // MARK: - マウス

    /// 訳文の部分の、いまの場所 (画面の座標)
    private var textFrame: CGRect {
        guard let panel, let layout else { return .zero }
        return layout.frame(height: cardHeight)
            .offsetBy(dx: panel.frame.minX - canvas.minX, dy: panel.frame.minY - canvas.minY)
    }

    // MARK: - つかんで動かす・大きさを変える

    private func beginDrag() {
        guard let panel else { return }
        dragStart = (panel.frame.origin, textFrame)
        userPlaced = true
        // つかんでいる間は、広がった行をしまわない
        hideHeader?.cancel()
        hideFooter?.cancel()
        hideHeader = nil
        hideFooter = nil
    }

    func beginMove() { beginDrag() }

    func move(by delta: CGSize) {
        guard let panel, let dragStart else { return }
        panel.setFrameOrigin(CGPoint(x: dragStart.window.x + delta.width, y: dragStart.window.y + delta.height))
    }

    /// 伸び縮みの間はウインドウを画面いっぱいに広げておき、中のガラスだけを変える
    /// (ウインドウの大きさを変え続けると、動かないはずの辺が震えるため)
    func beginResize() {
        beginDrag()
        guard let panel, let dragStart, let layout else { return }
        userSized = true
        resizing = true
        cardHeight = dragStart.text.height
        let screen = panel.screen?.frame ?? panel.frame
        place(QuickPanelLayout(text: dragStart.text, growsUp: layout.growsUp),
              in: panel.frame.union(screen.insetBy(dx: -QuickPanelLayout.margin, dy: -QuickPanelLayout.margin)))
    }

    func resize(_ corner: QuickPanelLayout.Corner, by delta: CGSize) {
        guard let panel, let dragStart, let layout, resizing else { return }
        var limits = (panel.screen?.visibleFrame ?? canvas).insetBy(dx: 8, dy: 8)
        limits.origin.y += QuickPanelLayout.footerHeight
        limits.size.height -= QuickPanelLayout.footerHeight + QuickPanelLayout.headerHeight
        let text = QuickPanelLayout.resize(dragStart.text, corner: corner, by: delta, limits: limits)
        self.layout = QuickPanelLayout(text: text, growsUp: layout.growsUp)
        cardHeight = text.height
    }

    func endDrag() {
        guard dragStart != nil else { return }
        dragStart = nil
        if resizing, let layout { place(layout, in: layout.windowFrame) }
        resizing = false
        mouseMoved()
    }

    private func place(_ layout: QuickPanelLayout, in frame: CGRect) {
        self.layout = layout
        // ウインドウの座標は整数に丸められるので、先にそろえておく (ずれると文字が揺れる)
        canvas = frame.integral
        panel?.setFrame(canvas, display: true)
    }

    /// パネルの外をクリックしたら閉じる (クリックはそのまま相手のアプリに届く)
    private func clickedOutside() {
        guard isPresented, panelShown, dragStart == nil, !tracksMenu, !picker.isActive,
              // 許可の案内は、システム設定を操作している間も見えるように残す
              neededPermission == nil,
              QuickPanelLayout.edge(at: NSEvent.mouseLocation, text: textFrame, header: showsHeader, footer: showsFooter) == nil
        else { return }
        if !isCapture, let screenText, let readingPID { dismissed = (screenText, readingPID, .now) }
        closePanel()
    }

    /// パネルの外 (透明な余白) ではクリックを後ろのアプリに通し、端に寄ったら行を広げる
    private func trackMouse() {
        stopTrackingMouse()
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp, .scrollWheel]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseMoved() }
        }) { mouseMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseMoved() }
            return event
        }) { mouseMonitors.append(monitor) }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }) { mouseMonitors.append(monitor) }
        // Yacool のほかのウインドウをクリックしたとき
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel { self.clickedOutside() }
            }
            return event
        }) { mouseMonitors.append(monitor) }
        // VoiceOver ではマウスを寄せられないので、はじめから全部出す
        if NSWorkspace.shared.isVoiceOverEnabled {
            showsHeader = true
            showsFooter = true
        }
        mouseMoved()
    }

    private func stopTrackingMouse() {
        mouseMonitors.forEach(NSEvent.removeMonitor)
        mouseMonitors = []
        hideHeader?.cancel()
        hideFooter?.cancel()
        hideHeader = nil
        hideFooter = nil
        panel?.ignoresMouseEvents = true
    }

    private func hideRows() {
        showsHeader = false
        showsFooter = false
        pointerInside = false
    }

    private func mouseMoved() {
        guard let panel, isPresented, panelShown, dragStart == nil, NSEvent.pressedMouseButtons == 0 else { return }
        let edge = QuickPanelLayout.edge(at: NSEvent.mouseLocation, text: textFrame, header: showsHeader, footer: showsFooter)
        panel.ignoresMouseEvents = edge == nil
        if pointerInside != (edge != nil) {
            withAnimation(.easeOut(duration: 0.2)) { pointerInside = edge != nil }
        }
        guard !NSWorkspace.shared.isVoiceOverEnabled else { return }
        reveal(edge == .header, \.showsHeader, hide: \.hideHeader)
        reveal(edge == .footer || menuOpen, \.showsFooter, hide: \.hideFooter)
    }

    /// 寄せたらすぐ出し、離れたら少し待ってからしまう
    private func reveal(
        _ wanted: Bool, _ shown: ReferenceWritableKeyPath<QuickTranslator, Bool>,
        hide: ReferenceWritableKeyPath<QuickTranslator, Task<Void, Never>?>
    ) {
        if wanted {
            self[keyPath: hide]?.cancel()
            self[keyPath: hide] = nil
            guard !self[keyPath: shown] else { return }
            withAnimation(.spring(duration: 0.38, bounce: 0.2)) { self[keyPath: shown] = true }
        } else if self[keyPath: shown], self[keyPath: hide] == nil {
            self[keyPath: hide] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard let self, !Task.isCancelled else { return }
                self[keyPath: hide] = nil
                withAnimation(.spring(duration: 0.32, bounce: 0)) { self[keyPath: shown] = false }
            }
        }
    }

    private func makePanel() -> QuickTranslatePanel {
        if let panel { return panel }
        let panel = QuickTranslatePanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Yacool クイック翻訳"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // 影はガラスの形に合わせて自分で描く
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.onCancel = { [weak self] in self?.closePanel() }
        let hosting = NSHostingView(rootView: QuickTranslateView().environment(self))
        hosting.sizingOptions = []
        panel.contentView = hosting
        observe(NSMenu.didBeginTrackingNotification) { quick in
            quick.menuOpen = quick.showsFooter
            quick.tracksMenu = true
        }
        observe(NSMenu.didEndTrackingNotification) { quick in
            quick.menuOpen = false
            quick.tracksMenu = false
            quick.mouseMoved()
        }
        self.panel = panel
        return panel
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (QuickTranslator) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }
}

/// Esc で閉じられる、ほかのアプリを前面にしたまま浮かぶパネル
final class QuickTranslatePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func close() { onCancel?() }
}
#endif
