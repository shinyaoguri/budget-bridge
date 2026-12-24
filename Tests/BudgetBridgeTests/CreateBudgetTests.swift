import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、予算の作成を試す
@MainActor @Suite final class CreateBudgetTests {
    private let base: URL
    private let root: URL
    private let bin: URL
    private let undoManager = UndoManager()
    private static let standardFolders: Set = [
        "10_検討中", "20_見積中", "30_発注済", "40_受取済", "50_印刷済", "60_カード処理待", "70_事務提出済",
        "80a_財務システム確認済", "80b_見送り", "残額の計算.txt",
    ]
    private static let a = FolderPath(["2026年度", "科研費A_10万円"])

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        bin = base.appending(path: "ゴミ箱")
        for folder in [root, bin] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func store() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "CreateBudgetTests-\(UUID().uuidString)"))
        let bin = bin
        let store = LedgerStore(
            defaults: defaults,
            trash: {
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: UUID().uuidString))
            })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func newBudget(_ store: LedgerStore, name: String = "科研費A") throws -> NewBudget {
        var new = NewBudget(
            in: try #require(store.ledger), today: try #require(CalendarDate(year: 2026, month: 12, day: 23)))
        new.name = name
        new.amount = "10万円"
        return new
    }

    private func names(_ path: String = "") throws -> Set<String> {
        Set(
            try FileManager.default.contentsOfDirectory(atPath: root.appending(path: path).path)
                .map(\.precomposedStringWithCanonicalMapping))
    }

    private func budgets(_ store: LedgerStore) -> [FolderPath] { store.ledger?.budgets.map(\.path) ?? [] }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("空のフォルダから作れて、すぐ案件も作れる。⌘Z で戻り、やり直せる")
    func createAndUndo() async throws {
        let store = try await store()
        #expect(store.ledger?.budgets.isEmpty == true)
        #expect(await store.create(try newBudget(store)) == Self.a)
        try await wait { budgets(store) == [Self.a] }
        #expect(try names("2026年度/科研費A_10万円") == Self.standardFolders)
        #expect(store.ledger?.reviews.isEmpty == true)
        #expect(NewCase(in: try #require(store.ledger)).stage?.name == "10_検討中")
        #expect(undoManager.undoActionName == "予算の作成")

        undoManager.undo()
        try await wait { budgets(store).isEmpty }
        #expect(try names().isEmpty)
        #expect(store.problem == nil)

        undoManager.redo()
        try await wait { budgets(store) == [Self.a] }
        #expect(try names("2026年度/科研費A_10万円") == Self.standardFolders)
    }

    @Test("まとまりがあれば、その中に作り、取り消してもほかの予算に触れない")
    func existingPeriod() async throws {
        for path in ["10_検討中/電球_500円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/科研費B_10万円/\(path)"), withIntermediateDirectories: true)
        }
        let store = try await store()
        #expect(await store.create(try newBudget(store)) == Self.a)
        try await wait { budgets(store).count == 2 }
        #expect(try names("2026年度/科研費A_10万円") == ["10_検討中", "20_完了"])

        undoManager.undo()
        try await wait { budgets(store).count == 1 }
        #expect(try names("2026年度") == ["科研費B_10万円"])
        #expect(try names("2026年度/科研費B_10万円/10_検討中") == ["電球_500円"])
    }

    /// 残額から引く段階を変えた予算を、ルートの下に置く
    private func makeModel(in period: String) throws {
        let model = root.appending(path: "\(period)/科研費B_10万円")
        for stage in ["15_見積中", "80_完了"] {
            try FileManager.default.createDirectory(
                at: model.appending(path: stage), withIntermediateDirectories: true)
        }
        try Data("見積中: 引かない\n\n去年の控え".utf8).write(to: model.appending(path: "残額の計算.txt"))
    }

    @Test("まねた予算の設定も一緒に入り、1 回で取り消せて、やり直せる", arguments: ["2025年度", "2026年度"])
    func inheritRules(period: String) async throws {
        try makeModel(in: period)
        let store = try await store()
        #expect(await store.create(try newBudget(store)) == Self.a)
        try await wait { budgets(store).count == 2 }
        let expected: Set = ["10_見積中", "20_完了", "残額の計算.txt"]
        #expect(try names("2026年度/科研費A_10万円") == expected)
        let budget = try #require(store.ledger?.budgets.first { $0.path == Self.a })
        #expect(budget.stageRules.filter { !$0.deducts }.map(\.name) == ["見積中"])
        #expect(store.ledger?.reviews.isEmpty == true)

        undoManager.undo()
        try await wait { budgets(store).count == 1 }
        #expect(try names() == [period])
        #expect(try names("\(period)/科研費B_10万円") == ["15_見積中", "80_完了", "残額の計算.txt"])
        undoManager.redo()
        try await wait { budgets(store).count == 2 }
        #expect(try names("2026年度/科研費A_10万円") == expected)
    }

    @Test("すべての段階を引くことにしたら、設定のファイルを作らない")
    func withoutRules() async throws {
        try makeModel(in: "2025年度")
        let store = try await store()
        var new = try newBudget(store)
        for index in new.stages.indices { new.stages[index].deducts = true }
        #expect(await store.create(new) == Self.a)
        #expect(try names("2026年度/科研費A_10万円") == ["10_見積中", "20_完了"])
    }

    @Test("作った後に設定のファイルが書き換えられていれば、取り消さずに残して知らせる")
    func undoWithEditedRules() async throws {
        try makeModel(in: "2025年度")
        let store = try await store()
        _ = await store.create(try newBudget(store))
        try await wait { budgets(store).count == 2 }
        let file = root.appending(path: "2026年度/科研費A_10万円/残額の計算.txt")
        let edited = try Data(contentsOf: file) + Data("控え".utf8)
        try edited.write(to: file)
        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .discardBudget))
        #expect(try Data(contentsOf: file) == edited)
    }

    @Test("作った後に変えた設定を取り消せば、作成も取り消せる")
    func undoRuleChangeThenCreation() async throws {
        try makeModel(in: "2025年度")
        let store = try await store()
        // 作成と設定の変更を、別々に取り消せるようにする
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        _ = await store.create(try newBudget(store))
        undoManager.endUndoGrouping()
        try await wait { budgets(store).count == 2 }
        let file = root.appending(path: "2026年度/科研費A_10万円/残額の計算.txt")
        let original = try Data(contentsOf: file)
        let budget = try #require(store.ledger?.budgets.first { $0.path == Self.a })
        undoManager.beginUndoGrouping()
        #expect(await store.setDeducts(false, stage: "完了", in: budget))
        undoManager.endUndoGrouping()
        #expect(try Data(contentsOf: file) != original)

        undoManager.undo()
        try await wait { (try? Data(contentsOf: file)) == original }
        undoManager.undo()
        try await wait { budgets(store).count == 1 }
        #expect(try names() == ["2025年度"])
    }

    @Test("作った後に案件が入っていれば、取り消さずに残して知らせる")
    func undoWithCase() async throws {
        let store = try await store()
        _ = await store.create(try newBudget(store))
        try await wait { budgets(store) == [Self.a] }
        let item = root.appending(path: "2026年度/科研費A_10万円/30_発注済/電球_500円")
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: false)

        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .discardBudget))
        #expect(FileManager.default.fileExists(atPath: item.path))
    }

    @Test("予算ではない同じ名前のフォルダがあれば、作らずに知らせる")
    func taken() async throws {
        let folder = root.appending(path: "2026年度/科研費A_10万円/資料")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try await store()
        #expect(await store.create(try newBudget(store)) == nil)
        #expect(store.problem == FolderWriteError.nameTaken.message(for: .createBudget))
        #expect(try names("2026年度/科研費A_10万円") == ["資料"])
        #expect(!undoManager.canUndo)
    }

    @Test("作れない内容なら、何も変えずに理由を残す")
    func refused() async throws {
        let store = try await store()
        #expect(await store.create(try newBudget(store, name: "")) == nil)
        #expect(store.problem == NewBudgetProblem.missingName.message)
        #expect(try names().isEmpty)
    }
}
