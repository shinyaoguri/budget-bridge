import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// シートで押した「作る」や「保存」の結果が、帯の知らせと混ざらないことを、本物のフォルダで確かめる
@MainActor @Suite final class SheetSubmissionTests {
    private let root: URL
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/電球_500円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) })
        async -> LedgerStore
    {
        let store = LedgerStore(root: root, defaults: TemporaryDefaults(), moveFolder: moveFolder)
        await store.refresh()
        return store
    }

    private func newCase(_ store: LedgerStore, title: String) throws -> NewCase {
        var new = NewCase(in: try #require(store.ledger))
        new.draft.title = title
        return new
    }

    private func create(_ new: NewCase, _ submission: SheetSubmission, _ store: LedgerStore) async -> Bool {
        await submission.run(on: store) { () async throws(ChangeRefusal) in try await store.create(new) }
    }

    @Test("待っている間に別の操作ができなくても、その理由は帯に残り、シートの結果には入らない", arguments: ["机", "電球_500円"])
    func otherFailure(title: String) async throws {
        let gate = DispatchSemaphore(value: 0)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let store = await store { _, _ in
            start.yield()
            gate.wait()
            throw FolderWriteError.notPermitted
        }
        let isTaken = title != "机"
        let new = try newCase(store, title: isTaken ? "棚" : title)
        if isTaken {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/10_検討中/棚"), withIntermediateDirectories: false)
        }
        // 移動の後ろに、作成が並ぶ
        let moving = Task { await store.move(Self.bulb, to: Board.Column.ID(name: "発注済")) }
        for await _ in started { break }
        let submission = SheetSubmission()
        let creating = Task { await create(new, submission, store) }
        while !submission.isRunning { await Task.yield() }
        gate.signal()
        await moving.value
        #expect(await creating.value == !isTaken)
        #expect(store.problem == FolderWriteError.notPermitted.message(for: .move))
        #expect(submission.refusal == (isTaken ? FolderWriteError.nameTaken.message(for: .create) : nil))
    }

    @Test("できなかった理由はシートにだけ残り、前の操作の知らせは消える。入力を変えると理由も消える")
    func refusal() async throws {
        let store = await store()
        store.problem = "前の失敗"
        store.notice = "前の知らせ"
        let submission = SheetSubmission()
        #expect(await !create(try newCase(store, title: ""), submission, store))
        #expect(submission.refusal == NewCaseProblem.draft(.name(.missingTitle)).message)
        #expect(!submission.isRunning)
        #expect(store.problem == nil)
        #expect(store.notice == nil)
        submission.forgetRefusal()
        #expect(submission.refusal == nil)
    }

    @Test("続けて作った分の知らせは、すべて帯に残る")
    func notices() async throws {
        let store = await store()
        store.problem = "前の失敗"
        let submission = SheetSubmission()
        for message in ["1 つ目", "2 つ目"] {
            #expect(await submission.run(on: store) { () async throws(ChangeRefusal) in [message] })
            // できた後も、次へ進むまでは重ねて行わない
            #expect(submission.isRunning)
            #expect(await !submission.run(on: store) { () async throws(ChangeRefusal) in ["重ねた分"] })
            submission.reset()
        }
        #expect(store.problem == "1 つ目\n2 つ目")
    }
}
