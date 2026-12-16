#if os(macOS)
import Observation
import Sparkle

/// Mac 版の自動更新 (Sparkle)。GitHub の Releases に置いた appcast.xml を 1 日 1 回読み、新しい版があれば知らせる。
/// 読む場所と、署名を確かめる公開鍵は Info.plist (project.yml の SUFeedURL / SUPublicEDKey) にある。
@MainActor
@Observable
final class AppUpdater {
    /// 開発中のビルドは配布版に置き換わらないように、更新を確かめない
    static var isAvailable: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    /// 今、更新を確かめられるか (確かめている途中は false)
    private(set) var canCheck = false
    /// 1 日 1 回、新しい版があるか確かめる
    var checksAutomatically: Bool {
        didSet { if updater.automaticallyChecksForUpdates != checksAutomatically { updater.automaticallyChecksForUpdates = checksAutomatically } }
    }
    /// 新しい版を自動でダウンロードし、終了したときに入れ替える
    var installsAutomatically: Bool {
        didSet { if updater.automaticallyDownloadsUpdates != installsAutomatically { updater.automaticallyDownloadsUpdates = installsAutomatically } }
    }
    private(set) var lastCheck: Date?

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    private var updater: SPUUpdater { controller.updater }

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: Self.isAvailable, updaterDelegate: nil, userDriverDelegate: nil)
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
        installsAutomatically = controller.updater.automaticallyDownloadsUpdates
        lastCheck = controller.updater.lastUpdateCheckDate
        // Sparkle の画面でも設定を変えられるので、変わったら合わせる
        observe(\.canCheckForUpdates) { $0.canCheck = Self.isAvailable && $1.canCheckForUpdates }
        observe(\.automaticallyChecksForUpdates) { $0.checksAutomatically = $1.automaticallyChecksForUpdates }
        observe(\.automaticallyDownloadsUpdates) { $0.installsAutomatically = $1.automaticallyDownloadsUpdates }
        observe(\.lastUpdateCheckDate) { $0.lastCheck = $1.lastUpdateCheckDate }
    }

    func check() { updater.checkForUpdates() }

    private func observe<Value>(_ path: KeyPath<SPUUpdater, Value>, _ apply: @escaping @MainActor (AppUpdater, SPUUpdater) -> Void) {
        observations.append(updater.observe(path, options: [.initial, .new]) { [weak self] _, _ in
            // Sparkle はメインスレッドで変える
            MainActor.assumeIsolated {
                guard let self else { return }
                apply(self, self.updater)
            }
        })
    }
}
#endif
