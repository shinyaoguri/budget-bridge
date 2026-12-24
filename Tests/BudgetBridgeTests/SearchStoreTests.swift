import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、検索と、詳細・範囲・読み直しの関わりを試す
@MainActor @Suite final class SearchStoreTests {
    private let root: URL
    private static let budget = FolderPath(["科研費A_10万円"])
    private static let other = FolderPath(["寄附金_5万円"])
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private static let tool = FolderPath(["寄附金_5万円", "10_検討中", "工具_800円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for budget in [Self.budget, Self.other] {
            try FileManager.default.createDirectory(
                at: url(budget).appending(path: "80_完了"), withIntermediateDirectories: true)
        }
        for item in [Self.bulb, Self.tool] {
            try FileManager.default.createDirectory(at: url(item), withIntermediateDirectories: true)
        }
        try write("請求書番号: INV-0001\n", to: Self.tool)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func url(_ path: FolderPath) -> URL {
        root.appending(path: path.components.joined(separator: "/"))
    }

    private func write(_ memo: String, to item: FolderPath) throws {
        try Data(memo.utf8).write(to: url(item).appending(path: "メモ.txt"))
    }

    private func store(
        searchMemo: @escaping LedgerStore.SearchMemo = { try FolderScanner.memo(in: $0, fetching: $1) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "SearchStoreTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults, searchMemo: searchMemo)
        await store.choose(root)
        store.budgetSelection = .budget(Self.budget)
        return store
    }

    private func found(_ store: LedgerStore) -> [FolderPath] { store.searchResults.map(\.id) }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("見ている予算の外の案件も見つけ、結果を残したまま詳細を開く")
    func opensDetail() async throws {
        let store = try await store()
        store.searchText = "工具"
        #expect(found(store) == [Self.tool])
        store.selectedCase = Self.tool
        #expect(store.shownEdit?.card.id == Self.tool)
        #expect(store.isSearching)
        // 終えると、見ている予算に無い案件の詳細は閉じる
        store.searchText = ""
        #expect(store.shownEdit == nil)
        #expect(store.budgetSelection == .budget(Self.budget))
    }

    @Test("カンバンに隠れていた前の案件を、検索を始めたときに出さない")
    func hidesPreviousCase() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        store.budgetSelection = .all
        store.searchText = "工具"
        #expect(store.shownEdit == nil)
    }

    @Test("結果にある間は詳細を開いておき、打ち変えて外れたら閉じる。まとめて選んだものは外す")
    func keepsDetail() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        store.selection.add([Self.bulb])
        store.searchText = "電"
        #expect(store.shownEdit?.card.id == Self.bulb)
        #expect(store.selection.isEmpty)
        store.searchText = "電球"
        #expect(store.shownEdit?.card.id == Self.bulb)
        store.searchText = "工具"
        #expect(store.edit == nil)
    }

    @Test("保存していない入力は、結果から外れても残す。直して外れた案件の詳細も、閉じない")
    func keepsInput() async throws {
        let store = try await store()
        store.searchText = "電球"
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "ランプ" }
        store.searchText = "工具"
        #expect(store.shownEdit?.draft.title == "ランプ")
        // 打っている途中で、入力を捨てるかを聞かない
        #expect(store.heldSelection == nil)
        store.searchText = "電球"
        await store.save()
        try await wait { found(store).isEmpty }
        #expect(store.shownEdit?.card.item.name.title == "ランプ")
    }

    @Test("カンバンで表示すると、その予算へ移り、検索を終える")
    func showsOnBoard() async throws {
        let store = try await store()
        store.searchText = "工具"
        store.show(try #require(store.searchResults.first).card)
        #expect(store.searchText.isEmpty)
        #expect(store.budgetSelection == .budget(Self.other))
        #expect(store.shownEdit?.card.id == Self.tool)
    }

    @Test("左で選ぶと検索を終える。今の予算を押しても戻れ、一覧が選択を外しただけでは終えない")
    func sidebar() async throws {
        let store = try await store()
        store.searchText = "工具"
        #expect(store.sidebarSelection == nil)
        store.sidebarSelection = nil
        #expect(store.isSearching)
        #expect(store.budgetSelection == .budget(Self.budget))
        store.sidebarSelection = .budget(Self.budget)
        #expect(!store.isSearching)
        #expect(store.sidebarSelection == .budget(Self.budget))
    }

    @Test("結果の一覧へ移ると先頭を開く。結果のどれかを開いていれば変えず、0 件なら何もしない")
    func selectsFirst() async throws {
        let store = try await store()
        store.searchText = "検討中"
        let ids = found(store)
        #expect(store.selectFirstResult())
        #expect(store.selectedCase == ids[0])
        store.selectedCase = ids[1]
        #expect(store.selectFirstResult())
        #expect(store.selectedCase == ids[1])
        store.searchText = "無い品物"
        #expect(!store.selectFirstResult())
        #expect(store.selectedCase == nil)
    }

    @Test("ルートを選び直すと、検索を終える")
    func choosesRoot() async throws {
        let store = try await store()
        store.searchText = "工具"
        await store.choose(root)
        #expect(store.searchText.isEmpty)
    }

    @Test("検索中に案件を作ったら、検索を終えて見せる")
    func creates() async throws {
        let store = try await store()
        store.searchText = "工具"
        var new = NewCase(in: try #require(store.ledger), budget: Self.budget)
        new.draft.title = "机"
        #expect(await store.create(new))
        try await wait { store.edit?.draft.title == "机" }
        #expect(store.searchText.isEmpty)
        #expect(store.shownEdit?.draft.title == "机")
    }

    @Test("アプリで書いた請求書番号で探せる")
    func invoiceNumber() async throws {
        let store = try await store()
        // メモのひな形を読み終えるまでは、案件を作れない
        await store.readTemplate()
        var new = NewCase(in: try #require(store.ledger), budget: Self.other)
        new.draft.title = "机"
        new.invoiceNumber = "INV-0002"
        #expect(await store.create(new))
        try await wait { store.edit?.draft.title == "机" }
        store.searchText = "inv-0002"
        await store.readMemosForSearch()
        #expect(store.searchResults.map(\.name.title) == ["机"])
        #expect(store.searchResults.map(\.memoLines) == [["請求書番号: INV-0002"]])
    }

    @Test("保存していない入力があれば、結果の別の案件を開く前に確かめる")
    func holdsSelection() async throws {
        let store = try await store()
        store.searchText = "検討中"
        #expect(Set(found(store)) == [Self.bulb, Self.tool])
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "LED 電球" }
        store.selectedCase = Self.tool
        #expect(store.heldSelection == HeldSelection(item: Self.tool))
        #expect(store.shownEdit?.card.id == Self.bulb)
    }

    @Test("検索していない間は、メモを読まない。空白だけでも読まない")
    func readsOnlyWhileSearching() async throws {
        let reads = Mutex(0)
        let store = try await store {
            reads.withLock { $0 += 1 }
            return try FolderScanner.memo(in: $0, fetching: $1)
        }
        await store.readMemosForSearch()
        store.searchText = " "
        await store.readMemosForSearch()
        #expect(reads.withLock { $0 } == 0)
        store.searchText = "INV-0001"
        #expect(!store.search.hasReadMemos)
        await store.readMemosForSearch()
        #expect(reads.withLock { $0 } == 2)
        #expect(found(store) == [Self.tool])
        #expect(store.search.hasReadMemos)
    }

    @Test("読み直すと、書き換えられたメモと、増えた案件も探す")
    func followsChanges() async throws {
        let store = try await store()
        store.searchText = "INV-0002"
        await store.readMemosForSearch()
        #expect(found(store).isEmpty)
        let new = FolderPath(["寄附金_5万円", "10_検討中", "机_700円"])
        try FileManager.default.createDirectory(at: url(new), withIntermediateDirectories: true)
        try write("請求書番号: INV-0002", to: new)
        try write("請求書番号: INV-0002", to: Self.bulb)
        await store.refresh()
        await store.readMemosForSearch()
        #expect(Set(found(store)) == [new, Self.bulb])
    }

    @Test("手元に無いメモは数えるだけにし、押されたときに取得して結果に加える")
    func fetches() async throws {
        let fetches = Mutex<[Bool]>([])
        let store = try await store {
            let fetching = $1
            fetches.withLock { $0.append(fetching) }
            guard fetching else { throw POSIXError(.EDEADLK) }
            return try FolderScanner.memo(in: $0, fetching: fetching)
        }
        store.searchText = "INV-0001"
        await store.readMemosForSearch()
        #expect(found(store).isEmpty)
        #expect(Set(store.search.index?.unreadMemos ?? []) == [Self.bulb, Self.tool])
        #expect(fetches.withLock { $0 } == [false, false])
        await store.fetchMemosForSearch()
        #expect(found(store) == [Self.tool])
        #expect(store.search.index?.unreadMemos == [])
        #expect(!store.search.isFetching)
        #expect(fetches.withLock { $0 } == [false, false, true, true])
    }

    @Test("取得を待っている間に検索を終えたら、残りを取得せず、次の検索にも混ぜない")
    func stopsFetching() async throws {
        let gate = DispatchSemaphore(value: 0)
        let fetches = Mutex(0)
        let store = try await store {
            guard $1 else { throw POSIXError(.EDEADLK) }
            fetches.withLock { $0 += 1 }
            gate.wait()
            return .text("請求書番号: INV-0001")
        }
        store.searchText = "INV-0001"
        await store.readMemosForSearch()
        let fetching = Task { await store.fetchMemosForSearch() }
        try await wait { fetches.withLock { $0 } == 1 }
        store.searchText = ""
        store.searchText = "INV-0001"
        // 止まらずに次を取得しに行っても、待ち続けずに失敗させる
        gate.signal()
        gate.signal()
        await fetching.value
        #expect(fetches.withLock { $0 } == 1)
        #expect(found(store).isEmpty)
        #expect(!store.search.isFetching)
    }

    @Test("メモを読んでいる間にルートを選び直したら、前のルートのメモを混ぜない")
    func ignoresLateRead() async throws {
        let gate = DispatchSemaphore(value: 0)
        let isHeld = Mutex(false)
        let store = try await store { _, _ in
            isHeld.withLock { $0 = true }
            gate.wait()
            return .text("請求書番号: INV-0001")
        }
        store.searchText = "INV-0001"
        let reading = Task { await store.readMemosForSearch() }
        try await wait { isHeld.withLock { $0 } }
        await store.choose(root)
        store.searchText = "INV-0001"
        gate.signal()
        gate.signal()
        await reading.value
        #expect(found(store).isEmpty)
        #expect(!store.search.hasReadMemos)
    }
}
