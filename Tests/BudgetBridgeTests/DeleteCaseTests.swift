import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、案件の削除を試す
@MainActor @Suite final class DeleteCaseTests {
    private let base: URL
    private let root: URL
    private let bin: URL
    private let undoManager = UndoManager()
    private static let budget = FolderPath(["科研費A_10万円"])
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private static let desk = FolderPath(["科研費A_10万円", "10_検討中", "机_800円"])

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        bin = base.appending(path: "ゴミ箱")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for path in ["10_検討中/電球_500円/控え", "10_検討中/机_800円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
        let bulb = root.appending(path: "科研費A_10万円/10_検討中/電球_500円")
        try Data("請求書".utf8).write(to: bulb.appending(path: "請求書.pdf"))
        try Data("購入先: 見本商店\n".utf8).write(to: bulb.appending(path: Memo.fileName))
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func store(trash: LedgerStore.Trash? = nil) async throws -> LedgerStore {
        let bin = bin
        let store = LedgerStore(
            root: root, defaults: TemporaryDefaults(),
            trash: trash ?? {
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent))
            })
        store.undoManager = undoManager
        await store.refresh()
        store.budgetSelection = .budget(Self.budget)
        return store
    }

    private func card(_ path: FolderPath, in store: LedgerStore) throws -> LocatedCase {
        try #require(store.ledger?.cards.first { $0.id == path })
    }

    private func contents(of folder: URL) throws -> Set<String> {
        Set(
            try FileManager.default.subpathsOfDirectory(atPath: folder.path)
                .map(\.precomposedStringWithCanonicalMapping))
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("書類やメモごとゴミ箱へ移し、ほかの案件に触れない。残額に戻り、確認が必要なものは出ない")
    func delete() async throws {
        let store = try await store()
        store.selection.add([Self.bulb])
        #expect(await store.delete(try card(Self.bulb, in: store)))
        try await wait { store.ledger?.cards.map(\.id) == [Self.desk] }
        #expect(store.problem == nil)
        #expect(store.selection.isEmpty)
        #expect(store.budgetSelection == .budget(Self.budget))
        let ledger = try #require(store.ledger)
        #expect(ledger.balance(of: ledger.budgets[0])?.remaining == 99_200)
        #expect(ledger.reviews.isEmpty)
        #expect(
            try contents(of: bin) == ["電球_500円", "電球_500円/控え", "電球_500円/請求書.pdf", "電球_500円/メモ.txt"])
        #expect(
            try contents(of: root) == [
                "科研費A_10万円", "科研費A_10万円/10_検討中", "科研費A_10万円/10_検討中/机_800円", "科研費A_10万円/20_発注済",
            ])
    }

    @Test("開いている案件を削除したら、保存していない入力があっても詳細を閉じる")
    func closesDetail() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "蛍光灯" }
        #expect(store.openedCase?.hasUnsavedInput == true)
        #expect(await store.delete(try card(Self.bulb, in: store)))
        try await wait { store.ledger?.cards.map(\.id) == [Self.desk] }
        #expect(store.edit == nil)
        #expect(store.heldSelection == nil)
    }

    @Test("ほかの案件に入力の途中なら、その詳細と入力を残す")
    func keepsOtherInput() async throws {
        let store = try await store()
        store.selectedCase = Self.desk
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "椅子" }
        #expect(await store.delete(try card(Self.bulb, in: store)))
        #expect(store.shownEdit?.card.id == Self.desk)
        #expect(store.edit?.draft.title == "椅子")
    }

    @Test("削除した後の ⌘Z で、その前の変更を戻さない")
    func forgetsUndo() async throws {
        let store = try await store()
        await store.move(Self.desk, to: StageName(name: "発注済"))
        #expect(undoManager.canUndo)
        try await wait { store.ledger?.cards.contains { $0.id == Self.desk } == false }
        #expect(await store.delete(try card(Self.bulb, in: store)))
        #expect(!undoManager.canUndo && !undoManager.canRedo)
    }

    @Test("ゴミ箱の使えない場所では、完全に消さずに理由を出す。入力も、前の変更の取り消しも残る")
    func withoutTrash() async throws {
        let store = try await store { _ in
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "ゴミ箱がありません"])
        }
        await store.move(Self.desk, to: StageName(name: "発注済"))
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "蛍光灯" }
        let before = try contents(of: root)
        #expect(await store.delete(try card(Self.bulb, in: store)) == false)
        #expect(store.problem == "案件を削除しませんでした: ゴミ箱がありません")
        #expect(try contents(of: root) == before)
        #expect(store.edit?.draft.title == "蛍光灯")
        #expect(undoManager.canUndo)
    }

    @Test("ほかで動かされていたら、そう知らせる")
    func missing() async throws {
        let store = try await store()
        let target = try card(Self.bulb, in: store)
        let moved = root.appending(path: "科研費A_10万円/20_発注済/電球_500円")
        try FileManager.default.moveItem(
            at: root.appending(path: "科研費A_10万円/10_検討中/電球_500円"), to: moved)
        #expect(await store.delete(target) == false)
        #expect(store.problem?.hasPrefix("案件のフォルダが見つからないので、案件を削除しませんでした") == true)
        #expect(FileManager.default.fileExists(atPath: moved.path))
    }

    @Test("形式の番号を読み取れなければ、削除しない")
    func unreadableFormat() async throws {
        try Data("形式: いち\n".utf8).write(to: root.appending(path: LedgerFormat.fileName))
        let store = try await store()
        let before = try contents(of: root)
        #expect(await store.delete(try card(Self.bulb, in: store)) == false)
        #expect(store.problem == LedgerFormat.unreadable.message)
        #expect(try contents(of: root) == before)
    }
}

/// 案件を削除する前の警告
@Suite struct CaseDeletionWarningTests {
    private func warning(
        _ stage: String, _ name: String, budget: String = "科研費A_10万円", hasUnsavedInput: Bool = false,
        _ amounts: AmountDisplay = .shown
    ) throws -> CaseDeletionWarning {
        let stages: [FolderNode] = [
            .folder(stage, [.folder(name)]), .folder("80_完了", [.folder("机_800円")]),
        ]
        let period = FolderNode.folder("2026年度", [.folder(budget, stages)])
        let ledger = Ledger.read(root: .folder("研究費", [period]))
        let card = try #require(ledger.cards.first { $0.folderName == name })
        return CaseDeletionWarning(card, in: ledger, hasUnsavedInput: hasUnsavedInput, amounts)
    }

    @Test("どの案件か、書類も一緒なこと、残額の変わり方、戻し方を出す")
    func deducted() throws {
        let warning = try warning("20_発注済", "電球_500円")
        #expect(warning.title == "「電球_500円」をゴミ箱に入れますか？")
        #expect(
            warning.message == """
                2026年度・科研費Aの「発注済」にある案件のフォルダを、中の書類やメモなどすべてと一緒に、ゴミ箱へ移します。
                残額から引いている 500円が戻り、残りは 99,200円になります。
                ⌘Z では戻せません。戻すときは、Finder でゴミ箱から戻します。
                """)
    }

    @Test("残額から引いていなければ、変わらないと伝える", arguments: [("10_(検討中)", "電球_500円"), ("20_発注済", "電球")])
    func notDeducted(stage: String, name: String) throws {
        let message = try warning(stage, name).message
        #expect(message.contains("残額は変わりません"))
        #expect(!message.contains("戻り、"))
    }

    @Test("予算に金額が無ければ、残額に触れない")
    func withoutBudgetAmount() throws {
        #expect(!(try warning("20_発注済", "電球_500円", budget: "科研費A").message.contains("残額")))
    }

    @Test("保存していない入力があるときだけ、無くなると伝える")
    func unsavedInput() throws {
        #expect(try warning("20_発注済", "電球_500円", hasUnsavedInput: true).message.contains("まだ保存していない内容"))
        #expect(!(try warning("20_発注済", "電球_500円").message.contains("まだ保存していない内容")))
    }

    @Test("金額を隠していれば、名前と残額の金額も隠す")
    func hidden() throws {
        let warning = try warning("20_発注済", "電球_500円", .hidden)
        #expect(!warning.title.contains("500"))
        #expect(warning.message.contains("残りは ****円になります"))
        #expect(!warning.message.contains("500") && !warning.message.contains("99,200"))
    }
}
