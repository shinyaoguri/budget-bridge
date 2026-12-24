import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、対象外にする操作を試す
@MainActor @Suite final class ExcludeFolderTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let catalogs = FolderPath(["科研費A_10万円", "20_発注済", "カタログ集"])
    private static let marked = FolderPath(["科研費A_10万円", "20_発注済", "_カタログ集"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["20_発注済/カタログ集", "20_発注済/電球_500円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "ExcludeFolderTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func exists(_ path: FolderPath) -> Bool {
        FileManager.default.fileExists(
            atPath: root.appending(path: path.components.joined(separator: "/")).path)
    }

    private func titles(_ store: LedgerStore) -> [String] {
        store.ledger?.budgets.flatMap(\.cases).map(\.name.title).sorted() ?? []
    }

    private func isIncomplete(_ store: LedgerStore) -> Bool? {
        store.ledger.flatMap { $0.balance(of: $0.budgets[0])?.isIncomplete }
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("対象外にすると名前に印が付いて一覧と残額から消え、取り消すと戻る")
    func excludeAndUndo() async throws {
        let store = try await store()
        #expect(isIncomplete(store) == true)
        await store.setExcluded(true, Self.catalogs)
        try await wait { titles(store) == ["電球"] }
        #expect(store.ledger?.excluded == [Self.marked])
        #expect(isIncomplete(store) == false)
        #expect(exists(Self.marked) && !exists(Self.catalogs))
        #expect(undoManager.undoActionName == "対象外の変更")

        undoManager.undo()
        try await wait { titles(store) == ["カタログ集", "電球"] }
        #expect(store.ledger?.excluded == [])
        undoManager.redo()
        try await wait { titles(store) == ["電球"] }

        await store.setExcluded(false, Self.marked)
        try await wait { titles(store) == ["カタログ集", "電球"] }
        #expect(exists(Self.catalogs))
    }

    @Test("書類も対象外にでき、開いている案件は印が付いても入力を失わない")
    func documentAndOpenCase() async throws {
        let pdf = FolderPath(["科研費A_10万円", "20_発注済", "_控え.pdf"])
        try Data("x".utf8).write(to: root.appending(path: "科研費A_10万円/20_発注済/_控え.pdf"))
        let store = try await store()
        await store.setExcluded(false, pdf)
        try await wait { store.ledger?.reviews.map(\.reason) == [.looseDocument] }

        store.selectedCase = Self.catalogs
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "見本帳" }
        await store.setExcluded(true, Self.catalogs)
        try await wait { store.edit?.isMissing == true }
        undoManager.undo()
        try await wait { store.edit?.isMissing == false }
        #expect(store.edit?.draft.title == "見本帳")
    }

    @Test("同じ名前があるか、見つからなければ、理由を出して何も変えない")
    func failure() async throws {
        let store = try await store()
        try FileManager.default.createDirectory(
            at: root.appending(path: "科研費A_10万円/20_発注済/_カタログ集"), withIntermediateDirectories: false)
        await store.setExcluded(true, Self.catalogs)
        #expect(store.problem == FolderWriteError.nameTaken.message(for: .exclude))
        #expect(exists(Self.catalogs))
        await store.setExcluded(true, FolderPath(["無い"]))
        #expect(store.problem == FolderWriteError.sourceMissing.message(for: .exclude))
        #expect(!undoManager.canUndo)
    }

    @Test("上のフォルダを改名しても、対象外のままになる")
    func survivesRename() async throws {
        let store = try await store()
        await store.setExcluded(true, Self.catalogs)
        try FileManager.default.moveItem(
            at: root.appending(path: "科研費A_10万円"), to: root.appending(path: "基盤_10万円"))
        let new = FolderPath(["基盤_10万円"])
        try await wait {
            Task { await store.refresh() }
            return store.ledger?.budgets.map(\.path) == [new]
        }
        #expect(titles(store) == ["電球"])
        #expect(store.ledger?.excluded == [FolderPath(new.components + ["20_発注済", "_カタログ集"])])
    }
}

@Suite struct ExclusionNoticeTests {
    private static let ledger: Ledger = {
        var ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("科研費A_10万円", [.folder("20_発注済", [.folder("工具_800")]), .folder("30_受取済")]),
                    .folder("写真"),
                ]), rules: [FolderPath(["科研費A_10万円"]): BalanceRules(text: "見積中: 引かない")])
        ledger.unread = [FolderPath(["2025年度"])]
        return ledger
    }()

    @Test("見ている範囲の対象外だけを出す。印を外すと名前が無くなるものは、対象に戻せない")
    func excluded() {
        var ledger = Self.ledger
        ledger.excluded = [["科研費A_10万円", "_写真"], ["科研費A_10万円", "_"], ["_控え"]].map { FolderPath($0) }
        let notices = Notices(ledger: ledger, scope: FolderPath(["科研費A_10万円"]))
        #expect(notices.excluded.map(\.action) == [.include, nil])
        #expect(Notices(ledger: ledger, scope: FolderPath()).excluded.count == 3)
    }

    @Test("対象外にできるのは、名前や置き場所についての知らせだけ")
    func actions() {
        let notices = Notices(ledger: Self.ledger, scope: FolderPath())
        #expect(notices.others.map(\.action) == [.exclude])
        let actions = Dictionary(
            uniqueKeysWithValues: notices.reviews.map { ($0.path.name ?? "", $0.action) })
        #expect(actions["工具_800"] == .exclude)
        // 設定に書かれた段階が無いことは、対象外にしても片付かない
        #expect(actions["残額の計算.txt"] == .some(nil))
    }

    @Test("残額に数えていない案件も対象外にできる。まだ読めていない段階はできない")
    func uncountedActions() {
        let ledger = Ledger.read(
            root: .folder("科研費A_10万円", [.folder("20_発注済", [.folder("見本")]), .unreadFolder("80_完了")]))
        let rows = Notices(ledger: ledger, scope: FolderPath()).uncounted
        let actions = Dictionary(uniqueKeysWithValues: rows.map { ($0.path.name ?? "", $0.action) })
        #expect(actions == ["見本": .exclude, "80_完了": nil])
    }
}
