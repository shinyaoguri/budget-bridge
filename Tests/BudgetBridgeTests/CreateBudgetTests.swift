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
    private static let standardFolders: Set = ["10_(未整理)", "20_(検討中)", "30_発注済", "40_完了"]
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
        let defaults = TemporaryDefaults()
        let bin = bin
        let store = LedgerStore(
            root: root, defaults: defaults,
            trash: {
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: UUID().uuidString))
            })
        store.undoManager = undoManager
        await store.refresh()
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
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("空のフォルダから作れて、すぐ案件も作れる。⌘Z で戻り、やり直せる")
    func createAndUndo() async throws {
        let store = try await store()
        #expect(store.ledger?.budgets.isEmpty == true)
        #expect(try await store.create(newBudget(store)) == Self.a)
        try await wait { budgets(store) == [Self.a] }
        #expect(try names("2026年度/科研費A_10万円") == Self.standardFolders)
        #expect(store.ledger?.reviews.isEmpty == true)
        #expect(NewCase(in: try #require(store.ledger)).stage?.name == "10_(未整理)")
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
        #expect(try await store.create(newBudget(store)) == Self.a)
        try await wait { budgets(store).count == 2 }
        #expect(try names("2026年度/科研費A_10万円") == Self.standardFolders)

        undoManager.undo()
        try await wait { budgets(store).count == 1 }
        #expect(try names("2026年度") == ["科研費B_10万円"])
        #expect(try names("2026年度/科研費B_10万円/10_検討中") == ["電球_500円"])
    }

    /// 残額から引く段階を変えた予算を、ルートの下に置く
    private func makeModel(in period: String) throws {
        let model = root.appending(path: "\(period)/科研費B_10万円")
        for stage in ["15_(見積中)", "80_完了"] {
            try FileManager.default.createDirectory(
                at: model.appending(path: stage), withIntermediateDirectories: true)
        }
    }

    @Test("ほかの予算の段階を候補から足して作り、1 回で取り消せて、やり直せる", arguments: ["2025年度", "2026年度"])
    func addCandidate(period: String) async throws {
        try makeModel(in: period)
        let store = try await store()
        let candidates = StageCandidates(in: try #require(store.ledger))
        var new = try newBudget(store)
        #expect(candidates.unused(in: new.stages).map(\.name) == ["見積中"])
        candidates.add(try #require(candidates.unused(in: new.stages).first), to: &new.stages)
        #expect(try await store.create(new) == Self.a)
        try await wait { budgets(store).count == 2 }
        let expected: Set = ["10_(未整理)", "20_(検討中)", "30_発注済", "40_(見積中)", "50_完了"]
        #expect(try names("2026年度/科研費A_10万円") == expected)
        #expect(store.ledger?.reviews.isEmpty == true)

        undoManager.undo()
        try await wait { budgets(store).count == 1 }
        #expect(try names() == [period])
        #expect(try names("\(period)/科研費B_10万円") == ["15_(見積中)", "80_完了"])
        undoManager.redo()
        try await wait { budgets(store).count == 2 }
        #expect(try names("2026年度/科研費A_10万円") == expected)
    }

    @Test("自由に足した段階は、次の予算の候補に出る。その予算が無くなれば出ない")
    func nextBudget() async throws {
        let store = try await store()
        var new = try newBudget(store)
        new.stages.insert(NewStage(name: "受取済"), at: 3)
        func names() throws -> [String] {
            StageCandidates(in: try #require(store.ledger)).all.map(\.name)
        }
        #expect(try names() == ["未整理", "検討中", "発注済", "完了"])
        #expect(try await store.create(new) == Self.a)
        try await wait { budgets(store) == [Self.a] }
        #expect(try names() == ["未整理", "検討中", "発注済", "受取済", "完了"])
        undoManager.undo()
        try await wait { budgets(store).isEmpty }
        #expect(try names() == ["未整理", "検討中", "発注済", "完了"])
    }

    @Test("作った後に変えた、残額から引く段階を取り消せば、作成も取り消せる")
    func undoRuleChangeThenCreation() async throws {
        try makeModel(in: "2025年度")
        let store = try await store()
        // 作成と設定の変更を、別々に取り消せるようにする
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        try await store.create(newBudget(store))
        undoManager.endUndoGrouping()
        try await wait { budgets(store).count == 2 }
        let original = try names("2026年度/科研費A_10万円")
        let budget = try #require(store.ledger?.budgets.first { $0.path == Self.a })
        undoManager.beginUndoGrouping()
        var edit = BudgetEdit(budget)
        edit.flows[0].stages[2].deducts = false
        try await store.save(edit)
        undoManager.endUndoGrouping()
        #expect(try names("2026年度/科研費A_10万円") == ["10_(未整理)", "20_(検討中)", "30_(発注済)", "40_完了"])

        undoManager.undo()
        try await wait { (try? names("2026年度/科研費A_10万円")) == original }
        undoManager.undo()
        try await wait { budgets(store).count == 1 }
        #expect(try names() == ["2025年度"])
    }

    @Test("作った後に案件が入っていれば、取り消さずに残して知らせる")
    func undoWithCase() async throws {
        let store = try await store()
        try await store.create(newBudget(store))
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
        await #expect(throws: ChangeRefusal(message: FolderWriteError.nameTaken.message(for: .createBudget)))
        {
            try await store.create(newBudget(store))
        }
        #expect(try names("2026年度/科研費A_10万円") == ["資料"])
        #expect(!undoManager.canUndo)
    }

    @Test("作れない内容なら、何も変えずに理由を残す")
    func refused() async throws {
        let store = try await store()
        await #expect(throws: ChangeRefusal(message: BudgetProblem.missingName.message)) {
            try await store.create(newBudget(store, name: ""))
        }
        #expect(try names().isEmpty)
    }

    @Test("日付を書いたメモも一緒に作り、1 回で取り消せて、やり直せる", arguments: [true, false])
    func dates(isNewPeriod: Bool) async throws {
        if !isNewPeriod { try makeModel(in: "2026年度") }
        let store = try await store()
        var new = try newBudget(store)
        new.schedule.end = "2027-01-31"
        #expect(try await store.create(new) == Self.a)
        let count = isNewPeriod ? 1 : 2
        try await wait { budgets(store).count == count }
        let file = root.appending(path: "2026年度/科研費A_10万円/メモ.txt")
        #expect(try String(contentsOf: file, encoding: .utf8) == "終了: 2027-01-31\n")
        let budget = try #require(store.ledger?.budgets.first { $0.path == Self.a })
        #expect(store.ledger?.schedule(of: budget).span?.end.text == "2027-01-31")
        // 予算のフォルダにだけ置く
        #expect(try !names("2026年度").contains("メモ.txt"))

        undoManager.undo()
        try await wait { budgets(store).count == count - 1 }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        undoManager.redo()
        try await wait { budgets(store).count == count }
        #expect(try String(contentsOf: file, encoding: .utf8) == "終了: 2027-01-31\n")
    }
}
