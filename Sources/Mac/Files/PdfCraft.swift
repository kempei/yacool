#if os(macOS)
import Foundation

/// PdfCraft (https://github.com/storytold/pdfcraft) の pdfcraft-cli を使う。
///
/// PDF の中の文字を描く命令そのものを書き換えられるので、背景を白く塗らずに訳文へ置き換えられる。
/// アプリには同梱せず、ユーザーが入れた pdfcraft-cli を探して使う。
enum PdfCraft {
    /// 設定で選んだ pdfcraft-cli の場所
    static let pathDefaultsKey = "pdfcraftCLIPath"

    /// 自動で探す場所 (PdfCraft.app の DMG 版にはコマンドが入っていないが、入る版に備えて探す)
    static var standardLocations: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var urls: [URL] = []
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "pdfcraft-cli") { urls.append(bundled) }
        // 設定の「コマンドを入れる」で入れたもの
        urls.append(PdfCraftInstaller.installedCLI)
        urls += [
            URL(fileURLWithPath: "/Applications/PdfCraft.app/Contents/MacOS/pdfcraft-cli"),
            home.appendingPathComponent("Applications/PdfCraft.app/Contents/MacOS/pdfcraft-cli"),
            URL(fileURLWithPath: "/opt/homebrew/bin/pdfcraft-cli"),
            URL(fileURLWithPath: "/usr/local/bin/pdfcraft-cli"),
            home.appendingPathComponent(".cargo/bin/pdfcraft-cli"),
            home.appendingPathComponent(".local/bin/pdfcraft-cli"),
        ]
        return urls
    }

    /// 使う pdfcraft-cli。環境変数 YAKU_PDFCRAFT_CLI、設定で選んだもの、決まった場所の順に探す
    static func locate() -> URL? {
        var candidates: [URL] = []
        if let path = ProcessInfo.processInfo.environment["YAKU_PDFCRAFT_CLI"], !path.isEmpty {
            candidates.append(URL(fileURLWithPath: path))
        }
        if let path = UserDefaults.standard.string(forKey: pathDefaultsKey), !path.isEmpty {
            candidates.append(URL(fileURLWithPath: path))
        }
        candidates += standardLocations
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    enum Failure: Error, LocalizedError {
        case launch(String)
        case closed(String)
        case protocolError(String)
        /// 道具が断った (理由)
        case tool(String)

        var errorDescription: String? {
            switch self {
            case .launch(let message): "PdfCraft を起動できませんでした。\(message)"
            case .closed(let message): "PdfCraft が途中で終了しました。\(message)"
            case .protocolError(let message): "PdfCraft との通信に失敗しました。\(message)"
            case .tool(let message): message
            }
        }
    }

    /// pdfcraft-cli mcp との 1 回の作業。道具を 1 つずつ呼び、断られたものだけ失敗として扱える
    /// (`run --script` は途中で 1 つ失敗するとその後を全部止めてしまう)。
    ///
    /// 読み書きは呼んだスレッドで待つので、メインスレッドからは使わない。
    final class Session {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private var buffer = Data()
        private var nextID = 0
        private var closed = false

        /// - Parameter root: PdfCraft が読み書きしてよいフォルダ
        init(cli: URL, root: URL) throws {
            process.executableURL = cli
            process.arguments = ["mcp", "--root", root.path]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // PdfCraft が先に終わっていても、書き込みでアプリごと落ちない (SIGPIPE を受けない) ようにする
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            do {
                try process.run()
            } catch {
                throw Failure.launch(error.localizedDescription)
            }
            _ = try request("initialize", params: [
                "protocolVersion": "2025-06-18",
                "capabilities": [String: Any](),
                "clientInfo": ["name": "Yacool", "version": "1"],
            ])
            try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        }

        deinit { close() }

        func close() {
            guard !closed else { return }
            closed = true
            try? input.fileHandleForWriting.close()
            if process.isRunning {
                // 入力を閉じれば終わるはずだが、終わらなければ止める
                let deadline = Date().addingTimeInterval(2)
                while process.isRunning && Date() < deadline { usleep(20_000) }
                if process.isRunning { process.terminate() }
            }
        }

        /// 道具を呼び、結果の JSON を返す。断られたら `Failure.tool`
        func call(_ tool: String, _ arguments: [String: Any]) throws -> Any {
            let response = try request("tools/call", params: ["name": tool, "arguments": arguments])
            guard let result = response as? [String: Any] else { throw Failure.protocolError("結果がありません") }
            let text = (result["content"] as? [[String: Any]])?
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n") ?? ""
            if result["isError"] as? Bool == true { throw Failure.tool(text) }
            if let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) {
                return json
            }
            return text
        }

        private func request(_ method: String, params: [String: Any]) throws -> Any {
            nextID += 1
            let id = nextID
            try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            while true {
                let line = try readLine()
                guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                // 通知など、この要求への返事でないものは読み飛ばす
                guard (message["id"] as? Int) == id else { continue }
                if let error = message["error"] as? [String: Any] {
                    throw Failure.protocolError(error["message"] as? String ?? "\(error)")
                }
                return message["result"] ?? [String: Any]()
            }
        }

        private func send(_ message: [String: Any]) throws {
            guard !closed, process.isRunning else { throw Failure.closed("") }
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(0x0A)
            do {
                try input.fileHandleForWriting.write(contentsOf: data)
            } catch {
                throw Failure.closed(error.localizedDescription)
            }
        }

        private func readLine() throws -> Data {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[buffer.startIndex..<newline]
                    buffer.removeSubrange(buffer.startIndex...newline)
                    if line.isEmpty { continue }
                    return Data(line)
                }
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { throw Failure.closed("") }
                buffer.append(chunk)
            }
        }
    }
}
#endif
