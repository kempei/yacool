import Foundation

/// アプリのデータの置き場所。
/// Mac 版は (他のアプリの画面を読むために) サンドボックスを使わないので、
/// Application Support の下にバンドル ID のフォルダを作ってその中に置く。
enum AppPaths {
    static let bundleID = "com.iga-network.yaku"

    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if os(macOS)
        return base.appendingPathComponent(bundleID, isDirectory: true)
        #else
        return base
        #endif
    }

    static var models: URL { support.appendingPathComponent("Models", isDirectory: true) }

    #if os(macOS)
    /// 以前のサンドボックス版のコンテナ
    private static var sandboxContainer: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(bundleID)/Data/Library", isDirectory: true)
    }

    /// サンドボックス版でダウンロードしたモデルと設定を引き継ぐ (1 回だけ)
    static func migrateFromSandboxIfNeeded() {
        let defaults = UserDefaults.standard
        let flag = "migratedFromSandbox"
        guard !defaults.bool(forKey: flag) else { return }
        defer { defaults.set(true, forKey: flag) }
        let fm = FileManager.default

        // 設定: まだ無い項目だけ写す
        let prefs = sandboxContainer.appendingPathComponent("Preferences/\(bundleID).plist")
        if let old = NSDictionary(contentsOf: prefs) as? [String: Any] {
            for (key, value) in old where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }

        // モデル: 同じボリュームなので移動 (コピーしない)
        let oldModels = sandboxContainer.appendingPathComponent("Application Support/Models", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: oldModels, includingPropertiesForKeys: nil) else { return }
        try? fm.createDirectory(at: models, withIntermediateDirectories: true)
        for file in files where file.pathExtension == "gguf" {
            let destination = models.appendingPathComponent(file.lastPathComponent)
            if !fm.fileExists(atPath: destination.path) {
                try? fm.moveItem(at: file, to: destination)
            }
        }
    }
    #endif
}
