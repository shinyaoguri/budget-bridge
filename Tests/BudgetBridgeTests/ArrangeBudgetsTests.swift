import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、予算の並べ替えを試す
@MainActor @Suite final class ArrangeBudgetsTests {
    private let root: URL
    private let undoManager = UndoManager()
    private let defaults: UserDefaults
    private static let period = FolderPath(["2026年度"])

    init() throws {
        defaults = TemporaryDefaults()
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        try makeBudgets("A_10万円", "B_10万円", "C_10万円")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func makeBudgets(_ names: String...) throws {
        for name in names {
            for stage in ["20_発注済/電球_500円", "80_完了"] {
                try FileManager.default.createDirectory(
                    at: root.appending(path: "2026年度/\(name)/\(stage)"), withIntermediateDirectories: true)
            }
        }
    }

    private func store() async -> LedgerStore {
        let store = LedgerStore(
            defaults: defaults, trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func names(_ store: LedgerStore) -> [String] { store.ledger?.budgets.map(\.name) ?? [] }

    private func path(_ name: String) -> FolderPath { FolderPath(Self.period.components + ["\(name)_10万円"]) }

    private func arrange(_ store: LedgerStore, _ names: String...) {
        store.arrange(names.map(path), in: Self.period)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("並べ替えた順を、フォルダに何も書かずに、読み直しても次の起動でも保つ")
    func remembers() async throws {
        let store = await store()
        let before = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
        arrange(store, "C", "A", "B")
        #expect(names(store) == ["C", "A", "B"])
        #expect(store.ledger?.periodGroups.first?.budgets.map(\.name) == ["C", "A", "B"])
        await store.refresh()
        #expect(names(store) == ["C", "A", "B"])
        #expect(try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted() == before)

        let next = LedgerStore(defaults: defaults)
        await next.refresh()
        #expect(names(next) == ["C", "A", "B"])
        // 後から増えたものは最後に出す
        try makeBudgets("0_10万円")
        await next.refresh()
        #expect(names(next) == ["C", "A", "B", "0"])
    }

    @Test("ルートごとに別の順を覚える")
    func perRoot() async throws {
        let store = await store()
        arrange(store, "C", "A", "B")
        let other = root.appending(path: "別")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: root.appending(path: "2026年度"), to: other.appending(path: "2026年度"))
        await store.choose(other)
        #expect(names(store) == ["A", "B", "C"])
        await store.choose(root)
        #expect(names(store).prefix(3) == ["C", "A", "B"])
    }

    @Test("上へ・下へ動かす。端より先へは動かさない")
    func shifts() async {
        let store = await store()
        store.shift(path("A"), by: -1)
        store.shift(path("C"), by: 1)
        store.shift(path("無い"), by: 1)
        #expect(!undoManager.canUndo)
        #expect(!store.preferences.budgetOrder.isArranged(in: Self.period))
        store.shift(path("A"), by: 1)
        #expect(names(store) == ["B", "A", "C"])
        store.shift(path("C"), by: -1)
        #expect(names(store) == ["B", "C", "A"])
    }

    @Test("動かさずに離しただけなら、並べ替えたことにしない")
    func unchanged() async {
        let store = await store()
        arrange(store, "A", "B", "C")
        #expect(!store.preferences.budgetOrder.isArranged(in: Self.period))
        #expect(!undoManager.canUndo)
    }

    @Test("並べ替えと、名前の順に戻すことを、取り消してやり直せる")
    func undo() async {
        undoManager.groupsByEvent = false
        let store = await store()
        func grouped(_ change: () -> Void) {
            undoManager.beginUndoGrouping()
            change()
            undoManager.endUndoGrouping()
        }
        grouped { arrange(store, "C", "A", "B") }
        grouped { store.arrange([], in: Self.period) }
        #expect(names(store) == ["A", "B", "C"])
        #expect(!store.preferences.budgetOrder.isArranged(in: Self.period))
        undoManager.undo()
        #expect(names(store) == ["C", "A", "B"])
        undoManager.undo()
        #expect(names(store) == ["A", "B", "C"])
        #expect(!undoManager.canUndo)
        undoManager.redo()
        #expect(names(store) == ["C", "A", "B"])
        #expect(LedgerStore(defaults: defaults).preferences.budgetOrder == store.preferences.budgetOrder)

        // 別のルートの並びを、⌘Z で変えない
        await store.choose(root)
        #expect(!undoManager.canUndo && !undoManager.canRedo)
    }

    @Test("予算とまとまりを改名しても、その取り消しの後も、順を保つ")
    func renames() async throws {
        let store = await store()
        arrange(store, "C", "A", "B")
        undoManager.removeAllActions()
        let budget = try #require(store.ledger?.budgets.first)
        var edit = BudgetEdit(budget)
        edit.name = "Z"
        try await store.save(edit)
        try await wait { names(store) == ["Z", "A", "B"] }
        undoManager.undo()
        try await wait { names(store) == ["C", "A", "B"] }

        var period = try #require(PeriodRename(Self.period))
        period.name = "R8"
        try await store.save(period)
        try await wait { store.ledger?.budgets.first?.period == "R8" }
        #expect(names(store) == ["C", "A", "B"])
        #expect(!store.preferences.budgetOrder.isArranged(in: Self.period))
        #expect(LedgerStore(defaults: defaults).preferences.budgetOrder == store.preferences.budgetOrder)
    }
}
