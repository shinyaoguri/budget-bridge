import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridge

/// 変更を並べる順番と、断る条件
@MainActor @Suite struct FolderChangeQueueTests {
    /// 別々のスレッドから書き込む記録
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    @Test("頼まれた順に 1 つずつ行い、終わった後の処理も、次を始める前に済ませる")
    func order() async throws {
        let queue = FolderChangeQueue()
        let log = Log()
        let tasks = try (1...3).map { number in
            // 2 つ目はメモの保存。順番には並ぶが、読み直しは待たせない
            try queue.add(in: .supported, changesFolders: number != 2) {
                log.add("\(number) を始める")
                // 先に頼まれたものほど長くかかる
                Thread.sleep(forTimeInterval: 0.02 / Double(number))
            } finish: { _ in
                log.add("\(number) が終わる。残り \(queue.pending)")
            }
        }
        #expect(queue.pending == 2)
        #expect(queue.requested == 2)
        for task in tasks { await task.value }
        #expect(
            log.all == [
                "1 を始める", "1 が終わる。残り 1", "2 を始める", "2 が終わる。残り 1", "3 を始める", "3 が終わる。残り 0",
            ])
    }

    @Test("途中のものができなくても、次を行う")
    func failure() async throws {
        let queue = FolderChangeQueue()
        let failing = try queue.add(in: .supported) {
            throw CocoaError(.fileNoSuchFile)
        } finish: {
            (result: Result<Void, any Error>) in
            (try? result.get()) != nil
        }
        let next = try queue.add(in: .supported) {
        } finish: {
            (try? $0.get()) != nil
        }
        #expect(await !failing.value)
        #expect(await next.value)
        #expect(queue.pending == 0)
    }

    @Test("知らない形式なら、フォルダの変更もメモの保存も並べずに断る", arguments: [true, false])
    func refused(changesFolders: Bool) throws {
        let queue = FolderChangeQueue()
        for format in [LedgerFormat.newer(2), .unreadable, .unread] {
            let message = try #require(format.message)
            #expect(throws: ChangeRefusal(message: message)) {
                _ = try queue.add(in: format, changesFolders: changesFolders) {
                    Issue.record("断ったのに行った")
                } finish: { _ in
                }
            }
        }
        #expect(queue.pending == 0)
        #expect(queue.requested == 0)
    }
}
