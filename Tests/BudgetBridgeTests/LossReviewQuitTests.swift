import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 変更の途中で終了したらどうなるかを確かめる一時的なテスト
@MainActor @Suite struct LossReviewQuitTests {
    @Test func quitWhileMerging() async throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: base) }
        let root = base.appending(path: "研究費")
        let bin = base.appending(path: "bin")
        let from = FolderPath(["科研費A_10万円", "10_(未整理)", "領収書_300円"])
        let to = FolderPath(["科研費A_10万円", "20_発注済", "電球_500円"])
        let url = { (path: FolderPath) in path.components.reduce(root) { $0.appending(path: $1) } }
        for folder in [url(from), url(to), bin] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        for name in ["1.pdf", "2.pdf"] { try Data(name.utf8).write(to: url(from).appending(path: name)) }

        let moves = Atomic(0)
        let gate = DispatchSemaphore(value: 0)
        let store = LedgerStore(
            root: root, defaults: TemporaryDefaults(),
            moveFolder: {
                try FolderWriter.move($0, to: $1)
                if moves.add(1, ordering: .relaxed).newValue == 1 { gate.wait() }
            },
            trash: { try FileManager.default.moveItem(at: $0, to: bin.appending(path: UUID().uuidString)) })
        await store.refresh()
        let merging = Task { try await store.merge(from, into: to) }
        while moves.load(ordering: .relaxed) == 0 { try await Task.sleep(for: .milliseconds(5)) }

        // 1 件目を移し終えたところ
        let names = { (path: FolderPath) in
            (try? manager.contentsOfDirectory(atPath: url(path).path))?.sorted() ?? []
        }
        print("REVIEW quit halfway from=\(names(from)) to=\(names(to))")
        #expect((names(from) + names(to)).sorted() == ["1.pdf", "2.pdf"])
        let delegate = AppDelegate()
        delegate.store = { store }
        let reply = delegate.applicationShouldTerminate(.shared)
        gate.signal()
        _ = try? await merging.value
        #expect(reply != .terminateNow, "quits in the middle of a change")
    }
}
