#if os(macOS)
import AppKit
import ScreenCaptureKit

/// 画面の画像の取り込み。「画面収録」の許可が要る
@MainActor
enum ScreenCapture {
    enum Failure: Error, LocalizedError {
        case notPermitted
        case noDisplay

        var errorDescription: String? {
            switch self {
            case .notPermitted:
                "画面の文字を読むには、システム設定の「プライバシーとセキュリティ」→「画面収録とシステムオーディオ録音」で Yacool を許可し、「終了して再度開く」を選んでください。開き直すと、画面の取り込みについての確認がもう 1 つ出ます。"
            case .noDisplay:
                "画面を取り込めませんでした。もう一度お試しください。"
            }
        }
    }

    static var isPermitted: Bool { CGPreflightScreenCaptureAccess() }

    /// 許可を求めるシステムのダイアログを出す (まだ答えていないとき)
    static func requestPermission() { CGRequestScreenCaptureAccess() }

    /// つながっている画面を、それぞれ 1 枚ずつ撮る。クイック翻訳のパネルなど、自分の浮かぶウインドウは写さない
    static func captureScreens() async throws -> [(screen: NSScreen, image: CGImage)] {
        guard isPermitted else { throw Failure.notPermitted }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let panels = Set(NSApp.windows.filter { $0 is NSPanel || $0.level != .normal }.map { CGWindowID(truncatingIfNeeded: $0.windowNumber) })
        let hidden = content.windows.filter { panels.contains($0.windowID) }
        var shots: [(screen: NSScreen, image: CGImage)] = []
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
            configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingWindows: hidden), configuration: configuration)
            shots.append((screen, image))
        }
        guard !shots.isEmpty else { throw Failure.noDisplay }
        return shots
    }

    /// point (AppKit の画面の座標) にあるウインドウを出しているアプリ
    static func app(at point: CGPoint) -> NSRunningApplication? {
        let height = NSScreen.screens.first?.frame.height ?? 0
        let target = CGPoint(x: point.x, y: height - point.y)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        // 手前から順に並んでいる
        for window in windows ?? [] where window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(target),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            return NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }
}
#endif
