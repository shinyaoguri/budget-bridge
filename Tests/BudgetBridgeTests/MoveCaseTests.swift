import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、画面からの操作を試す
@MainActor @Suite final class MoveCaseTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["科研費A_10万円/10_検討中/電球_500円", "科研費A_10万円/20_発注済", "科研費A_10万円/80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "MoveCaseTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults, scan: scan, moveFolder: moveFolder)
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func column(_ folderName: String) throws -> Board.Column.ID {
        Board.Column.ID(try #require(Stage(folderName: folderName)))
    }

    /// 画面に出ている、案件のある段階
    private func shown(_ store: LedgerStore) -> [String] {
        store.ledger?.budgets.flatMap(\.cases).map(\.stage.name) ?? []
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: "科研費A_10万円/\(path)").path)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("移すとフォルダと画面が変わり、開いている詳細が付いていく")
    func move() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        store.problem = "前の失敗"
        await store.move(Self.bulb, to: try column("20_発注済"))
        try await wait { shown(store) == ["発注済"] }
        #expect(exists("20_発注済/電球_500円"))
        #expect(!exists("10_検討中/電球_500円"))
        #expect(store.selectedCase == FolderPath(["科研費A_10万円", "20_発注済", "電球_500円"]))
        #expect(store.problem == nil)
    }

    @Test("取り消すと元へ戻り、やり直すともう一度移る")
    func undoAndRedo() async throws {
        let store = try await store()
        await store.move(Self.bulb, to: try column("20_発注済"))
        try await wait { shown(store) == ["発注済"] }

        undoManager.undo()
        try await wait { shown(store) == ["検討中"] }
        #expect(exists("10_検討中/電球_500円"))
        #expect(undoManager.canRedo)

        undoManager.redo()
        try await wait { shown(store) == ["発注済"] }
        #expect(exists("20_発注済/電球_500円"))
        #expect(undoManager.canUndo)
    }

    @Test("ほかの Mac で動かされた後に取り消しても、何も変えずに知らせる")
    func undoAfterOthers() async throws {
        let store = try await store()
        await store.move(Self.bulb, to: try column("20_発注済"))
        let budget = root.appending(path: "科研費A_10万円")
        try FileManager.default.moveItem(
            at: budget.appending(path: "20_発注済/電球_500円"), to: budget.appending(path: "80_完了/電球_500円"))

        undoManager.undo()
        try await wait { store.problem != nil && shown(store) == ["完了"] }
        #expect(store.problem == FolderWriteError.sourceMissing.message(for: .move))
        try await wait { !undoManager.canRedo }
        #expect(exists("80_完了/電球_500円"))
    }

    @Test("移せなければ、画面も元のままで、取り消すものも増えない")
    func failure() async throws {
        let store = try await store()
        // 読み込んだ後に、ほかで同じ名前のものが作られた
        try FileManager.default.createDirectory(
            at: root.appending(path: "科研費A_10万円/20_発注済/電球_500円"), withIntermediateDirectories: false)
        await store.move(Self.bulb, to: try column("20_発注済"))
        #expect(store.problem == FolderWriteError.nameTaken.message(for: .move))
        #expect(!undoManager.canUndo)
        #expect(exists("10_検討中/電球_500円"))

        await store.move(Self.bulb, to: try column("30_受取済"))
        #expect(store.problem == MoveProblem.noStage(budget: "科研費A", stage: "受取済").message)
    }

    @Test("詳細で段階を選ぶと移る。今の段階か予算を選び直しても、失敗にせず、取り消すものも増えない")
    func chooseStage() async throws {
        let store = try await store()
        await store.apply(Move(item: Self.bulb, stage: Self.bulb.parent))
        await store.move(Self.bulb, to: try column("10_検討中"), inBudget: FolderPath(["科研費A_10万円"]))
        #expect(store.problem == nil)
        #expect(!undoManager.canUndo)
        #expect(exists("10_検討中/電球_500円"))

        await store.apply(Move(item: Self.bulb, stage: FolderPath(["科研費A_10万円", "80_完了"])))
        try await wait { shown(store) == ["完了"] }
        #expect(exists("80_完了/電球_500円"))
        #expect(store.problem == nil)
    }

    @Test("移す前に始めた読み取りの結果で、カードを元の列へ戻さない")
    func discardsStaleRead() async throws {
        let gate = DispatchSemaphore(value: 0)
        let holds = Mutex(false)
        let held = Mutex(false)
        let store = try await store { url, fetching in
            let found = try FolderScanner.scan(url, fetching: fetching)
            // 読み終えてから返すまでの間に、移動を割り込ませる
            if holds.withLock({
                let now = $0
                $0 = false
                return now
            }) {
                held.withLock { $0 = true }
                gate.wait()
            }
            return found
        }
        var seen: [[String]] = []
        holds.withLock { $0 = true }
        let reading = Task { await store.refresh() }
        try await wait { held.withLock { $0 } }
        await store.move(Self.bulb, to: try column("20_発注済"))

        gate.signal()
        let deadline = ContinuousClock.now + .seconds(30)
        while shown(store) != ["発注済"] {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        for _ in 0..<50 {
            seen.append(shown(store))
            try await Task.sleep(for: .milliseconds(2))
        }
        await reading.value
        #expect(Set(seen) == [["発注済"]])
    }

    @Test("続けて頼まれた移動は、頼まれた順に行う")
    func keepsOrder() async throws {
        let store = try await store()
        await store.move(Self.bulb, to: try column("20_発注済"))
        try await wait { shown(store) == ["発注済"] }
        let ordered = FolderPath(["科研費A_10万円", "20_発注済", "電球_500円"])
        await store.move(ordered, to: try column("80_完了"))
        try await wait { shown(store) == ["完了"] }

        undoManager.undo()
        if undoManager.canUndo { undoManager.undo() }
        try await wait { shown(store) == ["検討中"] }
        #expect(store.problem == nil)
        #expect(exists("10_検討中/電球_500円"))
    }

    @Test("前の移動が終わるまで、次の移動を始めない")
    func waitsForPrevious() async throws {
        try FileManager.default.createDirectory(
            at: root.appending(path: "科研費A_10万円/10_検討中/工具_800円"), withIntermediateDirectories: false)
        let log = Mutex<[String]>([])
        let store = try await store(moveFolder: { source, destination in
            log.withLock { $0.append("始め") }
            Thread.sleep(forTimeInterval: 0.05)
            try FolderWriter.move(source, to: destination)
            log.withLock { $0.append("終わり") }
        })
        let ordered = try column("20_発注済")
        let tool = FolderPath(["科研費A_10万円", "10_検討中", "工具_800円"])
        async let first: Void = store.move(Self.bulb, to: ordered)
        async let second: Void = store.move(tool, to: ordered)
        _ = await (first, second)
        #expect(log.withLock { $0 } == ["始め", "終わり", "始め", "終わり"])
        try await wait { shown(store) == ["発注済", "発注済"] }
    }

    @Test("別のルートを選んだら、前のルートの移動は取り消せない")
    func forgetsUndo() async throws {
        let store = try await store()
        await store.move(Self.bulb, to: try column("20_発注済"))
        #expect(undoManager.canUndo)
        // 操作 1 回分の記録が閉じるのを待つ
        try await wait { undoManager.groupingLevel == 0 }
        await store.choose(root)
        #expect(!undoManager.canUndo)
    }
}
