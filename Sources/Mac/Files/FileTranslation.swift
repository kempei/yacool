#if os(macOS)
import Foundation
import Observation
import UniformTypeIdentifiers

/// 訳文に置き換えられるファイル
protocol TranslatableFile: AnyObject {
    /// 訳す単位 (段落など)。書式の違う部分は `<iN>` の印入り
    var units: [String] { get }
    /// 訳文で置き換えたファイルを書き出す。nil の単位は原文のまま残す
    func write(translations: [String?], target: String, to url: URL) throws
    /// 書き出した後に画面に出す説明 (どう置き換えたか)
    var resultNote: String? { get }
}

extension TranslatableFile {
    var resultNote: String? { nil }
}

enum FileTranslationError: Error, LocalizedError {
    case unsupported
    case unreadable
    case locked
    case noText
    case unwritable
    case archive(String)

    var errorDescription: String? {
        switch self {
        case .unsupported: "PDF・Word (.docx)・PowerPoint (.pptx) のファイルを選んでください。"
        case .unreadable: "ファイルを読み込めませんでした。壊れているか、対応していない形式です。"
        case .locked: "パスワードで保護された PDF は訳せません。"
        case .noText: "文章が見つかりませんでした。画像だけの PDF (スキャンしたものなど) は訳せません。"
        case .unwritable: "訳したファイルを保存できませんでした。"
        case .archive(let message): "ファイルの展開・圧縮に失敗しました。\(message)"
        }
    }
}

enum FileTranslation {
    static let supportedExtensions: Set<String> = ["pdf", "docx", "pptx"]
    static let contentTypes: [UTType] = [
        .pdf,
        UTType(filenameExtension: "docx") ?? .data,
        UTType(filenameExtension: "pptx") ?? .data,
    ]

    static func isSupported(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    /// ファイルを開く。work は展開に使う空のフォルダ
    static func open(_ url: URL, work: URL) throws -> any TranslatableFile {
        switch url.pathExtension.lowercased() {
        case "pdf": return try openPDF(url, work: work)
        case "docx": return try OfficeFile(url: url, kind: .docx, directory: work)
        case "pptx": return try OfficeFile(url: url, kind: .pptx, directory: work)
        default: throw FileTranslationError.unsupported
        }
    }

    /// PdfCraft があれば文字そのものを書き換え、なければ (または開けなければ) 白く塗って上から描く
    private static func openPDF(_ url: URL, work: URL) throws -> any TranslatableFile {
        if let cli = PdfCraft.locate() {
            let folder = work.appendingPathComponent("pdfcraft", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return try PdfCraftPDFFile(url: url, cli: cli, work: folder)
            } catch FileTranslationError.locked {
                throw FileTranslationError.locked
            } catch {
                // PdfCraft が読めない PDF でも、PDFKit なら読めることがある
            }
        }
        return try PDFFile(url: url)
    }

    /// 保存先: 同じフォルダの「名前_ja.拡張子」。あれば「名前_ja 2.拡張子」…
    static func outputURL(for url: URL, target: String) -> URL {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let suffix = target == "ja-easy" ? "ja" : target
        var candidate = folder.appendingPathComponent("\(stem)_\(suffix)").appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem)_\(suffix) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }

    /// 訳す必要がある文字列か (ページ番号や数字だけのセルは訳さない)
    static func needsTranslation(_ text: String) -> Bool {
        TextSanitizer.hasTranslatableText(text) && text.contains { $0.isLetter }
    }

    /// 翻訳器に渡す行
    static func lines(for units: [String]) -> [Segmenter.Line] {
        units.map { unit in
            let body = unit.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            let translatable = needsTranslation(PlaceholderTags.strip(body))
            return Segmenter.Line(leading: "", body: body, pieces: translatable ? Segmenter.pieces(of: body) : [])
        }
    }

    /// 一度に翻訳器に渡す行のまとまり (およそ 2000 文字)
    static func batches(_ lines: [Segmenter.Line], limit: Int = Chunker.chunkChars) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        var count = 0
        for (index, line) in lines.enumerated() {
            if index > start, count + line.body.count > limit {
                result.append(start..<index)
                start = index
                count = 0
            }
            count += line.body.count
        }
        if start < lines.count { result.append(start..<lines.count) }
        return result
    }

    /// 行の訳文を、ファイルに書く訳文にする。原文のまま (訳さない行) なら nil
    static func translation(_ output: String, for line: Segmenter.Line) -> String? {
        guard !line.pieces.isEmpty else { return nil }
        let text = output.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

/// 1 つのファイルの翻訳。開いてから訳して書き出すまでを別スレッドで進め、進み具合を画面に出す
@MainActor
@Observable
final class FileTranslationJob: Identifiable {
    enum Phase: Equatable {
        case reading
        case translating
        case writing
        case done(URL)
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let source: URL
    let engineKind: EngineKind
    private(set) var phase: Phase = .reading
    /// 訳し終えた単位の数と全体の数
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var failedPieces = 0
    private(set) var target: String?
    /// 書き出した後の説明 (PDF をどう置き換えたか)
    private(set) var note: String?
    private var task: Task<Void, Never>?

    var isRunning: Bool {
        switch phase {
        case .reading, .translating, .writing: true
        default: false
        }
    }

    var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }

    init(source: URL, engineKind: EngineKind) {
        self.source = source
        self.engineKind = engineKind
    }

    /// - Parameter makeRequest: 原文の一部から翻訳要求 (言語の検出・翻訳先) を作る
    func start(engine: any TranslationEngine, makeRequest: @escaping @MainActor @Sendable (String) -> TranslationRequest) {
        let source = source
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("YacoolFile-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let accessing = source.startAccessingSecurityScopedResource()
                defer { if accessing { source.stopAccessingSecurityScopedResource() } }

                let file = try FileTranslation.open(source, work: work)
                let lines = FileTranslation.lines(for: file.units)
                let sample = String(lines.filter { !$0.pieces.isEmpty }
                    .map { PlaceholderTags.strip($0.body) }.joined(separator: "\n").prefix(2000))
                let request = await makeRequest(sample)
                let total = lines.filter { !$0.pieces.isEmpty }.count
                await self?.update(phase: .translating, completed: 0, total: total, target: request.target)

                var outputs = [String?](repeating: nil, count: lines.count)
                var done = 0
                var failed = 0
                for range in FileTranslation.batches(lines) {
                    try Task.checkCancellation()
                    let batch = Array(lines[range])
                    guard batch.contains(where: { !$0.pieces.isEmpty }) else { continue }
                    let result = try await engine.translate(lines: batch, request: request) { _ in }
                    failed += result.failedPieces
                    for (offset, output) in result.lines.enumerated() where offset < batch.count {
                        outputs[range.lowerBound + offset] = FileTranslation.translation(output, for: batch[offset])
                    }
                    done += batch.filter { !$0.pieces.isEmpty }.count
                    await self?.update(phase: .translating, completed: done, total: total, failed: failed)
                }
                try Task.checkCancellation()
                await self?.update(phase: .writing)
                let output = FileTranslation.outputURL(for: source, target: request.target)
                try file.write(translations: outputs, target: request.target, to: output)
                await self?.update(phase: .done(output), note: file.resultNote)
            } catch is CancellationError {
                await self?.update(phase: .cancelled)
            } catch {
                await self?.update(phase: .failed(error.localizedDescription))
            }
        }
    }

    private func update(phase: Phase, completed: Int? = nil, total: Int? = nil, failed: Int? = nil, target: String? = nil, note: String? = nil) {
        // 止めた後に届いた途中経過で状態を戻さない
        if self.phase == .cancelled { return }
        self.phase = phase
        if let completed { self.completed = completed }
        if let total { self.total = total }
        if let failed { failedPieces = failed }
        if let target { self.target = target }
        if let note { self.note = note }
    }

    func fail(_ message: String) {
        phase = .failed(message)
    }

    func cancel() {
        task?.cancel()
        if isRunning { phase = .cancelled }
    }
}
#endif
