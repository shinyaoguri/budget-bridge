import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、予算とまとまりの変更を試す
@MainActor @Suite final class EditBudgetTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let old = FolderPath(["2026年度", "科研費A_10万円"])
    private static let new = FolderPath(["2026年度", "基盤_20万円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/机_3000円", "20_発注済/電球_500円", "20_発注済/写真_900円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
        try Data("検討中: 引かない\n".utf8)
            .write(to: root.appending(path: "2026年度/科研費A_10万円/残額の計算.txt"))
        try Data("管理の対象にしないフォルダ\n2026年度 > 科研費A_10万円 > 20_発注済 > 写真_900円\n".utf8)
            .write(to: root.appending(path: "はじめにお読みください.txt"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "EditBudgetTests-\(UUID().uuidString)"))
    }

    private func store(
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) async throws -> LedgerStore {
        let store = LedgerStore(
            defaults: try defaults(), moveFolder: moveFolder,
            trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    /// 予算の名前と金額、2 つの段階の名前を変える入力
    private func edit(_ store: LedgerStore) throws -> BudgetEdit {
        let budget = try #require(store.ledger?.budgets.first)
        var edit = try #require(BudgetEdit(budget))
        edit.name = "基盤"
        edit.amount = "20万円"
        edit.flows[0].stages[0].name = "相談中"
        edit.flows[0].stages[1].name = "注文済"
        return edit
    }

    private func budgets(_ store: LedgerStore) -> [FolderPath] { store.ledger?.budgets.map(\.path) ?? [] }

    private func remaining(_ store: LedgerStore) -> Int? {
        store.ledger.flatMap { ledger in ledger.budgets.first.flatMap(ledger.balance)?.remaining }
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("予算と段階を 1 回で変え、残額の設定と対象外も付いていく。⌘Z 1 回で戻り、やり直せる")
    func editAndUndo() async throws {
        let store = try await store()
        #expect(remaining(store) == 99_500)
        #expect(await store.save(try edit(store)))
        try await wait { budgets(store) == [Self.new] }
        let ledger = try #require(store.ledger)
        #expect(ledger.budgets[0].stages.map(\.stage.name).sorted() == ["完了", "注文済", "相談中"].sorted())
        #expect(remaining(store) == 199_500)
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.cards.count == 2)
        #expect(undoManager.undoActionName == "予算の変更")

        undoManager.undo()
        try await wait { budgets(store) == [Self.old] }
        #expect(remaining(store) == 99_500)
        #expect(store.ledger?.reviews.isEmpty == true)
        #expect(store.problem == nil)
        undoManager.redo()
        try await wait { budgets(store) == [Self.new] }
        #expect(remaining(store) == 199_500)
    }

    @Test("選んでいる予算と案件、開いている案件の入力を追い続ける。取り消しても追う")
    func follows() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.old)
        let lamp = Self.old.components + ["20_発注済", "電球_500円"]
        store.selectedCase = FolderPath(lamp)
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "蛍光灯" }
        store.selection.add([FolderPath(Self.old.components + ["10_検討中", "机_3000円"])])

        #expect(await store.save(try edit(store)))
        try await wait { budgets(store) == [Self.new] }
        #expect(store.budgetSelection == .budget(Self.new))
        #expect(store.selectedCase == FolderPath(Self.new.components + ["20_注文済", "電球_500円"]))
        #expect(store.edit?.draft.title == "蛍光灯")
        #expect(store.edit?.isRenamedElsewhere == false)
        #expect(store.selection.items == [FolderPath(Self.new.components + ["10_相談中", "机_3000円"])])

        undoManager.undo()
        try await wait { budgets(store) == [Self.old] }
        #expect(store.budgetSelection == .budget(Self.old))
        #expect(store.selectedCase == FolderPath(lamp))
        #expect(store.edit?.draft.title == "蛍光灯")
    }

    private func stages(_ store: LedgerStore) -> [String] {
        store.ledger?.budgets.first?.stages.compactMap(\.path.name).sorted() ?? []
    }

    @Test("段階を足し、並べ替え、消し、引くかを変えて、予算も改名する。⌘Z 1 回で戻り、やり直せる")
    func editStages() async throws {
        let store = try await store()
        let old = ["10_検討中", "20_発注済", "80_完了"]
        store.selectedCase = FolderPath(Self.old.components + ["10_検討中", "机_3000円"])
        var edit = try edit(store)
        edit.flows[0].stages.removeLast()
        edit.flows[0].stages.swapAt(0, 1)
        edit.flows[0].stages.insert(NewStage(name: "見積中"), at: 0)
        edit.setDeducts(true, for: edit.flows[0].stages[2])
        edit.setDeducts(false, for: edit.flows[0].stages[1])
        #expect(await store.save(edit))
        try await wait { budgets(store) == [Self.new] }
        #expect(stages(store) == ["10_見積中", "20_注文済", "30_相談中"])
        #expect(remaining(store) == 197_000)
        #expect(store.ledger?.reviews.isEmpty == true)
        #expect(store.selectedCase == FolderPath(Self.new.components + ["30_相談中", "机_3000円"]))

        undoManager.undo()
        try await wait { budgets(store) == [Self.old] }
        #expect(stages(store) == old)
        #expect(remaining(store) == 99_500)
        #expect(store.problem == nil)
        undoManager.redo()
        try await wait { budgets(store) == [Self.new] }
        #expect(stages(store) == ["10_見積中", "20_注文済", "30_相談中"])
        #expect(remaining(store) == 197_000)
    }

    @Test("消す段階にファイルが入っていれば、消さずに理由を残す")
    func removeStageWithFile() async throws {
        let store = try await store()
        try Data("x".utf8).write(to: root.appending(path: "2026年度/科研費A_10万円/80_完了/控え.txt"))
        let budget = try #require(store.ledger?.budgets.first)
        var edit = try #require(BudgetEdit(budget))
        edit.flows[0].stages.removeLast()
        #expect(await !store.save(edit))
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .editBudget))
        #expect(!undoManager.canUndo)
        #expect(
            FileManager.default.fileExists(
                atPath: root.appending(path: "2026年度/科研費A_10万円/80_完了/控え.txt").path))
    }

    @Test("段階を足したあと、その中に案件を作っていれば、取り消さずに理由を残す")
    func undoAfterUse() async throws {
        let store = try await store()
        let budget = try #require(store.ledger?.budgets.first)
        var edit = try #require(BudgetEdit(budget))
        edit.flows[0].stages.append(NewStage(name: "精算済"))
        #expect(await store.save(edit))
        let added = root.appending(path: "2026年度/科研費A_10万円/40_精算済/電池_100円")
        try FileManager.default.createDirectory(at: added, withIntermediateDirectories: false)
        undoManager.undo()
        try await wait { store.problem != nil }
        try await wait { stages(store) == ["10_検討中", "20_発注済", "30_完了", "40_精算済"] }
        #expect(FileManager.default.fileExists(atPath: added.path))
    }

    @Test("途中でできなければ、元に戻して理由を残し、取り消しにも残さない")
    func failure() async throws {
        let store = try await store { source, destination in
            guard destination.lastPathComponent != "基盤_20万円" else { throw FolderWriteError.notPermitted }
            try FolderWriter.move(source, to: destination)
        }
        #expect(await !store.save(try edit(store)))
        #expect(store.problem == FolderWriteError.notPermitted.message(for: .editBudget))
        #expect(!undoManager.canUndo)
        await store.refresh()
        #expect(budgets(store) == [Self.old])
        #expect(remaining(store) == 99_500)
    }

    @Test("変えられない内容なら理由を残し、変えるところが無ければ何もしない")
    func refused() async throws {
        let store = try await store()
        var edit = try edit(store)
        edit.name = ""
        #expect(await !store.save(edit))
        #expect(store.problem == BudgetProblem.missingName.message)
        store.problem = nil
        let unchanged = try #require(BudgetEdit(edit.original))
        #expect(await store.save(unchanged))
        #expect(!undoManager.canUndo)
    }

    @Test("まとまりの名前を変えると、中の予算の選択と畳んだ状態も追う")
    func period() async throws {
        let defaults = try defaults()
        let store = LedgerStore(defaults: defaults)
        store.undoManager = undoManager
        await store.choose(root)
        store.budgetSelection = .budget(Self.old)
        store.setCollapsed(true, period: Self.old.parent)
        var period = try #require(PeriodRename(Self.old.parent))
        period.name = "R8"
        #expect(await store.save(period))
        let new = FolderPath(["R8", "科研費A_10万円"])
        try await wait { budgets(store) == [new] }
        #expect(store.budgetSelection == .budget(new))
        #expect(store.collapsedPeriods == [new.parent])
        #expect(remaining(store) == 99_500)
        #expect(LedgerStore(defaults: defaults).collapsedPeriods == [new.parent])

        undoManager.undo()
        try await wait { budgets(store) == [Self.old] }
        #expect(store.collapsedPeriods == [Self.old.parent])
    }
}
