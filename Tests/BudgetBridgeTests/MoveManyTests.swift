import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、まとめて移す操作を試す
@MainActor @Suite final class MoveManyTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let names = ["電球_500円", "工具_800円", "本棚_900円"]
    private static let budgetA = FolderPath(["科研費A_10万円"])
    private static let budgetB = FolderPath(["共同研究B_5万円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in Self.names.map({ "科研費A_10万円/10_検討中/\($0)" }) + [
            "科研費A_10万円/20_発注済", "科研費A_10万円/80_完了", "共同研究B_5万円/10_検討中", "共同研究B_5万円/80_完了",
        ] {
            try FileManager.default.createDirectory(
                at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "MoveManyTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        store.undoManager = undoManager
        await store.choose(root)
        store.budgetSelection = .budget(Self.budgetA)
        return store
    }

    private func column(_ folderName: String) throws -> Board.Column.ID {
        Board.Column.ID(try #require(Stage(folderName: folderName)))
    }

    private func path(_ name: String, in stage: String = "10_検討中") -> FolderPath {
        FolderPath(["科研費A_10万円", stage, name])
    }

    private func names(in stage: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.appending(path: stage).path).sorted()
    }

    private func count(_ store: LedgerStore, in stage: String) -> Int {
        store.ledger?.cards.filter { $0.item.stage.name == stage }.count ?? 0
    }

    // 予算の並びは Mac の言語で変わるので、順番では探さない
    private func count(_ store: LedgerStore, inBudget budget: FolderPath) -> Int {
        store.ledger?.cards.filter { $0.budgetPath == budget }.count ?? 0
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("まとめて移し、取り消しもやり直しも 1 回で済む")
    func moveAndUndo() async throws {
        let store = try await store()
        let items = Self.names.map { path($0) }
        store.selection.add(items)
        await store.move(items, to: try column("20_発注済"))
        try await wait { count(store, in: "発注済") == 3 }
        #expect(try names(in: "科研費A_10万円/20_発注済") == Self.names.sorted())
        #expect(store.selection.isEmpty)
        #expect(store.problem == nil)

        undoManager.undo()
        try await wait { count(store, in: "検討中") == 3 }
        #expect(!undoManager.canUndo)
        undoManager.redo()
        try await wait { count(store, in: "発注済") == 3 }
        #expect(!undoManager.canRedo)
    }

    @Test("移せなかったものだけを理由つきで残し、ほかは移す。取り消すのは移せた分だけ")
    func partialFailure() async throws {
        let store = try await store()
        // 読み込んだ後に、ほかで同じ名前のものが作られた
        try FileManager.default.createDirectory(
            at: root.appending(path: "科研費A_10万円/20_発注済/工具_800円"), withIntermediateDirectories: false)
        let items = Self.names.map { path($0) }
        store.selection.add(items)
        await store.move(items, to: try column("20_発注済"))
        #expect(try names(in: "科研費A_10万円/10_検討中") == ["工具_800円"])
        #expect(store.selection.items == [path("工具_800円")])
        let problem = try #require(store.problem)
        #expect(problem.contains("3 件のうち 1 件"))
        #expect(problem.contains("「工具_800円」"))
        #expect(!problem.contains("電球"))
        #expect(problem.contains(FolderWriteError.nameTaken.message(for: .move)))
        try await wait { count(store, in: "検討中") == 1 }

        undoManager.undo()
        try await wait { count(store, in: "検討中") == 3 && store.problem == nil }
        #expect(try names(in: "科研費A_10万円/20_発注済") == ["工具_800円"])
    }

    @Test("取り消せなかった分は、やり直しに含めない")
    func partialUndo() async throws {
        let store = try await store()
        await store.move(Self.names.map { path($0) }, to: try column("20_発注済"))
        try await wait { count(store, in: "発注済") == 3 }
        let budget = root.appending(path: "科研費A_10万円")
        try FileManager.default.moveItem(
            at: budget.appending(path: "20_発注済/電球_500円"), to: budget.appending(path: "80_完了/電球_500円"))
        undoManager.undo()
        try await wait { store.problem != nil && count(store, in: "検討中") == 2 }
        #expect(store.problem?.contains("「電球_500円」") == true)

        undoManager.redo()
        try await wait { count(store, in: "発注済") == 2 }
        #expect(store.problem == nil)
        #expect(try names(in: "科研費A_10万円/80_完了") == ["電球_500円"])
    }

    @Test("段階はそれぞれのまま、予算だけをまとめて変える。同じ段階が無いものは残す")
    func changeBudget() async throws {
        let store = try await store()
        await store.move(path("本棚_900円"), to: try column("20_発注済"))
        try await wait { count(store, in: "発注済") == 1 }
        await store.move(
            [path("電球_500円"), path("本棚_900円", in: "20_発注済"), path("工具_800円")], to: nil,
            inBudget: Self.budgetB)
        #expect(try names(in: "共同研究B_5万円/10_検討中") == ["工具_800円", "電球_500円"].sorted())
        #expect(try names(in: "科研費A_10万円/20_発注済") == ["本棚_900円"])
        #expect(
            store.problem?.contains(MoveProblem.noStage(budget: "共同研究B", stage: "発注済").message) == true)
    }

    @Test("取り消して別の予算へ戻った案件は、選択から外す")
    func undoToOtherBudget() async throws {
        let store = try await store()
        await store.move([path("電球_500円"), path("工具_800円")], to: nil, inBudget: Self.budgetB)
        try await wait { count(store, inBudget: Self.budgetB) == 2 }
        store.budgetSelection = .budget(Self.budgetB)
        let moved = FolderPath(Self.budgetB.components + ["10_検討中", "電球_500円"])
        store.selection.add([moved])

        undoManager.undo()
        try await wait { count(store, inBudget: Self.budgetB) == 0 }
        #expect(store.selection.isEmpty)
    }

    @Test("移せなかった案件でも、カンバンに出ていない予算のものは選ばない")
    func failureInOtherBudget() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.budgetB)
        await store.move(Self.names.map { path($0) }, to: try column("30_受取済"))
        #expect(store.problem != nil)
        #expect(store.selection.isEmpty)
    }

    @Test("同じ理由で移せなかったものは、1 行にまとめる")
    func groupsReasons() async throws {
        let store = try await store()
        await store.move(Self.names.map { path($0) }, to: try column("30_受取済"))
        #expect(store.problem?.split(separator: "\n").count == 2)
        #expect(!undoManager.canUndo)
    }

    @Test("もうそこにあるものだけなら、何もしない")
    func alreadyThere() async throws {
        let store = try await store()
        store.problem = "前の失敗"
        store.selection.add([path("電球_500円")])
        await store.move([path("電球_500円")], to: try column("10_検討中"))
        #expect(store.problem == "前の失敗")
        #expect(store.selection.items.count == 1)
        #expect(!undoManager.canUndo)
    }
}
