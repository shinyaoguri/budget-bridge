import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、内容の編集と改名を試す
@MainActor @Suite final class EditCaseTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/電球_500円", "10_検討中/工具 800円", "20_発注済", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
        try Data("書類".utf8).write(to: folder("10_検討中/電球_500円").appending(path: "請求書.txt"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func folder(_ path: String) -> URL { root.appending(path: "科研費A_10万円/\(path)") }

    private func store(
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) async throws -> LedgerStore {
        let defaults = TemporaryDefaults()
        let store = LedgerStore(root: root, defaults: defaults, moveFolder: moveFolder)
        store.undoManager = undoManager
        await store.refresh()
        store.selectedCase = Self.bulb
        return store
    }

    private func edit(_ store: LedgerStore, _ body: (inout CaseDraft) -> Void) throws {
        store.updateEdit(try #require(store.edit).id) { body(&$0.draft) }
    }

    /// 検討中にあるフォルダの、ディスク上の名前
    private func names(in stage: String = "10_検討中") throws -> Set<String> {
        Set(
            try FileManager.default.contentsOfDirectory(atPath: folder(stage).path)
                .map(\.precomposedStringWithCanonicalMapping))
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("種別を選んで保存すると、フォルダの名前に残り、種別ごとの額に足される。⌘Z で両方が戻る")
    func saveKind() async throws {
        let store = try await store()
        let rows = {
            store.ledger.flatMap { ledger in
                ledger.budgets.first.flatMap { ledger.kindSpending(of: $0)?.rows }
            }?.map { "\($0.group.name) \($0.yen)" }
        }
        #expect(rows() == [])
        try edit(store) { $0.setKind("旅費", in: .standard) }
        await store.save()
        try await wait { rows() == ["旅費 500", "種別なし 800"] }
        #expect(try names() == ["電球_500円_#旅費", "工具 800円"])
        undoManager.undo()
        try await wait { rows() == [] }
        #expect(try names() == ["電球_500円", "工具 800円"])
    }

    private func chooseKind(_ kind: String?, in store: LedgerStore) async throws {
        await store.chooseKind(kind, in: .standard, for: try #require(store.edit).id)?.value
    }

    @Test("詳細で種別を選ぶと、保存しなくても名前が変わる。⌘Z で戻る")
    func choosesKind() async throws {
        let store = try await store()
        try await chooseKind("旅費", in: store)
        try await wait { store.edit?.card.folderName == "電球_500円_#旅費" }
        #expect(store.edit?.isDirty == false)
        #expect(try names() == ["電球_500円_#旅費", "工具 800円"])
        undoManager.undo()
        try await wait { store.edit?.card.folderName == "電球_500円" }
        #expect(store.edit?.draft.labels == "")
        #expect(try names() == ["電球_500円", "工具 800円"])
    }

    @Test("ほかに保存していない入力があれば、種別だけを保存して入力を残す。⌘Z でも残る")
    func choosesKindWhileEditing() async throws {
        let store = try await store()
        try edit(store) { $0.amount = "600円" }
        try await chooseKind("旅費", in: store)
        try await wait { store.edit?.card.folderName == "電球_500円_#旅費" }
        #expect(try names() == ["電球_500円_#旅費", "工具 800円"])
        #expect(store.edit?.isRenamedElsewhere == false)
        #expect(store.edit?.nameToSave == "電球_600円_#旅費")

        undoManager.undo()
        try await wait { store.edit?.card.folderName == "電球_500円" }
        #expect(store.edit?.nameToSave == "電球_600円")
    }

    @Test("種別を保存できなければ、選んだものを残して知らせ、もう一度保存できる")
    func failsToSaveKind() async throws {
        let fails = Mutex(true)
        let store = try await store { source, destination in
            if fails.withLock({ $0 }) { throw FolderWriteError.notPermitted }
            try FolderWriter.move(source, to: destination)
        }
        try await chooseKind("旅費", in: store)
        #expect(store.problem == FolderWriteError.notPermitted.message(for: .rename))
        #expect(store.edit?.nameToSave == "電球_500円_#旅費")
        #expect(try names() == ["電球_500円", "工具 800円"])
        fails.withLock { $0 = false }
        await store.save()
        try await wait { store.edit?.isDirty == false }
        #expect(try names() == ["電球_500円_#旅費", "工具 800円"])
    }

    @Test("詳細のカレンダーで日付を選ぶと、すぐに名前が変わり、ほかの入力は残る。⌘Z で戻る")
    func choosesDay() async throws {
        let store = try await store()
        try edit(store) { $0.amount = "600円" }
        let id = try #require(store.edit).id
        await store.chooseDay(CalendarDate(year: 2026, month: 12, day: 22), for: id)?.value
        try await wait { store.edit?.card.folderName == "2026-12-22_電球_500円" }
        #expect(try names() == ["2026-12-22_電球_500円", "工具 800円"])
        #expect(store.edit?.nameToSave == "2026-12-22_電球_600円")

        undoManager.undo()
        try await wait { store.edit?.card.folderName == "電球_500円" }
        #expect(try names() == ["電球_500円", "工具 800円"])
        #expect(store.edit?.nameToSave == "電球_600円")
    }

    @Test("種別を選んですぐに別の取引を開いても、確かめずに開き、種別は保存される")
    func choosesKindAndLeaves() async throws {
        let store = try await store()
        let saving = store.chooseKind("旅費", in: .standard, for: try #require(store.edit).id)
        let tool = FolderPath(["科研費A_10万円", "10_検討中", "工具 800円"])
        store.selectedCase = tool
        #expect(store.heldSelection == nil)
        #expect(store.selectedCase == tool)
        await saving?.value
        #expect(try names() == ["電球_500円_#旅費", "工具 800円"])
    }

    @Test("保存すると、中の書類ごと改名し、詳細が付いていく。⌘Z で元の名前に戻る")
    func saveAndUndo() async throws {
        let store = try await store()
        try edit(store) {
            $0.title = "A4/B5 電球"
            $0.amount = "15000円+500円"
        }
        await store.save()
        try await wait { store.edit?.isDirty == false }
        #expect(store.edit?.card.folderName == "A4/B5 電球_15000円+500円")
        #expect(store.edit?.isRenamedElsewhere == false)
        // Finder で `/` と見える文字は、ディスク上では `:`
        #expect(try names() == ["A4:B5 電球_15000円+500円", "工具 800円"])
        #expect(
            try Data(contentsOf: folder("10_検討中/A4:B5 電球_15000円+500円/請求書.txt")) == Data("書類".utf8))
        #expect(undoManager.undoActionName == "取引の名前の変更")

        undoManager.undo()
        try await wait { store.edit?.card.folderName == "電球_500円" }
        #expect(store.edit?.draft.title == "電球")
        #expect(try names() == ["電球_500円", "工具 800円"])

        undoManager.redo()
        try await wait { store.edit?.card.folderName == "A4/B5 電球_15000円+500円" }
    }

    @Test("同じ名前があれば、どちらも変えず、入力を残して知らせる")
    func nameTaken() async throws {
        let store = try await store()
        try FileManager.default.createDirectory(
            at: folder("10_検討中/電球_600円"), withIntermediateDirectories: false)
        try edit(store) { $0.amount = "600円" }
        await store.save()
        #expect(store.problem == FolderWriteError.nameTaken.message(for: .rename))
        #expect(store.edit?.draft.amount == "600円")
        #expect(store.edit?.isSaving == false)
        #expect(!undoManager.canUndo)
        #expect(try names() == ["電球_500円", "電球_600円", "工具 800円"])
    }

    @Test("改名に失敗したら、入力を残して、もう一度保存できる")
    func failure() async throws {
        let fails = Mutex(true)
        let store = try await store { source, destination in
            if fails.withLock({ $0 }) { throw FolderWriteError.notPermitted }
            try FolderWriter.move(source, to: destination)
        }
        try edit(store) { $0.amount = "600円" }
        await store.save()
        #expect(store.problem == FolderWriteError.notPermitted.message(for: .rename))
        #expect(store.edit?.nameToSave == "電球_600円")

        fails.withLock { $0 = false }
        await store.save()
        try await wait { store.edit?.isDirty == false }
        #expect(try names() == ["電球_600円", "工具 800円"])
        #expect(store.problem == nil)
    }

    @Test("編集中にほかで改名されたら、入力を残して知らせ、続けると決めてから保存できる")
    func renamedElsewhere() async throws {
        let store = try await store()
        try edit(store) { $0.amount = "600円" }
        try FileManager.default.moveItem(
            at: folder("10_検討中/電球_500円"), to: folder("20_発注済/電球 白_500円"))
        await store.refresh()
        #expect(store.edit?.isRenamedElsewhere == true)
        #expect(store.edit?.card.folderName == "電球 白_500円")
        #expect(store.edit?.draft.amount == "600円")
        await store.save()
        #expect(try names(in: "20_発注済") == ["電球 白_500円"])

        store.updateEdit(try #require(store.edit).id) { $0.keepDraft() }
        await store.save()
        try await wait { store.edit?.isDirty == false }
        #expect(try names(in: "20_発注済") == ["電球_600円"])
    }

    @Test("ほかの改名にまだ気付かずに保存しても、何も変えずに知らせる")
    func renamedJustBeforeSaving() async throws {
        let store = try await store()
        try edit(store) { $0.amount = "600円" }
        try FileManager.default.moveItem(
            at: folder("10_検討中/電球_500円"), to: folder("10_検討中/電球 白_500円"))
        await store.save()
        #expect(store.problem == FolderWriteError.sourceMissing.message(for: .rename))
        try await wait { store.edit?.isRenamedElsewhere == true }
        #expect(store.edit?.draft.amount == "600円")
        #expect(try names() == ["電球 白_500円", "工具 800円"])
    }

    @Test("編集中に取引が無くなっても、同じ名前の別のフォルダが無ければ入力を残す")
    func removedElsewhere() async throws {
        let store = try await store()
        try edit(store) { $0.amount = "600円" }
        let elsewhere = root.deletingLastPathComponent().appending(path: "外-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: folder("10_検討中/電球_500円"), to: elsewhere)
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        await store.refresh()
        #expect(store.edit?.isMissing == true)
        #expect(store.edit?.draft.amount == "600円")
    }

    @Test("名前が入れ替わっても、開いていたほうのフォルダを追う")
    func swapped() async throws {
        let store = try await store()
        try FileManager.default.moveItem(
            at: folder("10_検討中/電球_500円"), to: folder("20_発注済/電球_500円"))
        try FileManager.default.createDirectory(
            at: folder("10_検討中/電球_500円"), withIntermediateDirectories: false)
        await store.refresh()
        #expect(store.selectedCase == FolderPath(["科研費A_10万円", "20_発注済", "電球_500円"]))
    }

    @Test("「整える」は、内容を変えずに書き方だけを直す")
    func tidy() async throws {
        let store = try await store()
        store.selectedCase = FolderPath(["科研費A_10万円", "10_検討中", "工具 800円"])
        await store.tidy()
        try await wait { store.edit?.card.folderName == "工具_800円" }
        #expect(try names() == ["電球_500円", "工具_800円"])
        #expect(undoManager.canUndo)
        #expect(store.edit?.tidiedName == nil)
    }

    @Test("保存していない入力があれば、確かめるまで別の取引を開かない")
    func holdsSelection() async throws {
        let store = try await store()
        let tool = FolderPath(["科研費A_10万円", "10_検討中", "工具 800円"])
        try edit(store) { $0.amount = "600円" }
        store.selectedCase = tool
        #expect(store.selectedCase == Self.bulb)
        #expect(store.heldSelection == HeldSelection(item: tool))

        store.keepEditing()
        #expect(store.edit?.draft.amount == "600円")
        store.selectedCase = tool
        store.discardAndSelect()
        #expect(store.selectedCase == tool)
        #expect(store.heldSelection == nil)
    }

    @Test("前に開いていた取引への入力が遅れて届いても、今の取引に混ぜない")
    func ignoresLateInput() async throws {
        let store = try await store()
        let old = try #require(store.edit).id
        store.selectedCase = FolderPath(["科研費A_10万円", "10_検討中", "工具 800円"])
        store.updateEdit(old) { $0.draft.title = "電球 白" }
        #expect(store.edit?.draft.title == "工具")
    }
}
