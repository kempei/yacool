import Foundation

/// 途中経過を、間隔を空けて画面 (メインスレッド) に渡す。
/// 翻訳は 1 秒に 100 回以上も続きを出すので、そのたびに文章を組み直すとスクロールが引っかかる。
/// 間に届いたものは捨てて最新だけを渡し、翻訳の側は待たせない
final class UpdatePacer<Value: Sendable>: @unchecked Sendable {
    private let interval: Duration
    private let apply: @MainActor (Value) -> Void
    private let lock = NSLock()
    private var pending: Value?
    private var scheduled = false
    private var next = ContinuousClock.now

    init(interval: Duration = .milliseconds(80), apply: @escaping @MainActor (Value) -> Void) {
        self.interval = interval
        self.apply = apply
    }

    func send(_ value: Value) {
        let start: ContinuousClock.Instant? = lock.withLock {
            pending = value
            guard !scheduled else { return nil }
            scheduled = true
            return next
        }
        guard let start else { return }
        Task { @MainActor in
            if start > .now { try? await Task.sleep(until: start, clock: .continuous) }
            if let value = self.take() { self.apply(value) }
        }
    }

    private func take() -> Value? {
        lock.withLock {
            scheduled = false
            next = .now + interval
            defer { pending = nil }
            return pending
        }
    }
}
