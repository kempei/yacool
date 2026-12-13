import CryptoKit
import Foundation
import Observation

enum ModelState: Equatable, Sendable {
    case notDownloaded
    case downloading(received: Int64, total: Int64)
    case verifying
    case ready
    case failed(String)

    var fraction: Double? {
        if case .downloading(let received, let total) = self, total > 0 {
            return Double(received) / Double(total)
        }
        return nil
    }
}

enum ModelStoreError: Error, LocalizedError {
    case badStatus(Int)
    case sizeMismatch(expected: Int64, actual: Int64)
    case hashMismatch
    case notGGUF

    var errorDescription: String? {
        switch self {
        case .badStatus(let code): "ダウンロードに失敗しました (HTTP \(code))。"
        case .sizeMismatch(let expected, let actual): "ファイルサイズが一致しません (期待 \(expected) / 実際 \(actual))。"
        case .hashMismatch: "ファイルのハッシュが一致しません。もう一度ダウンロードしてください。"
        case .notGGUF: "GGUF 形式のファイルではありません。"
        }
    }
}

/// モデルのダウンロード・検証・保存・選択を管理する。
@MainActor
@Observable
final class ModelStore {
    private(set) var models: [ModelEntry]
    private(set) var states: [String: ModelState] = [:]
    var selectedModelID: String {
        didSet { UserDefaults.standard.set(selectedModelID, forKey: Keys.selected) }
    }

    private var tasks: [String: Task<Void, Never>] = [:]
    private var downloaders: [String: FileDownloader] = [:]

    private enum Keys {
        static let selected = "selectedModelID"
        static let custom = "customModels"
    }

    let directory: URL

    init() {
        #if os(macOS)
        AppPaths.migrateFromSandboxIfNeeded()
        #endif
        directory = AppPaths.models
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true // 数百 MB のモデルを iCloud バックアップに含めない
        var dir = directory
        try? dir.setResourceValues(values)

        // 一覧から外したモデル (iPhone の 2B) のファイルを消して、容量を空ける
        for entry in ModelCatalog.retired {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.fileName))
            FileDownloader.discardResumeData(key: entry.id, directory: directory)
        }

        var custom: [ModelEntry] = []
        if let data = UserDefaults.standard.data(forKey: Keys.custom),
           let decoded = try? JSONDecoder().decode([ModelEntry].self, from: data) {
            custom = decoded
        }
        models = ModelCatalog.builtIn + custom
        selectedModelID = UserDefaults.standard.string(forKey: Keys.selected) ?? ModelCatalog.defaultModelID
        if !models.contains(where: { $0.id == selectedModelID }) {
            selectedModelID = ModelCatalog.defaultModelID
        }
        refreshStates()
    }

    var selectedModel: ModelEntry? { models.first { $0.id == selectedModelID } }

    func fileURL(for entry: ModelEntry) -> URL { directory.appendingPathComponent(entry.fileName) }

    func state(of entry: ModelEntry) -> ModelState { states[entry.id] ?? .notDownloaded }

    func isReady(_ entry: ModelEntry) -> Bool { state(of: entry) == .ready }

    /// ダウンロード済みのモデルで、最初に使えるもの
    var firstReadyModel: ModelEntry? { models.first(where: isReady) }

    func refreshStates() {
        for entry in models {
            if case .downloading = states[entry.id] { continue }
            if states[entry.id] == .verifying { continue }
            let exists = FileManager.default.fileExists(atPath: fileURL(for: entry).path)
            states[entry.id] = exists ? .ready : (states[entry.id].flatMap { if case .failed = $0 { $0 } else { nil } } ?? .notDownloaded)
        }
    }

    func storageUsed() -> Int64 {
        models.reduce(0) { total, entry in
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL(for: entry).path)[.size] as? Int64) ?? 0
            return total + (size ?? 0)
        }
    }

    // MARK: - ダウンロード

    func download(_ entry: ModelEntry) {
        guard tasks[entry.id] == nil else { return }
        states[entry.id] = .downloading(received: 0, total: entry.size ?? 0)
        let downloader = FileDownloader()
        downloaders[entry.id] = downloader
        let destination = fileURL(for: entry)
        let directory = self.directory

        tasks[entry.id] = Task { [weak self] in
            do {
                let temporary = try await downloader.download(
                    from: entry.url,
                    resumeKey: entry.id,
                    directory: directory
                ) { received, total in
                    Task { @MainActor in
                        self?.states[entry.id] = .downloading(received: received, total: total > 0 ? total : (entry.size ?? 0))
                    }
                }
                await MainActor.run { self?.states[entry.id] = .verifying }
                try await Task.detached(priority: .utility) {
                    try Self.verify(file: temporary, entry: entry)
                }.value
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temporary, to: destination)
                await MainActor.run {
                    self?.states[entry.id] = .ready
                    self?.finish(entry.id)
                }
            } catch is CancellationError {
                await MainActor.run {
                    self?.states[entry.id] = .notDownloaded
                    self?.finish(entry.id)
                }
            } catch {
                await MainActor.run {
                    self?.states[entry.id] = .failed(error.localizedDescription)
                    self?.finish(entry.id)
                }
            }
        }
    }

    private func finish(_ id: String) {
        tasks[id] = nil
        downloaders[id] = nil
    }

    func cancelDownload(_ entry: ModelEntry) {
        downloaders[entry.id]?.cancel()
        tasks[entry.id]?.cancel()
    }

    func delete(_ entry: ModelEntry) {
        cancelDownload(entry)
        try? FileManager.default.removeItem(at: fileURL(for: entry))
        FileDownloader.discardResumeData(key: entry.id, directory: directory)
        states[entry.id] = .notDownloaded
    }

    /// サイズ・SHA-256・GGUF マジックを確認する
    nonisolated static func verify(file: URL, entry: ModelEntry) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        if let expected = entry.size, expected != size {
            throw ModelStoreError.sizeMismatch(expected: expected, actual: size)
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let magic = try handle.read(upToCount: 4) ?? Data()
        guard magic == Data("GGUF".utf8) else { throw ModelStoreError.notGGUF }

        guard let expectedHash = entry.sha256?.lowercased(), !expectedHash.isEmpty else { return }
        try handle.seek(toOffset: 0)
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
            try Task.checkCancellation()
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expectedHash else { throw ModelStoreError.hashMismatch }
    }

    // MARK: - カスタムモデル

    func addCustomModel(name: String, url: URL, sha256: String?, contextTokens: Int, format: PromptFormat) {
        let slug = url.deletingPathExtension().lastPathComponent.lowercased()
            .map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "-" }
        let entry = ModelEntry(
            id: "custom-" + String(slug),
            displayName: name.isEmpty ? url.lastPathComponent : name,
            summary: url.host() ?? url.absoluteString,
            url: url,
            size: nil,
            sha256: sha256?.trimmingCharacters(in: .whitespaces).lowercased().nilIfEmpty,
            promptFormat: format,
            contextTokens: contextTokens,
            licenseName: "モデル提供元のライセンスに従ってください",
            licenseURL: nil,
            isCustom: true)
        guard !models.contains(where: { $0.id == entry.id }) else { return }
        models.append(entry)
        saveCustomModels()
        refreshStates()
    }

    func removeCustomModel(_ entry: ModelEntry) {
        guard entry.isCustom else { return }
        delete(entry)
        models.removeAll { $0.id == entry.id }
        if selectedModelID == entry.id { selectedModelID = ModelCatalog.defaultModelID }
        saveCustomModels()
    }

    private func saveCustomModels() {
        let custom = models.filter(\.isCustom)
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Keys.custom)
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// URLSession のダウンロードを async で扱い、進捗と中断からの再開に対応する。
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private var progress: (@Sendable (Int64, Int64) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var resumeKey = ""
    private var directory: URL = FileManager.default.temporaryDirectory
    private let lock = NSLock()

    static func resumeURL(key: String, directory: URL) -> URL {
        directory.appendingPathComponent(".\(key).resume")
    }

    static func discardResumeData(key: String, directory: URL) {
        try? FileManager.default.removeItem(at: resumeURL(key: key, directory: directory))
    }

    func download(
        from url: URL,
        resumeKey: String,
        directory: URL,
        progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> URL {
        self.progress = progress
        self.resumeKey = resumeKey
        self.directory = directory
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60 * 60 * 6
        configuration.waitsForConnectivity = true
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                lock.unlock()
                let resumeURL = Self.resumeURL(key: resumeKey, directory: directory)
                if let data = try? Data(contentsOf: resumeURL) {
                    try? FileManager.default.removeItem(at: resumeURL)
                    task = session.downloadTask(withResumeData: data)
                } else {
                    task = session.downloadTask(with: url)
                }
                task?.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        task?.cancel { [resumeKey, directory] data in
            if let data {
                try? data.write(to: Self.resumeURL(key: resumeKey, directory: directory))
            }
        }
    }

    private func resume(with result: Result<URL, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
        session?.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let response = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
            resume(with: .failure(ModelStoreError.badStatus(response.statusCode)))
            return
        }
        // location はこのメソッドを抜けると消えるので、すぐに移動する
        let destination = directory.appendingPathComponent(".\(resumeKey).download")
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            resume(with: .success(destination))
        } catch {
            resume(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        if let data = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: Self.resumeURL(key: resumeKey, directory: directory))
        }
        if nsError.code == NSURLErrorCancelled {
            resume(with: .failure(CancellationError()))
        } else {
            resume(with: .failure(error))
        }
    }
}
