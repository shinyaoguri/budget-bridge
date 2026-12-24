import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、予算の削除を試す
@MainActor @Suite final class DeleteBudgetTests {
    private let base: URL
    private let root: URL
    private let bin: URL
    private let undoManager = UndoManager()
    private static let a = FolderPath(["2026年度", "科研費A_10万円"])
    private static let b = FolderPath(["2026年度", "科研費B_10万円"])
    private static let item = FolderPath(["2026年度", "科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        bin = base.appending(path: "ゴミ箱")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for path in [
            "科研費A_10万円/10_検討中/電球_500円", "科研費A_10万円/20_発注済", "科研費B_10万円/10_検討中/机_800円", "科研費B_10万円/20_発注済",
        ] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/\(path)"), withIntermediateDirectories: true)
        }
        try Data("控え".utf8).write(to: root.appending(path: "2026年度/科研費A_10万円/20_発注済/_控え.pdf"))
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func store(trash: LedgerStore.Trash? = nil) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "DeleteBudgetTests-\(UUID().uuidString)"))
        let bin = bin
        let store = LedgerStore(
            defaults: defaults,
            trash: trash ?? {
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent))
            })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func budget(_ path: FolderPath, in store: LedgerStore) throws -> Budget {
        try #require(store.ledger?.budgets.first { $0.path == path })
    }

    private func contents(of folder: URL) throws -> Set<String> {
        Set(
            try FileManager.default.subpathsOfDirectory(atPath: folder.path)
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

    @Test("案件や書類ごとゴミ箱へ移し、ほかの予算に触れない。選んでいたら「すべての予算」に戻る")
    func delete() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.a)
        #expect(await store.delete(try budget(Self.a, in: store)))
        try await wait { budgets(store) == [Self.b] }
        #expect(store.problem == nil)
        #expect(store.budgetSelection == .all)
        #expect(
            try contents(of: bin) == [
                "科研費A_10万円", "科研費A_10万円/10_検討中", "科研費A_10万円/10_検討中/電球_500円", "科研費A_10万円/20_発注済",
                "科研費A_10万円/20_発注済/_控え.pdf",
            ])
        #expect(
            try contents(of: root) == [
                "2026年度", "2026年度/科研費B_10万円", "2026年度/科研費B_10万円/10_検討中",
                "2026年度/科研費B_10万円/10_検討中/机_800円", "2026年度/科研費B_10万円/20_発注済",
            ])
    }

    @Test("ほかの予算を選んでいれば、そのまま見せる")
    func keepsSelection() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.b)
        #expect(await store.delete(try budget(Self.a, in: store)))
        #expect(store.budgetSelection == .budget(Self.b))
    }

    @Test("削除した後の ⌘Z で、その前の変更を戻さない")
    func forgetsUndo() async throws {
        let store = try await store()
        await store.move(
            FolderPath(Self.b.components + ["10_検討中", "机_800円"]), to: Board.Column.ID(name: "発注済"))
        #expect(undoManager.canUndo)
        #expect(await store.delete(try budget(Self.a, in: store)))
        #expect(!undoManager.canUndo && !undoManager.canRedo)
    }

    @Test("ゴミ箱へ移せなければ、何も変えずに理由を出す。前の変更は取り消せるまま")
    func refused() async throws {
        let store = try await store { _ in throw POSIXError(.EPERM) }
        store.budgetSelection = .budget(Self.a)
        await store.move(Self.item, to: Board.Column.ID(name: "発注済"))
        let before = try contents(of: root)
        #expect(await store.delete(try budget(Self.a, in: store)) == false)
        #expect(store.problem == "変更する権限が無いので、予算を削除しませんでした")
        #expect(try contents(of: root) == before)
        #expect(store.budgetSelection == .budget(Self.a))
        #expect(undoManager.canUndo)
    }

    @Test("ほかで動かされていたら、そう知らせる")
    func missing() async throws {
        let store = try await store()
        let target = try budget(Self.a, in: store)
        let moved = root.appending(path: "2026年度/科研費C_10万円")
        try FileManager.default.moveItem(at: root.appending(path: "2026年度/科研費A_10万円"), to: moved)
        #expect(await store.delete(target) == false)
        #expect(store.problem?.hasPrefix("予算のフォルダが見つからないので、予算を削除しませんでした") == true)
        #expect(FileManager.default.fileExists(atPath: moved.path))
    }

    @Test("形式の番号を読み取れなければ、削除しない")
    func unreadableFormat() async throws {
        try Data("形式: いち\n".utf8).write(to: root.appending(path: LedgerFormat.fileName))
        let store = try await store()
        let before = try contents(of: root)
        #expect(await store.delete(try budget(Self.a, in: store)) == false)
        #expect(store.problem == LedgerFormat.unreadable.message)
        #expect(try contents(of: root) == before)
    }

    @Test("ルート自身が予算なら、削除しない")
    func root() async throws {
        let store = try await store()
        await store.choose(root.appending(path: "2026年度/科研費A_10万円"))
        #expect(await store.delete(try budget(FolderPath(), in: store)) == false)
        #expect(try contents(of: bin).isEmpty)
    }
}

/// 予算のメニューに出す項目と、削除の警告
@Suite struct BudgetCommandTests {
    private static let stages: [FolderNode] = [
        .folder("10_検討中", [.folder("電球_500円"), .folder("机_800円")]), .folder("20_発注済"),
    ]

    private func budget(_ root: FolderNode) throws -> Budget {
        try #require(Ledger.read(root: root).budgets.first)
    }

    @Test("金額の無い予算に残額の設定を出さず、ルート自身が予算なら名前の変更と削除を出さない")
    func groups() throws {
        let normal = try budget(.folder("研究費", [.folder("科研費A_10万円", Self.stages)]))
        #expect(BudgetCommand.groups(for: normal, among: [normal]) == [[.edit, .stageRules], [.delete]])
        let withoutAmount = try budget(.folder("研究費", [.folder("科研費A", Self.stages)]))
        #expect(BudgetCommand.groups(for: withoutAmount, among: [withoutAmount]) == [[.edit], [.delete]])
        let root = try budget(.folder("科研費A_10万円", Self.stages))
        #expect(BudgetCommand.groups(for: root, among: [root]) == [[.stageRules]])
        let bare = try budget(.folder("科研費A", Self.stages))
        #expect(BudgetCommand.groups(for: bare, among: [bare]).isEmpty)
    }

    @Test("端の予算には、動けない向きを出さない")
    func moves() throws {
        let budgets = Ledger.read(
            root: .folder("研究費", ["A", "B", "C"].map { .folder("\($0)_10万円", Self.stages) })
        ).budgets
        try #require(budgets.count == 3)
        let moves = budgets.map { budget in
            BudgetCommand.groups(for: budget, among: budgets).flatMap(\.self)
                .filter { [.moveUp, .moveDown].contains($0) }
        }
        #expect(moves == [[.moveDown], [.moveUp, .moveDown], [.moveUp]])
    }

    @Test("警告に、中の別の予算も含めた案件の数を出す。似た名前の予算は数えない")
    func warning() throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("科研費A_10万円", Self.stages + [.folder("分担_1万円", Self.stages)]),
                    .folder("科研費A_10万円_控え", Self.stages),
                ]))
        let target = try #require(ledger.budgets.first { $0.path == FolderPath(["科研費A_10万円"]) })
        let warning = BudgetDeletionWarning(target, in: ledger)
        #expect(warning.title == "「科研費A」をゴミ箱に入れますか？")
        #expect(warning.message.contains("案件 4 件"))
        #expect(warning.message.contains("⌘Z では戻せません"))
        #expect(!warning.message.contains("まだ読めていない"))
    }

    @Test("案件が無ければ件数を出さず、読めていないフォルダがあれば、そう伝える")
    func warningWithoutCases() throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費", [.folder("科研費A_10万円", [.folder("10_検討中"), .unreadFolder("20_発注済")])]))
        let message = BudgetDeletionWarning(try #require(ledger.budgets.first), in: ledger).message
        #expect(!message.contains("0 件"))
        #expect(message.contains("まだ読めていないフォルダがある"))
    }
}
