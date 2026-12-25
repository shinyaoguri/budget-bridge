import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 管理するフォルダを選び直したときに、前のフォルダのものが残らないか
@MainActor @Suite final class OpenedRootTests {
    private static let budget = FolderPath(["科研費A_10万円"])
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円_#カード"])
    private static let ordered = Board.Column.ID(name: "発注済")

    private let base: URL
    private let root: URL
    private let other: URL
    private let undoManager = UndoManager()
    private let defaults = TemporaryDefaults()

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "OpenedRootTests-\(UUID().uuidString)")
        root = base.appending(path: "研究費", directoryHint: .isDirectory)
        other = base.appending(path: "別", directoryHint: .isDirectory)
        for (root, item) in [(root, "電球_500円_#カード"), (other, "机_800円")] {
            for path in ["10_検討中/\(item)", "20_発注済"] {
                try FileManager.default.createDirectory(
                    at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
            }
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func open(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) async -> OpenedRoot {
        let defaults = defaults
        let opened = OpenedRoot(defaults: defaults) {
            LedgerStore(root: $0, defaults: defaults, queue: $1, scan: scan, moveFolder: moveFolder)
        }
        opened.store.undoManager = undoManager
        await opened.choose(root)
        return opened
    }

    private func titles(_ store: LedgerStore) -> [String]? {
        store.ledger?.budgets.flatMap(\.cases).map(\.name.title)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("選んだフォルダを、次に起動したときも開く")
    func remembers() async throws {
        #expect(OpenedRoot(defaults: defaults).store.root == nil)
        let opened = await open()
        #expect(titles(opened.store) == ["電球"])
        #expect(OpenedRoot(defaults: defaults).store.root?.path == root.path)
        await opened.choose(other)
        #expect(titles(opened.store) == ["机"])
        #expect(OpenedRoot(defaults: defaults).store.root?.path == other.path)
    }

    @Test("畳み方と予算の順番を、フォルダごとに覚える")
    func preferences() async throws {
        let opened = await open()
        let (year, top) = (FolderPath(["2025年度"]), FolderPath())
        let (done, ordered) = (Board.Column.ID(name: "完了"), Self.ordered)
        let order = BudgetOrder([Self.budget])
        opened.store.preferences.setCollapsed(true, period: year)
        // ルートの直下にある予算のまとまりは、場所が空になる
        opened.store.preferences.setCollapsed(true, period: top)
        opened.store.preferences.setFolded(true, column: done)
        opened.store.preferences.setFolded(true, column: ordered)
        opened.store.preferences.setFolded(false, column: ordered)
        opened.store.preferences.setOrder(order)

        await opened.choose(other)
        #expect(opened.store.preferences.collapsedPeriods.isEmpty)
        #expect(opened.store.preferences.foldedColumns.isEmpty)
        #expect(opened.store.preferences.budgetOrder == BudgetOrder())
        opened.store.preferences.setCollapsed(true, period: year)
        opened.store.preferences.setCollapsed(false, period: year)
        opened.store.preferences.setFolded(true, column: ordered)

        await opened.choose(root)
        for store in [opened.store, OpenedRoot(defaults: defaults).store] {
            #expect(store.preferences.collapsedPeriods == [year, top])
            #expect(store.preferences.foldedColumns == [done])
            #expect(store.preferences.budgetOrder == order)
        }
    }

    @Test("同じフォルダを選び直しても、選択・絞り込み・検索・知らせ・取り消しを残さない")
    func forgets() async throws {
        let opened = await open()
        let old = opened.store
        old.budgetSelection = .budget(Self.budget)
        old.selectedCase = Self.bulb
        old.labelFilter.toggle("カード")
        await old.move(Self.bulb, to: Self.ordered)
        old.searchText = "電球"
        old.problem = "前の理由"
        #expect(undoManager.canUndo)
        // 操作 1 回分の記録が閉じるのを待つ
        try await wait { undoManager.groupingLevel == 0 }

        await opened.choose(root)
        let store = opened.store
        #expect(store !== old)
        #expect(titles(store) == ["電球"])
        #expect(store.budgetSelection == .all)
        #expect(store.edit == nil)
        #expect(store.labelFilter.isEmpty)
        #expect(!store.isSearching)
        #expect(store.problem == nil)
        #expect(!undoManager.canUndo)

        // 記録先は引き継ぐ
        await store.setExcluded(true, FolderPath(["科研費A_10万円", "20_発注済", "電球_500円_#カード"]))
        #expect(undoManager.canUndo)
    }

    @Test("読み込みの途中で選び直したら、前のフォルダの結果を出さない")
    func discardsPreviousRead() async throws {
        let held = Mutex(false)
        let gate = DispatchSemaphore(value: 0)
        let root = root.path
        let opened = OpenedRoot(defaults: defaults) { [defaults] in
            LedgerStore(root: $0, defaults: defaults, queue: $1) { url, fetching in
                if url.path == root {
                    held.withLock { $0 = true }
                    gate.wait()
                }
                return try FolderScanner.scan(url, fetching: fetching)
            }
        }
        let reading = Task { [root = self.root] in await opened.choose(root) }
        try await wait { held.withLock(\.self) }
        await opened.choose(other)
        #expect(titles(opened.store) == ["机"])
        gate.signal()
        await reading.value
        #expect(titles(opened.store) == ["机"])
    }

    @Test("変更の途中で同じフォルダを選び直したら、終わってから読み、⌘Z には残さない")
    func waitsForChanges() async throws {
        let held = Mutex(false)
        let gate = DispatchSemaphore(value: 0)
        let reads = Mutex(0)
        let opened = await open(
            scan: {
                reads.withLock { $0 += 1 }
                return try FolderScanner.scan($0, fetching: $1)
            },
            moveFolder: {
                held.withLock { $0 = true }
                gate.wait()
                try FolderWriter.move($0, to: $1)
            })
        let old = opened.store
        let moving = Task { await old.move(Self.bulb, to: Self.ordered) }
        try await wait { held.withLock(\.self) }
        let before = reads.withLock(\.self)
        let choosing = Task { await opened.choose(root) }
        try await wait { opened.store !== old }
        // 前面に戻したときや、一定間隔の読み直しも、途中の姿を読まない
        await opened.store.refresh()
        #expect(opened.store.ledger == nil)
        #expect(reads.withLock(\.self) == before)

        gate.signal()
        await moving.value
        await choosing.value
        #expect(opened.store.ledger?.budgets.first?.cases.map(\.stage.name) == ["発注済"])
        #expect(!undoManager.canUndo)
    }
}
