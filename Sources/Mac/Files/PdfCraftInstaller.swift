#if os(macOS)
import CryptoKit
import Foundation
import Observation
import Security

/// PdfCraft のコマンド (pdfcraft-cli) を GitHub の最新版から取ってきて、Yacool 用の場所に入れる。
///
/// PdfCraft の DMG (PdfCraft.app) にはコマンドが入っていないので、別に配られている
/// `pdfcraft-cli-<版>-macos-universal.zip` を使う。配布元の SHA256SUMS.txt と照らし、
/// PdfCraft の開発元の署名 (Developer ID) があることを確かめてから入れる。
@MainActor
@Observable
final class PdfCraftInstaller {
    enum State: Equatable {
        case idle
        case downloading(Double)
        case installing
        case failed(String)
    }

    private(set) var state: State = .idle
    private var task: Task<Void, Never>?

    /// PdfCraft の開発元 (Learning Machines LLC) の Team ID
    nonisolated static let teamID = "DJ6XS33FX8"
    nonisolated static let latestRelease = URL(string: "https://api.github.com/repos/storytold/pdfcraft/releases/latest")!

    /// Yacool が入れる場所: ~/Library/Application Support/Yaku/PdfCraft/ (改名前のフォルダを使い続ける)
    nonisolated static var installDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Yaku/PdfCraft", isDirectory: true)
    }

    nonisolated static var installedCLI: URL {
        installDirectory.appendingPathComponent("pdfcraft-cli")
    }

    var isRunning: Bool {
        switch state {
        case .downloading, .installing: true
        default: false
        }
    }

    /// - Parameter completion: 入れ終わったら呼ぶ (失敗したときは呼ばない)
    func install(completion: @escaping @MainActor () -> Void) {
        guard !isRunning else { return }
        state = .downloading(0)
        task = Task {
            do {
                try await Self.run { fraction in
                    Task { @MainActor in
                        if case .downloading = self.state { self.state = .downloading(fraction) }
                    }
                } installing: {
                    Task { @MainActor in self.state = .installing }
                }
                state = .idle
                completion()
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    enum Failure: Error, LocalizedError {
        case noAsset
        case checksum
        case signature
        case missingCommand

        var errorDescription: String? {
            switch self {
            case .noAsset: "PdfCraft の最新版に Mac 用のコマンドが見つかりませんでした。"
            case .checksum: "ダウンロードしたファイルが配布元のものと一致しませんでした。"
            case .signature: "PdfCraft の開発元の署名を確認できませんでした。"
            case .missingCommand: "ダウンロードしたファイルに pdfcraft-cli が入っていませんでした。"
            }
        }
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            var name: String
            var browser_download_url: URL
        }
        var assets: [Asset]
    }

    private nonisolated static func run(
        progress: @escaping @Sendable (Double) -> Void,
        installing: @escaping @Sendable () -> Void
    ) async throws {
        // 最新版の配布物を調べる
        var request = URLRequest(url: latestRelease)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: request)
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let zip = release.assets.first(where: {
            $0.name.hasPrefix("pdfcraft-cli-") && $0.name.hasSuffix("-macos-universal.zip")
        }), let sums = release.assets.first(where: { $0.name == "SHA256SUMS.txt" }) else {
            throw Failure.noAsset
        }

        let (sumsData, _) = try await URLSession.shared.data(from: sums.browser_download_url)
        let expected = String(decoding: sumsData, as: UTF8.self)
            .split(separator: "\n")
            .map { $0.split(separator: " ", omittingEmptySubsequences: true) }
            .first { $0.count == 2 && $0[1] == zip.name }?[0].lowercased()
        guard let expected else { throw Failure.checksum }

        let downloaded = try await download(zip.browser_download_url, progress: progress)
        defer { try? FileManager.default.removeItem(at: downloaded) }
        try Task.checkCancellation()
        installing()

        // 配布元の SHA-256 と照らす
        let digest = try SHA256.hash(data: Data(contentsOf: downloaded, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
        guard digest == expected else { throw Failure.checksum }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("YacoolPdfCraft-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try Archive.extract(downloaded, to: work)

        // zip の中の、pdfcraft-cli が入っているフォルダ (ライセンスの文書も一緒に入れる)
        let found = FileManager.default.enumerator(at: work, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .first { $0.lastPathComponent == "pdfcraft-cli" }
        guard let cli = found else { throw Failure.missingCommand }
        guard hasDeveloperSignature(cli) else { throw Failure.signature }

        let destination = installDirectory
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: cli.deletingLastPathComponent(), to: destination)
    }

    /// 進み具合を知らせながらダウンロードし、一時ファイルの場所を返す
    private nonisolated static func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let delegate = DownloadDelegate(progress: progress)
        let (temporary, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        // 一時ファイルはこの関数を抜けると消されることがあるので移す
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("pdfcraft-cli-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: temporary, to: kept)
        return kept
    }

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, Sendable {
        let progress: @Sendable (Double) -> Void

        init(progress: @escaping @Sendable (Double) -> Void) {
            self.progress = progress
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    /// Apple が認めた Developer ID の、PdfCraft の開発元の署名があるか
    nonisolated static func hasDeveloperSignature(_ url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
    }
}
#endif
