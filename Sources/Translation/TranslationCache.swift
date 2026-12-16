import Foundation

/// PLaMo API の訳文を 1 時間だけ覚えておき、同じ文章を送り直して二重に課金されるのを防ぐ。
/// メモリの中だけに置く (ディスクには書かないので、アプリを終了すると消える)。
final class TranslationCache: @unchecked Sendable {
    /// 最後に使ってから、これだけ経ったら捨てる
    static let lifetime: TimeInterval = 60 * 60

    private struct Entry {
        var value: String
        var lastUsed: Date
        var size: Int
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var totalSize = 0
    private var purging = false
    /// 覚えておく文字数の上限 (原文と訳文の合計)
    private let capacity: Int
    private let now: @Sendable () -> Date

    init(capacity: Int = 4_000_000, now: @escaping @Sendable () -> Date = { Date() }) {
        self.capacity = capacity
        self.now = now
    }

    subscript(key: String) -> String? {
        lock.withLock {
            guard let entry = entries[key] else { return nil }
            let date = now()
            guard date.timeIntervalSince(entry.lastUsed) < Self.lifetime else {
                remove(key)
                return nil
            }
            entries[key]?.lastUsed = date
            return entry.value
        }
    }

    func store(_ value: String, for key: String) {
        let schedules = lock.withLock {
            remove(key)
            let size = key.count + value.count
            entries[key] = Entry(value: value, lastUsed: now(), size: size)
            totalSize += size
            if totalSize > capacity { shrink() }
            defer { purging = true }
            return !purging
        }
        if schedules { schedulePurge() }
    }

    /// 期限の切れたものを捨てる
    func purge() {
        lock.withLock {
            let date = now()
            for (key, entry) in entries where date.timeIntervalSince(entry.lastUsed) >= Self.lifetime { remove(key) }
        }
    }

    var count: Int { lock.withLock { entries.count } }

    /// 使わないまま期限が切れた文章も、メモリに残し続けない
    private func schedulePurge() {
        Task.detached(priority: .background) { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(300))
                guard let self else { return }
                self.purge()
                let finished = self.lock.withLock {
                    if self.entries.isEmpty { self.purging = false }
                    return self.entries.isEmpty
                }
                if finished { return }
            }
        }
    }

    private func remove(_ key: String) {
        if let old = entries.removeValue(forKey: key) { totalSize -= old.size }
    }

    /// 上限の 4 分の 3 になるまで、長く使っていないものから捨てる
    private func shrink() {
        for (key, _) in entries.sorted(by: { $0.value.lastUsed < $1.value.lastUsed }) {
            guard totalSize > capacity * 3 / 4 else { return }
            remove(key)
        }
    }
}
