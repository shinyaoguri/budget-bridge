import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、新しい案件の作成を試す
@MainActor @Suite final class CreateCaseTests {
    private let root: URL
    /// ゴミ箱の代わり
    private let bin: URL
    private let undoManager = UndoManager()
    private static let stage = ["科研費A_10万円", "10_検討中"]
    private static let bulb = FolderPath(stage + ["電球_500円"])
    private static let desk = FolderPath(stage + ["机_700円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        bin = root.appending(path: ".bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for path in ["10_検討中/電球_500円", "20_発注済", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store() async throws -> LedgerStore {
        let defaults = TemporaryDefaults()
        let bin = bin
        let store = LedgerStore(
            root: root, defaults: defaults,
            trash: {
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent))
            })
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    private func newCase(_ store: LedgerStore, title: String = "机", amount: String = "700円") throws -> NewCase
    {
        var new = NewCase(in: try #require(store.ledger))
        new.draft.title = title
        new.draft.amount = amount
        return new
    }

    private func names() throws -> Set<String> {
        Set(
            try FileManager.default.contentsOfDirectory(
                atPath: root.appending(path: "科研費A_10万円/10_検討中").path
            )
            .map(\.precomposedStringWithCanonicalMapping))
    }

    private func shown(_ store: LedgerStore) -> Set<String> {
        Set(store.ledger?.cards.map(\.folderName) ?? [])
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("作ると、フォルダができて詳細が開く。⌘Z で消え、やり直すとまたできる")
    func createAndUndo() async throws {
        let store = try await store()
        try await store.create(newCase(store))
        try await wait { store.selectedCase == Self.desk }
        #expect(try names() == ["電球_500円", "机_700円"])
        #expect(store.problem == nil)
        #expect(undoManager.undoActionName == "案件の作成")

        undoManager.undo()
        try await wait { shown(store) == ["電球_500円"] }
        #expect(try names() == ["電球_500円"])
        #expect(undoManager.redoActionName == "案件の作成")

        undoManager.redo()
        try await wait { shown(store) == ["電球_500円", "机_700円"] }
        #expect(try names() == ["電球_500円", "机_700円"])
    }

    @Test("作った後に書類が入っていれば、取り消さずに残して知らせる")
    func undoWithDocument() async throws {
        let store = try await store()
        try await store.create(newCase(store))
        try await wait { store.selectedCase == Self.desk }
        let document = root.appending(path: "科研費A_10万円/10_検討中/机_700円/請求書.pdf")
        try Data("書類".utf8).write(to: document)

        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .uncreate))
        #expect(try Data(contentsOf: document) == Data("書類".utf8))
        try await wait { !undoManager.canRedo }
    }

    @Test("Finder で開いて .DS_Store ができただけなら、作成を取り消せて、ゴミ箱へ移る")
    func undoAfterOpeningInFinder() async throws {
        let store = try await store()
        try await store.create(newCase(store))
        try await wait { store.selectedCase == Self.desk }
        try Data("Finder".utf8).write(to: root.appending(path: "科研費A_10万円/10_検討中/机_700円/.DS_Store"))

        undoManager.undo()
        try await wait { store.problem != nil || shown(store) == ["電球_500円"] }
        #expect(store.problem == nil)
        #expect(try names() == ["電球_500円"])
        #expect(FileManager.default.fileExists(atPath: bin.appending(path: "机_700円/.DS_Store").path))
    }

    @Test("作った後に改名しても、順に取り消せる")
    func undoAfterRename() async throws {
        let store = try await store()
        try await store.create(newCase(store))
        try await wait { store.selectedCase == Self.desk }
        // 操作ごとに分けて取り消せるように、記録が閉じるのを待つ
        try await wait { undoManager.groupingLevel == 0 }
        store.updateEdit(try #require(store.edit).id) { $0.draft.amount = "900円" }
        await store.save()
        try await wait { shown(store) == ["電球_500円", "机_900円"] }

        undoManager.undo()
        if undoManager.canUndo { undoManager.undo() }
        try await wait { shown(store) == ["電球_500円"] }
        #expect(store.problem == nil)
    }

    @Test("読み込んだ後に、ほかで同じ名前が作られていれば、作らずに知らせる")
    func createdElsewhere() async throws {
        let store = try await store()
        let new = try newCase(store)
        let taken = root.appending(path: "科研費A_10万円/10_検討中/机_700円")
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: false)
        await #expect(throws: ChangeRefusal(message: FolderWriteError.nameTaken.message(for: .create))) {
            try await store.create(new)
        }
        #expect(!undoManager.canUndo)
        // 読み直した後は、案を出せる
        try await wait { shown(store).contains("机_700円") }
        #expect(new.suggestedTitle(in: try #require(store.ledger)) == "机 2")
    }

    @Test("作れない内容なら、何も変えずに理由を残す")
    func refused() async throws {
        let store = try await store()
        await #expect(throws: ChangeRefusal(message: NewCaseProblem.nameTaken(Self.bulb).message)) {
            try await store.create(newCase(store, title: "電球", amount: "500円"))
        }
        #expect(try names() == ["電球_500円"])
        #expect(!undoManager.canUndo)
    }

    private var deskMemo: URL { root.appending(path: "科研費A_10万円/10_検討中/机_700円/メモ.txt") }

    @Test(
        "請求書番号をメモに書く。ひな形があれば、その中の項目に入れる。⌘Z で消える",
        arguments: [
            (nil, "請求書番号: 0001\n"),
            ("請求書番号:\r\n購入先: \r\n\r\n文\r\n", "請求書番号:0001\r\n購入先: \r\n\r\n文\r\n"),
            ("購入先: \n\n文", "購入先: \n請求書番号: 0001\n\n文"),
        ] as [(String?, String)])
    func invoiceNumber(template: String?, memo: String) async throws {
        if let template {
            try Data(template.utf8).write(to: root.appending(path: Memo.templateFileName))
        }
        let store = try await store()
        await store.readTemplate()
        var new = try newCase(store)
        new.invoiceNumber = " 0001 "
        try await store.create(new)
        #expect(store.problem == nil)
        #expect(try Data(contentsOf: deskMemo) == Data(memo.utf8))
        try await wait { store.selectedCase == Self.desk }

        undoManager.undo()
        try await wait { shown(store) == ["電球_500円"] }
        #expect(try names() == ["電球_500円"])
        #expect(store.problem == nil)
    }

    @Test("ひな形が UTF-8 でなければ、壊さずにそのまま入れ、番号を書いていないことを知らせる")
    func invoiceNumberWithUnsupportedTemplate() async throws {
        let template = try #require("購入先: ".data(using: .shiftJIS))
        try template.write(to: root.appending(path: Memo.templateFileName))
        let store = try await store()
        await store.readTemplate()
        var new = try newCase(store)
        new.invoiceNumber = "0001"
        let notices = try await store.create(new)
        #expect(try Data(contentsOf: deskMemo) == template)
        #expect(notices.count == 1)
        #expect(notices.first?.contains("請求書番号をメモに書いていません") == true)
    }

    @Test("別の案件に入力の途中なら、作っても詳細を切り替えない")
    func keepsEditing() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.amount = "600円" }
        try await store.create(newCase(store))
        try await wait { shown(store).contains("机_700円") }
        #expect(store.selectedCase == Self.bulb)
        #expect(store.edit?.draft.amount == "600円")
        #expect(store.heldSelection == nil)
    }
}
