import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、残額から引く段階を変える操作を試す
@MainActor @Suite final class DeductedStagesTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let budgetPath = FolderPath(["科研費A_10万円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/机_3000円", "20_発注済/電球_500円", "80_完了", "出張/20_発注済/宿_70円", "出張/80_精算済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(
        choosing chosen: URL? = nil,
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) async throws -> LedgerStore {
        let defaults = TemporaryDefaults()
        let store = LedgerStore(root: chosen ?? root, defaults: defaults, moveFolder: moveFolder)
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    private func setDeducts(_ deducts: Bool, _ stage: String, _ store: LedgerStore) async throws {
        var edit = BudgetEdit(try #require(store.ledger?.budgets.first))
        for flow in edit.flows.indices {
            for index in edit.flows[flow].stages.indices where edit.flows[flow].stages[index].name == stage {
                edit.flows[flow].stages[index].deducts = deducts
            }
        }
        try await store.save(edit)
    }

    private func remaining(_ store: LedgerStore) -> Int? {
        store.ledger.flatMap { $0.balance(of: $0.budgets[0])?.remaining }
    }

    private func names(_ path: String = "") throws -> Set<String> {
        Set(
            try FileManager.default.contentsOfDirectory(
                atPath: root.appending(path: "科研費A_10万円/\(path)").path
            ).map(\.precomposedStringWithCanonicalMapping))
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("流れをまたいで段階の名前を変え、⌘Z 1 回で戻り、やり直せる。選んでいる案件も追う")
    func changeAndUndo() async throws {
        let store = try await store()
        #expect(remaining(store) == 96_430)
        store.selectedCase = FolderPath(Self.budgetPath.components + ["20_発注済", "電球_500円"])
        try await setDeducts(false, "発注済", store)
        try await wait { remaining(store) == 97_000 }
        #expect(try names() == ["10_検討中", "20_(発注済)", "80_完了", "出張"])
        #expect(try names("出張") == ["20_(発注済)", "80_精算済"])
        #expect(store.selectedCase == FolderPath(Self.budgetPath.components + ["20_(発注済)", "電球_500円"]))
        undoManager.undo()
        try await wait { remaining(store) == 96_430 }
        #expect(try names("出張") == ["20_発注済", "80_精算済"])
        #expect(store.selectedCase == FolderPath(Self.budgetPath.components + ["20_発注済", "電球_500円"]))
        undoManager.redo()
        try await wait { remaining(store) == 97_000 }
        try await setDeducts(true, "発注済", store)
        try await wait { remaining(store) == 96_430 }
        #expect(try names() == ["10_検討中", "20_発注済", "80_完了", "出張"])
    }

    @Test("片方の流れを変えられなければ、もう片方も元に戻して理由を出す")
    func rollback() async throws {
        let store = try await store { source, destination in
            guard !destination.path.contains("出張/20_(") else { throw FolderWriteError.notPermitted }
            try FolderWriter.move(source, to: destination)
        }
        await #expect(throws: ChangeRefusal(message: FolderWriteError.notPermitted.message(for: .editBudget)))
        {
            try await setDeducts(false, "発注済", store)
        }
        #expect(try names() == ["10_検討中", "20_発注済", "80_完了", "出張"])
        #expect(!undoManager.canUndo)
    }

    @Test("同じ名前のフォルダがすでにあるか、フォルダが無くなっていれば、変えずに理由を出す")
    func failure() async throws {
        let store = try await store()
        let taken = root.appending(path: "科研費A_10万円/10_(検討中)")
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: false)
        await #expect(throws: ChangeRefusal(message: FolderWriteError.nameTaken.message(for: .editBudget))) {
            try await setDeducts(false, "検討中", store)
        }
        #expect(try names("10_検討中") == ["机_3000円"])
        try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円/80_完了"))
        let refusal = await #expect(throws: ChangeRefusal.self) { try await setDeducts(false, "完了", store) }
        #expect(refusal?.message.contains("予算を変えませんでした") == true)
        #expect(store.problem == nil)
        #expect(!undoManager.canUndo)
    }

    @Test("ルート自身が予算でも変えられ、⌘Z で戻る。ルートのフォルダは動かさない")
    func rootBudget() async throws {
        let store = try await store(choosing: root.appending(path: "科研費A_10万円"))
        #expect(remaining(store) == 96_430)
        try await setDeducts(false, "発注済", store)
        try await wait { remaining(store) == 97_000 }
        #expect(try names() == ["10_検討中", "20_(発注済)", "80_完了", "出張"])
        undoManager.undo()
        try await wait { remaining(store) == 96_430 }
        #expect(try names() == ["10_検討中", "20_発注済", "80_完了", "出張"])
    }
}
