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
        for path in ["10_(検討中)/机_3000円", "20_発注済/電球_500円", "20_発注済/_写真_900円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func defaults() throws -> UserDefaults {
        TemporaryDefaults()
    }

    private func store(
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) async throws -> LedgerStore {
        let store = LedgerStore(
            root: root, defaults: try defaults(), moveFolder: moveFolder,
            trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    /// 予算の名前と金額、2 つの段階の名前を変える入力
    private func edit(_ store: LedgerStore) throws -> BudgetEdit {
        let budget = try #require(store.ledger?.budgets.first)
        var edit = BudgetEdit(budget)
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

    @Test("予算と段階を 1 回で変え、残額に入れない印と対象外の印も付いていく。⌘Z 1 回で戻り、やり直せる")
    func editAndUndo() async throws {
        let store = try await store()
        #expect(remaining(store) == 99_500)
        try await store.save(edit(store))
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
        store.selection.add([FolderPath(Self.old.components + ["10_(検討中)", "机_3000円"])])

        try await store.save(edit(store))
        try await wait { budgets(store) == [Self.new] }
        #expect(store.budgetSelection == .budget(Self.new))
        #expect(store.selectedCase == FolderPath(Self.new.components + ["20_注文済", "電球_500円"]))
        #expect(store.edit?.draft.title == "蛍光灯")
        #expect(store.edit?.isRenamedElsewhere == false)
        #expect(store.selection.items == [FolderPath(Self.new.components + ["10_(相談中)", "机_3000円"])])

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
        let old = ["10_(検討中)", "20_発注済", "80_完了"]
        store.selectedCase = FolderPath(Self.old.components + ["10_(検討中)", "机_3000円"])
        var edit = try edit(store)
        edit.flows[0].stages.removeLast()
        edit.flows[0].stages.swapAt(0, 1)
        edit.flows[0].stages.insert(NewStage(name: "見積中"), at: 0)
        edit.flows[0].stages[2].deducts = true
        edit.flows[0].stages[1].deducts = false
        try await store.save(edit)
        try await wait { budgets(store) == [Self.new] }
        #expect(stages(store) == ["10_見積中", "20_(注文済)", "30_相談中"])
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
        #expect(stages(store) == ["10_見積中", "20_(注文済)", "30_相談中"])
        #expect(remaining(store) == 197_000)
    }

    @Test("ほかの予算の段階を、候補から間に足せる")
    func addCandidate() async throws {
        for stage in ["10_発注済", "20_受取済", "30_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/科研費B_10万円/\(stage)"), withIntermediateDirectories: true)
        }
        let store = try await store()
        let ledger = try #require(store.ledger)
        let budget = try #require(ledger.budgets.first { $0.path == Self.old })
        var edit = BudgetEdit(budget)
        let candidates = StageCandidates(in: ledger, like: budget.path)
        let unused = candidates.unused(in: edit.flows[0].stages)
        #expect(unused.map(\.name) == ["未整理", "受取済"])
        candidates.add(unused[1], to: &edit.flows[0].stages)
        try await store.save(edit)
        let names = try FileManager.default.contentsOfDirectory(
            atPath: root.appending(path: "2026年度/科研費A_10万円").path)
        #expect(
            Set(names.map(\.precomposedStringWithCanonicalMapping))
                == ["10_(検討中)", "20_発注済", "30_受取済", "40_完了"])
    }

    @Test("消す段階にファイルが入っていれば、消さずに理由を残す")
    func removeStageWithFile() async throws {
        let store = try await store()
        try Data("x".utf8).write(to: root.appending(path: "2026年度/科研費A_10万円/80_完了/控え.txt"))
        let budget = try #require(store.ledger?.budgets.first)
        var edit = BudgetEdit(budget)
        edit.flows[0].stages.removeLast()
        await #expect(throws: ChangeRefusal(message: FolderWriteError.notEmpty.message(for: .editBudget))) {
            try await store.save(edit)
        }
        #expect(!undoManager.canUndo)
        #expect(
            FileManager.default.fileExists(
                atPath: root.appending(path: "2026年度/科研費A_10万円/80_完了/控え.txt").path))
    }

    @Test("段階を足したあと、その中に案件を作っていれば、取り消さずに理由を残す")
    func undoAfterUse() async throws {
        let store = try await store()
        let budget = try #require(store.ledger?.budgets.first)
        var edit = BudgetEdit(budget)
        edit.flows[0].stages.append(NewStage(name: "精算済"))
        try await store.save(edit)
        let added = root.appending(path: "2026年度/科研費A_10万円/40_精算済/電池_100円")
        try FileManager.default.createDirectory(at: added, withIntermediateDirectories: false)
        undoManager.undo()
        try await wait { store.problem != nil }
        try await wait { stages(store) == ["10_(検討中)", "20_発注済", "30_完了", "40_精算済"] }
        #expect(FileManager.default.fileExists(atPath: added.path))
    }

    @Test("途中でできなければ、元に戻して理由を残し、取り消しにも残さない")
    func failure() async throws {
        let store = try await store { source, destination in
            guard destination.lastPathComponent != "基盤_20万円" else { throw FolderWriteError.notPermitted }
            try FolderWriter.move(source, to: destination)
        }
        await #expect(throws: ChangeRefusal(message: FolderWriteError.notPermitted.message(for: .editBudget)))
        {
            try await store.save(edit(store))
        }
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
        await #expect(throws: ChangeRefusal(message: BudgetProblem.missingName.message)) {
            try await store.save(edit)
        }
        #expect(store.problem == nil)
        let unchanged = BudgetEdit(edit.original)
        try await store.save(unchanged)
        #expect(!undoManager.canUndo)
    }

    @Test("まとまりの名前を変えると、中の予算の選択と畳んだ状態も追う")
    func period() async throws {
        let defaults = try defaults()
        let store = LedgerStore(root: root, defaults: defaults)
        store.undoManager = undoManager
        await store.refresh()
        store.budgetSelection = .budget(Self.old)
        store.preferences.setCollapsed(true, period: Self.old.parent)
        var period = try #require(PeriodRename(Self.old.parent))
        period.name = "R8"
        try await store.save(period)
        let new = FolderPath(["R8", "科研費A_10万円"])
        try await wait { budgets(store) == [new] }
        #expect(store.budgetSelection == .budget(new))
        #expect(store.preferences.collapsedPeriods == [new.parent])
        #expect(remaining(store) == 99_500)
        #expect(LedgerStore(root: root, defaults: defaults).preferences.collapsedPeriods == [new.parent])

        undoManager.undo()
        try await wait { budgets(store) == [Self.old] }
        #expect(store.preferences.collapsedPeriods == [Self.old.parent])
    }

    private func memoFile(_ budget: FolderPath) -> URL {
        root.appending(path: budget.components.joined(separator: "/") + "/メモ.txt")
    }

    private func memo(_ budget: FolderPath) -> String? {
        try? String(contentsOf: memoFile(budget), encoding: .utf8)
    }

    /// 画面と同じく、読めているメモから始める
    private func datedEdit(_ store: LedgerStore) throws -> BudgetEdit {
        let ledger = try #require(store.ledger)
        let budget = try #require(ledger.budgets.first)
        return BudgetEdit(budget, memo: ledger.budgetMemos[budget.path])
    }

    @Test("日付と名前を 1 回で変え、⌘Z 1 回で両方戻り、やり直せる。残額は変わらない")
    func dates() async throws {
        let store = try await store()
        var edit = try datedEdit(store)
        edit.name = "基盤"
        edit.amount = "20万円"
        edit.schedule?.end = "2027-01-31"
        edit.schedule?.rows.append(.init(label: "発注の締切", date: "2026-12-18"))
        try await store.save(edit)
        try await wait { budgets(store) == [Self.new] }
        #expect(memo(Self.new) == "終了: 2027-01-31\n発注の締切: 2026-12-18\n")
        let budget = try #require(store.ledger?.budgets.first)
        #expect(store.ledger?.schedule(of: budget).entries.map(\.label) == ["発注の締切", "終了"])
        #expect(remaining(store) == 199_500)

        undoManager.undo()
        try await wait { budgets(store) == [Self.old] }
        #expect(memo(Self.old) == nil)
        #expect(store.problem == nil)
        undoManager.redo()
        try await wait { budgets(store) == [Self.new] }
        #expect(memo(Self.new) == "終了: 2027-01-31\n発注の締切: 2026-12-18\n")
    }

    @Test("画面を開いた後にメモがほかで書き換えられたら、名前も変えず、理由を出す")
    func datesChangedElsewhere() async throws {
        let store = try await store()
        var edit = try datedEdit(store)
        edit.name = "基盤"
        edit.schedule?.end = "2027-01-31"
        try Data("ほかで書いた".utf8).write(to: memoFile(Self.old))
        let refusal = await #expect(throws: ChangeRefusal.self) { try await store.save(edit) }
        #expect(refusal?.message.contains("ほかで書き換えられた") == true)
        #expect(memo(Self.old) == "ほかで書いた")
        #expect(budgets(store) == [Self.old])
    }

    @Test("形式の番号を読み取れないフォルダでは、日付も書かない")
    func datesInUnknownFormat() async throws {
        let store = try await store()
        var edit = try datedEdit(store)
        edit.schedule?.end = "2027-01-31"
        try Data("形式: いち\n".utf8).write(to: root.appending(path: "はじめにお読みください.txt"))
        await store.refresh()
        await #expect(throws: ChangeRefusal(message: try #require(LedgerFormat.unreadable.message))) {
            try await store.save(edit)
        }
        #expect(memo(Self.old) == nil)
    }

    @Test("変わる日付を、年度との違いが分かる形で書く")
    func dateLines() throws {
        var draft = try #require(
            ScheduleDraft(memo: .text("開始: 2026-06-01\n報告: 2026-10-30\n締切: 2026-12-18\n")))
        draft.start = ""
        draft.end = "2027-01-31"
        draft.rows[0].date = "2026-11-30"
        draft.rows.remove(at: 1)
        draft.rows.append(.init(label: "納品", date: "2027-01-20"))
        #expect(
            draft.changes.map { $0.text(fiscalYear: FiscalYear(periodName: "2026年度")) } == [
                "開始: 2026-06-01 → 年度の初め", "終了: 年度末 → 2027-01-31", "報告 2026-10-30 → 報告 2026-11-30",
                "納品 2027-01-20 を足す", "締切 2026-12-18 を消す",
            ])
        #expect(draft.changes[1].text(fiscalYear: nil) == "終了: なし → 2027-01-31")
    }
}
