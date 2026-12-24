import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、対象外にする操作を試す
@MainActor @Suite final class ExcludeFolderTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let catalogs = FolderPath(["科研費A_10万円", "20_発注済", "カタログ集"])
    private static let listFile = FolderPath(["はじめにお読みください.txt"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["20_発注済/カタログ集", "20_発注済/電球_500円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "ExcludeFolderTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults, scan: scan)
        store.undoManager = undoManager
        await store.choose(root)
        return store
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

    @Test("対象外にすると一覧と残額から消え、取り消すと戻る")
    func excludeAndUndo() async throws {
        let store = try await store()
        #expect(isIncomplete(store) == true)
        await store.setExcluded(true, Self.catalogs)
        try await wait { titles(store) == ["電球"] }
        #expect(store.exclusions == [Self.catalogs])
        #expect(isIncomplete(store) == false)

        undoManager.undo()
        try await wait { titles(store) == ["カタログ集", "電球"] }
        #expect(store.exclusions == [])
        undoManager.redo()
        try await wait { titles(store) == ["電球"] }
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "科研費A_10万円/20_発注済/カタログ集").path))
    }

    @Test("一覧に書けなければ、理由を出して何も変えない")
    func failure() async throws {
        let store = try await store()
        await store.setExcluded(true, FolderPath(["a > b"]))
        #expect(store.problem?.contains("対象外にしませんでした") == true)
        #expect(!undoManager.canUndo)
    }

    @Test("一覧を読めなくなったら、前の一覧を使う。前も無ければ、混ざっているかもしれないと知らせる")
    func unreadableList() async throws {
        try FolderWriter.setExcluded(true, Self.catalogs, in: root)
        let isReadable = Mutex(true)
        let scan: LedgerStore.Scan = { url, fetching in
            let found = try FolderScanner.scan(url, fetching: fetching)
            return FolderScan(
                root: found.root, urls: found.urls, identifiers: found.identifiers,
                exclusions: isReadable.withLock { $0 } ? found.exclusions : nil)
        }
        let before = try await store(scan: scan)
        isReadable.withLock { $0 = false }
        await before.refresh()
        #expect(titles(before) == ["電球"])
        #expect(before.ledger?.unread == [])

        let first = try await store(scan: scan)
        #expect(titles(first) == ["カタログ集", "電球"])
        #expect(first.ledger?.unread == [Self.listFile])

        isReadable.withLock { $0 = true }
        await first.refresh()
        #expect(titles(first) == ["電球"])
        #expect(first.ledger?.unread == [])
    }

    @Test("手元に無い一覧は、取得して読む")
    func fetchesList() async throws {
        try FolderWriter.setExcluded(true, Self.catalogs, in: root)
        let store = try await store { url, fetching in
            let found = try FolderScanner.scan(url, fetching: true)
            return FolderScan(
                root: found.root, urls: found.urls, exclusions: fetching ? found.exclusions : nil)
        }
        #expect(titles(store) == ["電球"])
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

    @Test("場所が見つからない対象外を示す。まだ読めていない場所の中なら、無いとは言わない")
    func missing() {
        let paths = ["ある", "無い", "2025年度"].map { FolderPath([$0, "カタログ集"]) }
        let notices = Notices(
            ledger: Self.ledger, scope: FolderPath(), exclusions: paths,
            exists: { $0.components.first == "ある" })
        #expect(notices.excluded.map { $0.message != nil } == [false, true, false])
        #expect(notices.excluded.allSatisfy { $0.action == .include })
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

    @Test("一覧を読めていないことは、どの予算を見ていても出す")
    func unreadList() {
        var ledger = Self.ledger
        ledger.unread.append(FolderPath([ExclusionList.fileName]))
        let notices = Notices(ledger: ledger, scope: FolderPath(["科研費A_10万円"]))
        #expect(notices.unread.count == 1)
        #expect(notices.unread.first?.message != nil)
    }
}
