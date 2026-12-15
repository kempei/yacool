import Foundation
import Testing
@testable import Yacool

@MainActor
struct UpdatePacerTests {
    @Test func passesOnlyTheLatestAndNeverLosesTheLast() async throws {
        var received: [Int] = []
        let pacer = UpdatePacer<Int>(interval: .milliseconds(50)) { received.append($0) }
        // 翻訳と同じく、メインスレッドの外から次々に送る
        await Task.detached {
            for value in 1...100 {
                pacer.send(value)
                try? await Task.sleep(for: .milliseconds(2))
            }
        }.value
        try await Task.sleep(for: .milliseconds(300))
        #expect(received.last == 100)
        #expect(received == received.sorted())
        #expect(received.count < 30)

        // 間が空いた後でも届く
        pacer.send(101)
        try await Task.sleep(for: .milliseconds(200))
        #expect(received.last == 101)
    }
}
