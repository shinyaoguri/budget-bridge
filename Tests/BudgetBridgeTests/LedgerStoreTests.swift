import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 決めた結果を順に返す、偽のフォルダ
private final class FakeFolder: Sendable {
    struct Offline: Error {}

    private let local: Mutex<[FolderNode?]>
    private let remote: Mutex<[FolderNode?]>
    /// 取得が始まったら、開けるまで待たせる
    let gate: DispatchSemaphore?

    /// `nil` は読めないことを表す。最後の 1 つは使い回す
    init(local: [FolderNode?], remote: [FolderNode?] = [nil], gate: DispatchSemaphore? = nil) {
        self.local = Mutex(local)
        self.remote = Mutex(remote)
        self.gate = gate
    }

    func scan(_ root: URL, fetching: Bool) throws -> FolderScan {
        if fetching { gate?.wait() }
        let take = { (rest: inout [FolderNode?]) in rest.count > 1 ? rest.removeFirst() : rest[0] }
        let next = fetching ? remote.withLock { take(&$0) } : local.withLock { take(&$0) }
        guard let next else { throw Offline() }
        return FolderScan(ledger: Ledger.read(root: next), urls: [:])
    }
}

@MainActor @Suite struct LedgerStoreTests {
    private static let url = URL(filePath: "/ダミー/研究費")

    private static func tree(_ title: String, unread: Bool = false) -> FolderNode {
        .folder(
            "研究費",
            [
                .folder(
                    "科研費A_10万円",
                    [
                        .folder("20_発注済", [.folder("\(title)_500円")]),
                        unread ? .unreadFolder("80_完了") : .folder("80_完了"),
                    ])
            ])
    }

    private func store(_ folder: FakeFolder) throws -> (LedgerStore, UserDefaults) {
        let defaults = TemporaryDefaults()
        return (LedgerStore(defaults: defaults, scan: { try folder.scan($0, fetching: $1) }), defaults)
    }

    private func titles(_ store: LedgerStore) -> [String]? {
        store.ledger?.budgets.flatMap(\.cases).map(\.name.title)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("予算のメモが手元に無くても残額を先に出し、取得できたら期間を出す。また読めなくなっても、前の期間を残す")
    func fetchesBudgetMemo() async throws {
        let gate = DispatchSemaphore(value: 0)
        let path = FolderPath(["科研費A_10万円"])
        let defaults = TemporaryDefaults()
        let tree = Self.tree("電球")
        let store = LedgerStore(defaults: defaults) { _, fetching in
            if fetching { gate.wait() }
            var ledger = Ledger.read(root: tree)
            ledger.budgetMemos = [path: fetching ? .text("開始: 2026-04-01\n終了: 2027-01-31") : .unread]
            return FolderScan(ledger: ledger, urls: [:])
        }
        let schedule = { try #require(store.ledger).schedule(of: try #require(store.ledger?.budgets.first)) }
        let choosing = Task { await store.choose(Self.url) }
        try await wait { store.ledger != nil }
        #expect(store.ledger.flatMap { $0.balance(of: $0.budgets[0]) }?.remaining == 99_500)
        #expect(try schedule().problem == .unread)

        gate.signal()
        await choosing.value
        #expect(try schedule().span?.end.text == "2027-01-31")

        let refreshing = Task { await store.refresh() }
        try await wait { store.isFetching }
        #expect(try schedule().span?.end.text == "2027-01-31")
        gate.signal()
        await refreshing.value
    }

    @Test("選んだルートを、次に起動したときも開く")
    func remembersRoot() async throws {
        let (store, defaults) = try store(FakeFolder(local: [Self.tree("電球")]))
        #expect(store.root == nil)
        await store.choose(Self.url)
        #expect(titles(store) == ["電球"])
        #expect(LedgerStore(defaults: defaults).root?.path == Self.url.path)
    }

    @Test("畳んだまとまりを、ルートごとに次の起動まで覚える")
    func remembersCollapsedPeriods() async throws {
        let (store, defaults) = try store(FakeFolder(local: [Self.tree("電球")]))
        // ルートの直下にある予算のまとまりは、場所が空になる
        let (year, top) = (FolderPath(["2025年度"]), FolderPath())
        await store.choose(Self.url)
        #expect(store.preferences.collapsedPeriods.isEmpty)
        store.preferences.setCollapsed(true, period: year)
        store.preferences.setCollapsed(true, period: top)
        #expect(LedgerStore(defaults: defaults).preferences.collapsedPeriods == [year, top])

        await store.choose(URL(filePath: "/ダミー/別"))
        #expect(store.preferences.collapsedPeriods.isEmpty)
        store.preferences.setCollapsed(true, period: year)
        store.preferences.setCollapsed(false, period: year)

        await store.choose(Self.url)
        #expect(store.preferences.collapsedPeriods == [year, top])
    }

    @Test("畳んだ列を、ルートごとに次の起動まで覚える")
    func remembersFoldedColumns() async throws {
        let (store, defaults) = try store(FakeFolder(local: [Self.tree("電球")]))
        let (done, ordered) = (Board.Column.ID(name: "完了"), Board.Column.ID(name: "発注済"))
        await store.choose(Self.url)
        #expect(store.preferences.foldedColumns.isEmpty)
        store.preferences.setFolded(true, column: done)
        store.preferences.setFolded(true, column: ordered)
        store.preferences.setFolded(false, column: ordered)
        #expect(LedgerStore(defaults: defaults).preferences.foldedColumns == [done])

        await store.choose(URL(filePath: "/ダミー/別"))
        #expect(store.preferences.foldedColumns.isEmpty)
        store.preferences.setFolded(true, column: ordered)

        await store.choose(Self.url)
        #expect(store.preferences.foldedColumns == [done])
    }

    @Test("予算を見せるときは、その予算のまとまりだけを開く")
    func revealsBudget() async throws {
        let (store, defaults) = try store(FakeFolder(local: [Self.tree("電球")]))
        let (old, new) = (FolderPath(["2025年度"]), FolderPath(["2026年度"]))
        await store.choose(Self.url)
        store.preferences.setCollapsed(true, period: old)
        store.preferences.setCollapsed(true, period: new)
        store.budgetSelection = .budget(FolderPath(["2026年度", "科研費A_10万円"]))
        #expect(store.preferences.collapsedPeriods == [old])
        #expect(LedgerStore(defaults: defaults).preferences.collapsedPeriods == [old])
    }

    @Test("ルートを読めなくなっても、前の結果を残して知らせる")
    func keepsLastResult() async throws {
        let (store, _) = try store(FakeFolder(local: [Self.tree("電球"), nil, Self.tree("工具")]))
        await store.choose(Self.url)
        await store.refresh()
        #expect(titles(store) == ["電球"])
        #expect(store.failure != nil)

        await store.refresh()
        #expect(titles(store) == ["工具"])
        #expect(store.failure == nil)
    }

    @Test("取得を待つ間は手元の分を見せ、終わったら置き換える")
    func showsLocalFirst() async throws {
        let gate = DispatchSemaphore(value: 0)
        let (store, _) = try store(
            FakeFolder(
                local: [Self.tree("電球", unread: true)], remote: [Self.tree("電球")], gate: gate))
        let reading = Task { await store.choose(Self.url) }
        try await wait { store.isFetching }
        #expect(titles(store) == ["電球"])
        #expect(store.ledger?.unread.count == 1)

        gate.signal()
        await reading.value
        #expect(store.ledger?.unread.isEmpty == true)
        #expect(!store.isFetching)
    }

    @Test("取得が止まっている間も読み直し、後から届いた古い結果で上書きしない")
    func refreshesWhileFetching() async throws {
        let gate = DispatchSemaphore(value: 0)
        let (store, _) = try store(
            FakeFolder(
                local: [Self.tree("古い", unread: true), Self.tree("新しい")], remote: [Self.tree("古い")],
                gate: gate))
        let reading = Task { await store.choose(Self.url) }
        try await wait { store.isFetching }
        await store.refresh()
        #expect(titles(store) == ["新しい"])

        gate.signal()
        await reading.value
        #expect(titles(store) == ["新しい"])
    }

    @Test("ルートを選び直したら、読み込みの途中に届いた前のルートの結果を捨てる")
    func discardsPreviousRoot() async throws {
        let next = URL(filePath: "/ダミー/別")
        let (oldGate, newGate) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let old = FakeFolder(local: [Self.tree("前", unread: true)], remote: [Self.tree("前")], gate: oldGate)
        let new = FakeFolder(local: [Self.tree("後")])
        let defaults = TemporaryDefaults()
        let store = LedgerStore(defaults: defaults) { root, fetching in
            if root.path == next.path {
                newGate.wait()
                return try new.scan(root, fetching: fetching)
            }
            return try old.scan(root, fetching: fetching)
        }
        let first = Task { await store.choose(Self.url) }
        try await wait { store.isFetching }
        let second = Task { await store.choose(next) }
        try await wait { store.root?.path == next.path }

        oldGate.signal()
        await first.value
        #expect(store.ledger == nil)

        newGate.signal()
        await second.value
        #expect(titles(store) == ["後"])
    }
}

@Suite struct ReviewTextTests {
    @Test("残額に数えられなかった理由を、場所ごとに示す")
    func uncountedReasons() throws {
        let root = FolderNode.folder(
            "科研費A_10万円",
            [
                .folder("20_発注済", [.folder("電球"), .folder("工具_12800"), .folder("本棚_500円のコピー")]),
                .unreadFolder("80_完了"),
            ])
        let ledger = Ledger.read(root: root)
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        let reasons = Dictionary(
            uniqueKeysWithValues: balance.uncounted.map { ($0.name ?? "", ledger.uncountedReason(at: $0)) })
        #expect(reasons["電球"] == "円の金額がありません")
        #expect(reasons["工具_12800"]?.contains("12800") == true)
        #expect(reasons["本棚_500円のコピー"]?.contains("複製") == true)
        #expect(reasons["80_完了"] == "まだ中を読めていません (未取得)")
    }

    @Test("小計はカンマと約を付け、足していない案件があれば断る")
    func subtotalDisplay() {
        let ledger = Ledger.read(
            root: .folder(
                "科研費A_10万円",
                [
                    .folder("20_発注済", [.folder("電球_約12800円"), .folder("工具")]),
                    .folder("80_完了", [.folder("本棚_500円")]),
                ]))
        let subtotals = Board(budget: ledger.budgets[0]).columns.map(\.subtotal)
        #expect(subtotals.map(\.display) == ["約12,800円", "500円"])
        #expect(subtotals.map(\.uncountedNote) == ["ほか 1 件は含まない", nil])
        #expect(subtotals.map(\.spoken) == ["小計 約12,800円、ほか 1 件は含まない", "小計 500円"])
    }

    @Test("金額はカンマを付け、内訳と約を残す")
    func amountDisplay() throws {
        #expect(try #require(Amount(text: "約15000円+500円")).display == "約15,000円 + 500円")
    }

    @Test("まとまりの合計に、足していないものがあれば断る")
    func periodTotalNotes() {
        func budget(_ name: String, _ item: String) -> FolderNode {
            .folder(name, [.folder("20_発注済", [.folder(item)]), .folder("80_完了")])
        }
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("2025年度", [budget("科研費A_10万円", "電球_500円")]),
                    .folder("2026年度", [budget("科研費A_10万円", "電球"), budget("科研費B", "机_500円")]),
                ]))
        let notes = Dictionary(
            uniqueKeysWithValues: ledger.periodGroups.map { ($0.path.name, $0.totalNotes) })
        #expect(
            notes == [
                "2025年度": [],
                "2026年度": ["不完全: 数えていないもの 1 件", "金額の無い予算 1 件は含まない"],
            ])
    }
}
