import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、形式の番号による制限を試す
@MainActor @Suite final class LedgerFormatStoreTests {
    private let root: URL
    private let undoManager = UndoManager()
    private var guide: URL { root.appending(path: LedgerFormat.fileName) }
    private static let stage = FolderPath(["科研費A_10万円", "10_検討中"])
    private static let item = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/電球_500円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "LedgerFormatStoreTests-\(UUID().uuidString)"))
        let store = LedgerStore(
            defaults: defaults, scan: scan, trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: guide) }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: path).path)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("使っている間に新しい番号に変わったら、残額を消し、取り消しでも変えない。戻れば、また使える")
    func newer() async throws {
        let store = try await store()
        await store.move(Self.item, to: Board.Column.ID(name: "発注済"))
        try await wait { store.ledger?.budgets.first?.cases.first?.stage.name == "発注済" }
        try write("形式: 2\n")
        await store.refresh()
        #expect(store.format == .newer(2))
        #expect(store.ledger == nil)
        #expect(store.urls.isEmpty)

        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == LedgerFormat.newer(2).message)
        #expect(exists("科研費A_10万円/20_発注済/電球_500円"))
        #expect(await store.create(NewBudget(in: Ledger(), today: .today)) == nil)
        #expect(store.problem == LedgerFormat.newer(2).message)

        try write("形式: 1\n")
        await store.refresh()
        #expect(store.ledger?.budgets.count == 1)
    }

    @Test("番号を読み取れなければ、残額は出すが、名前もメモも変えない")
    func unreadable() async throws {
        try write("形式: いち\n")
        let store = try await store()
        #expect(store.ledger?.budgets.count == 1)
        await store.move(Self.item, to: Board.Column.ID(name: "発注済"))
        #expect(store.problem == LedgerFormat.unreadable.message)
        #expect(exists("科研費A_10万円/10_検討中/電球_500円"))
        #expect(!undoManager.canUndo)

        store.problem = nil
        store.selectedCase = Self.item
        await store.readMemo()
        let id = try #require(store.edit?.id)
        store.updateEdit(id) { $0.memo.edit?.draft.body = "控え" }
        await store.saveMemo()
        #expect(store.problem == LedgerFormat.unreadable.message)
        #expect(!exists("科研費A_10万円/10_検討中/電球_500円/メモ.txt"))
    }

    @Test("まだ読めていなければ取得しに行き、読めるまでは変えない。一度読めたら、その番号を使う")
    func unread() async throws {
        let isLocal = Mutex(false)
        let canFetch = Mutex(false)
        let store = try await store { url, fetching in
            let found = try FolderScanner.scan(url, fetching: true)
            let isRead = isLocal.withLock { $0 } || fetching && canFetch.withLock { $0 }
            return FolderScan(
                root: found.root, urls: found.urls, identifiers: found.identifiers,
                format: isRead ? found.format : .unread)
        }
        #expect(store.ledger?.budgets.count == 1)
        await store.setExcluded(true, Self.item)
        #expect(store.problem == LedgerFormat.unread.message)

        canFetch.withLock { $0 = true }
        await store.refresh()
        #expect(store.format == .supported)
        canFetch.withLock { $0 = false }
        await store.refresh()
        #expect(store.format == .supported)
        await store.setExcluded(true, Self.item)
        #expect(store.problem == nil)
        #expect(exists("科研費A_10万円/10_検討中/_電球_500円"))

        // 手元に無くても、取得すれば新しい番号だと分かる
        try write("形式: 2\n")
        canFetch.withLock { $0 = true }
        try await wait {
            Task { await store.refresh() }
            return store.format == .newer(2)
        }
        // 取得すれば、元に戻ったことも分かる
        try write("形式: 1\n")
        try await wait {
            Task { await store.refresh() }
            return store.ledger != nil
        }
    }

    private func newBudget(_ store: LedgerStore) throws -> NewBudget {
        var new = NewBudget(in: try #require(store.ledger), today: .today)
        new.name = "寄付金"
        new.period = ""
        return new
    }

    @Test("最初の予算と一緒に番号を書き、取り消すと一緒に消え、やり直すと戻る")
    func firstBudget() async throws {
        try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円"))
        let store = try await store()
        #expect(await store.create(try newBudget(store)) != nil)
        #expect(try String(contentsOf: guide, encoding: .utf8) == LedgerFormat.guide)
        try await wait { store.ledger?.budgets.count == 1 }
        #expect(store.ledger?.reviews == [])
        #expect(store.ledger?.others == [])
        undoManager.undo()
        try await wait { store.ledger?.budgets.isEmpty == true }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        undoManager.redo()
        try await wait { store.ledger?.budgets.count == 1 }
        #expect(exists(LedgerFormat.fileName))
    }

    @Test("すでに予算があれば置かない。前からある案内は、取り消しても残す", arguments: [true, false])
    func keepsGuide(hasBudget: Bool) async throws {
        if !hasBudget {
            try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円"))
            try write(LedgerFormat.guide)
        }
        let store = try await store()
        #expect(await store.create(try newBudget(store)) != nil)
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == true }
        #expect(exists(LedgerFormat.fileName) == !hasBudget)
        undoManager.undo()
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == false }
        #expect(exists(LedgerFormat.fileName) == !hasBudget)
    }
}
