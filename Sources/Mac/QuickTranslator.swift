#if os(macOS)
import AppKit
import Observation
import SwiftUI

/// クイック翻訳: ショートカットキーで前面のアプリの文章を読み取り、浮かぶパネルに訳文を出す。
@MainActor
@Observable
final class QuickTranslator {
    enum Phase: Equatable {
        case idle
        case reading
        case translating
        case done
        case failed(String)
    }

    // 表示する内容
    private(set) var phase: Phase = .idle
    private(set) var screenText: ScreenText?
    private(set) var sourceText = ""
    private(set) var translatedText = ""
    private(set) var truncated = false
    private(set) var failedPieces = 0
    private(set) var languages: (source: String?, target: String)?
    private(set) var needsPermission = false

    // 設定
    var isEnabled: Bool { didSet { save(); applyShortcut() } }
    var shortcut: HotKey.Shortcut { didSet { save(); applyShortcut() } }
    private(set) var registrationFailed = false

    private let model: AppModel
    private var hotKey: HotKey?
    private var panel: QuickTranslatePanel?
    private var task: Task<Void, Never>?
    private var generation = 0
    /// Yaku 以外で最後に前面にいたアプリ (パネルを操作中にもう一度押したときに読み直す相手)
    private var lastExternalApp: NSRunningApplication?

    init(model: AppModel) {
        self.model = model
        let defaults = UserDefaults.standard
        isEnabled = defaults.object(forKey: "quickTranslateEnabled") as? Bool ?? true
        shortcut = defaults.string(forKey: "quickTranslateShortcut").flatMap(HotKey.Shortcut.init(rawValue:)) ?? .controlY
        hotKey = HotKey { [weak self] in self?.trigger() }
        applyShortcut()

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
    }

    private func applyShortcut() {
        registrationFailed = !(hotKey?.register(isEnabled ? shortcut : nil) ?? false)
    }

    // MARK: - 実行

    /// ショートカットが押されたとき
    func trigger() {
        let me = ProcessInfo.processInfo.processIdentifier
        var target = NSWorkspace.shared.frontmostApplication
        if target?.processIdentifier == me { target = lastExternalApp }
        showPanel()
        guard let target else {
            phase = .failed("翻訳するアプリが見つかりませんでした。")
            return
        }
        read(from: target)
    }

    /// パネルの「読み直す」
    func reread() {
        showPanel()
        guard let app = lastExternalApp else {
            phase = .failed("翻訳するアプリが見つかりませんでした。翻訳したいアプリを前面にしてから \(shortcut.displayName) を押してください。")
            return
        }
        read(from: app)
    }

    private func read(from app: NSRunningApplication) {
        task?.cancel()
        generation += 1
        let current = generation
        needsPermission = false
        failedPieces = 0
        translatedText = ""

        guard ScreenTextReader.isTrusted else {
            ScreenTextReader.requestTrust()
            needsPermission = true
            screenText = nil
            phase = .failed(ScreenTextError.notTrusted.localizedDescription)
            return
        }

        phase = .reading
        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier
        let name = app.localizedName ?? "アプリ"
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ScreenTextReader.read(pid: pid, bundleID: bundleID, appName: name) }
            }.value
            guard let self, self.generation == current, !Task.isCancelled else { return }
            switch result {
            case .failure(let error):
                self.screenText = nil
                self.sourceText = ""
                self.needsPermission = (error as? ScreenTextError).map { if case .notTrusted = $0 { true } else { false } } ?? false
                self.phase = .failed(error.localizedDescription)
            case .success(let screen):
                await self.translate(screen, generation: current)
            }
        }
    }

    private func translate(_ screen: ScreenText, generation current: Int) async {
        screenText = screen
        let (text, cut) = Self.limit(screen.text, to: AppModel.maxCharacters)
        sourceText = text
        truncated = cut
        guard TextSanitizer.hasTranslatableText(text) else {
            phase = .failed("翻訳できる文章が見つかりませんでした。")
            return
        }
        let preview = model.makeRequest(text: text, source: nil).request
        languages = (preview.source, preview.target)
        phase = .translating
        do {
            let (outcome, _) = try await model.translateDetached(text) { [weak self] partial in
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    self.translatedText = partial
                }
            }
            guard generation == current else { return }
            translatedText = outcome.text
            failedPieces = outcome.failedPieces
            phase = .done
        } catch is CancellationError {
            return
        } catch {
            guard generation == current else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    /// 長い文章は段落の切れ目で上限までに切る
    static func limit(_ text: String, to maxCharacters: Int) -> (String, Bool) {
        guard text.count > maxCharacters else { return (text, false) }
        let head = String(text.prefix(maxCharacters))
        if let cut = head.range(of: "\n", options: .backwards), head.distance(from: head.startIndex, to: cut.lowerBound) > maxCharacters / 2 {
            return (String(head[..<cut.lowerBound]), true)
        }
        return (head, true)
    }

    // MARK: - 操作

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

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func closePanel() {
        task?.cancel()
        generation += 1
        panel?.orderOut(nil)
    }

    // MARK: - パネル

    private func showPanel() {
        if panel == nil {
            let panel = QuickTranslatePanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
                backing: .buffered, defer: false)
            panel.title = "Yaku クイック翻訳"
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.minSize = NSSize(width: 320, height: 200)
            panel.onCancel = { [weak self] in self?.closePanel() }
            panel.contentView = NSHostingView(rootView: QuickTranslateView().environment(self))
            if !panel.setFrameUsingName("QuickTranslatePanel") {
                // はじめは画面の右上に出す
                if let screen = NSScreen.main?.visibleFrame {
                    panel.setFrameOrigin(NSPoint(x: screen.maxX - 480, y: screen.maxY - 380))
                }
            }
            panel.setFrameAutosaveName("QuickTranslatePanel")
            self.panel = panel
        }
        panel?.orderFrontRegardless()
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
