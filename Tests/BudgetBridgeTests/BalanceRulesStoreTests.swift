import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、残額から引く段階を変える操作を試す
@MainActor @Suite final class BalanceRulesStoreTests {
    private let root: URL
    private let undoManager = UndoManager()
    private var file: URL { root.appending(path: "科研費A_10万円/残額の計算.txt") }
    private static let filePath = FolderPath(["科研費A_10万円", "残額の計算.txt"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/机_3000円", "20_発注済/電球_500円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "BalanceRulesStoreTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults, scan: scan)
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func budget(_ store: LedgerStore) throws -> Budget { try #require(store.ledger?.budgets.first) }

    private func remaining(_ store: LedgerStore) -> Int? {
        store.ledger.flatMap { $0.balance(of: $0.budgets[0])?.remaining }
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// 本物を読んだ結果から、設定だけを読めなかったことにする
    private nonisolated static func hidingRules(_ found: FolderScan) -> FolderScan {
        FolderScan(
            root: found.root, urls: found.urls, identifiers: found.identifiers, exclusions: found.exclusions,
            unreadRules: Set(found.rules.keys))
    }

    @Test("引く段階を変えると残額が変わり、取り消しとやり直しができる")
    func changeAndUndo() async throws {
        let store = try await store()
        #expect(remaining(store) == 96_500)
        #expect(await store.setDeducts(false, stage: "発注済", in: try budget(store)))
        try await wait { remaining(store) == 97_000 }
        undoManager.undo()
        try await wait { remaining(store) == 96_500 }
        undoManager.redo()
        try await wait { remaining(store) == 97_000 }
    }

    @Test("引くことに戻すと、行を残さない")
    func deductAgain() async throws {
        let store = try await store()
        await store.setDeducts(false, stage: "検討中", in: try budget(store))
        try await wait { remaining(store) == 99_500 }
        #expect(try String(contentsOf: file, encoding: .utf8).hasPrefix("検討中: 引かない\n"))
        await store.setDeducts(true, stage: "検討中", in: try budget(store))
        try await wait { remaining(store) == 96_500 }
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("検討中"))
    }

    @Test("見つからない段階の行を消し、取り消せる")
    func removeMissing() async throws {
        try Data("発注済: 引かない\n見積中: 引かない\n".utf8).write(to: file)
        let store = try await store()
        #expect(store.ledger?.reviews.map(\.path) == [Self.filePath])
        await store.removeRule(for: "見積中", in: try budget(store))
        try await wait { store.ledger?.reviews.isEmpty == true }
        #expect(remaining(store) == 97_000)
        undoManager.undo()
        try await wait { store.ledger?.reviews.map(\.path) == [Self.filePath] }
    }

    @Test("書き換えられなければ、理由を出して取り消しにも残さない")
    func failure() async throws {
        let store = try await store()
        let budget = try budget(store)
        try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円"))
        #expect(await !store.setDeducts(false, stage: "発注済", in: budget))
        #expect(store.problem?.contains("残額から引く段階を変えませんでした") == true)
        #expect(!undoManager.canUndo)
    }

    @Test("読めなくなったら、前の設定を使う。前も無ければ、不完全にして知らせる")
    func unreadable() async throws {
        try Data("発注済: 引かない\n".utf8).write(to: file)
        let isReadable = Mutex(true)
        let scan: LedgerStore.Scan = { url, fetching in
            let found = try FolderScanner.scan(url, fetching: fetching)
            return isReadable.withLock { $0 } ? found : Self.hidingRules(found)
        }
        let before = try await store(scan: scan)
        isReadable.withLock { $0 = false }
        await before.refresh()
        await before.refresh()
        #expect(remaining(before) == 97_000)
        #expect(before.ledger?.unread == [])

        let first = try await store(scan: scan)
        #expect(remaining(first) == 96_500)
        #expect(first.ledger?.unread == [Self.filePath])
        #expect(first.ledger?.balance(of: try budget(first))?.isIncomplete == true)

        isReadable.withLock { $0 = true }
        await first.refresh()
        #expect(remaining(first) == 97_000)
        #expect(first.ledger?.unread == [])
    }

    @Test("手元に無い設定は、取得して読む")
    func fetches() async throws {
        try Data("発注済: 引かない\n".utf8).write(to: file)
        let store = try await store { url, fetching in
            let found = try FolderScanner.scan(url, fetching: true)
            return fetching ? found : Self.hidingRules(found)
        }
        #expect(remaining(store) == 97_000)
    }

    @Test("前の設定を使っていても、手元に無い新しい設定を取得しに行く")
    func fetchesNewer() async throws {
        try Data("発注済: 引かない\n".utf8).write(to: file)
        let isLocal = Mutex(true)
        let store = try await store { url, fetching in
            let found = try FolderScanner.scan(url, fetching: true)
            return fetching || isLocal.withLock { $0 } ? found : Self.hidingRules(found)
        }
        #expect(remaining(store) == 97_000)
        isLocal.withLock { $0 = false }
        try Data("検討中: 引かない\n".utf8).write(to: file)
        await store.refresh()
        #expect(remaining(store) == 99_500)
    }

    @Test("設定を読めていないことを、すべて引いて計算していると伝える")
    func notice() async throws {
        try Data("発注済: 引かない\n".utf8).write(to: file)
        let store = try await store { url, fetching in
            Self.hidingRules(try FolderScanner.scan(url, fetching: fetching))
        }
        let notices = Notices(ledger: try #require(store.ledger), scope: FolderPath())
        #expect(notices.unread.map(\.message) == ["読めていないので、すべての段階を引いて計算しています"])
        #expect(notices.uncounted.map(\.message) == ["読めていないので、すべての段階を引いて計算しています"])
    }
}
