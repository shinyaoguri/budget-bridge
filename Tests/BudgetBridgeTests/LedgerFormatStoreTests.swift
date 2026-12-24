import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、形式の番号による制限を試す
@MainActor @Suite final class LedgerFormatStoreTests {
    private let root: URL
    private let undoManager = UndoManager()
    private var guide: URL { root.appending(path: LedgerFormat.fileName) }
    private var agents: URL { root.appending(path: "AGENTS.md") }
    private static let stage = FolderPath(["科研費A_10万円", "10_検討中"])
    private static let item = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/電球_500円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "LedgerFormatStoreTests-\(UUID().uuidString)"))
        let store = LedgerStore(
            defaults: defaults, scan: scan, trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: guide) }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: path).path)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("使っている間に新しい番号に変わったら、残額を消し、取り消しでも変えない。戻れば、また使える")
    func newer() async throws {
        let store = try await store()
        await store.move(Self.item, to: Board.Column.ID(name: "発注済"))
        try await wait { store.ledger?.budgets.first?.cases.first?.stage.name == "発注済" }
        try write("形式: 2\n")
        await store.refresh()
        #expect(store.format == .newer(2))
        #expect(store.ledger == nil)
        #expect(store.urls.isEmpty)

        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == LedgerFormat.newer(2).message)
        #expect(exists("科研費A_10万円/20_発注済/電球_500円"))
        #expect(await store.create(NewBudget(in: Ledger(), today: .today)) == nil)
        #expect(store.problem == LedgerFormat.newer(2).message)

        try write("形式: 1\n")
        await store.refresh()
        #expect(store.ledger?.budgets.count == 1)
    }

    /// 予算の行、まとまりの見出し、横棒の説明に出る断り
    private func notes(_ store: LedgerStore) throws -> [String?] {
        let ledger = try #require(store.ledger)
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        let group = try #require(ledger.periodGroups.first)
        #expect(balance.isIncomplete == (balance.incompleteNote != nil))
        #expect(group.needsAttention == balance.isIncomplete)
        return [
            balance.incompleteNote, group.totalNotes.first, balance.breakdown.contains("不完全") ? "説明" : nil,
        ]
    }

    private static let unknownFormat = "不完全: 形式の番号を読めていない"

    @Test("番号を読み取れなければ、残額は不完全にして出すが、名前もメモも変えない")
    func unreadable() async throws {
        try write("形式: いち\n")
        let store = try await store()
        #expect(try notes(store) == [Self.unknownFormat, Self.unknownFormat, "説明"])
        await store.move(Self.item, to: Board.Column.ID(name: "発注済"))
        #expect(store.problem == LedgerFormat.unreadable.message)
        #expect(exists("科研費A_10万円/10_検討中/電球_500円"))
        #expect(!undoManager.canUndo)

        store.problem = nil
        store.selectedCase = Self.item
        await store.readMemo()
        let id = try #require(store.edit?.id)
        store.updateEdit(id) { $0.memo.edit?.draft.body = "控え" }
        await store.saveMemo()
        #expect(store.problem == LedgerFormat.unreadable.message)
        #expect(!exists("科研費A_10万円/10_検討中/電球_500円/メモ.txt"))

        try write("形式: 1\n")
        await store.refresh()
        #expect(try notes(store) == [nil, nil, nil])
    }

    @Test("番号のファイルが無ければ、形式 1 とみなし、不完全にしない")
    func missing() async throws {
        #expect(try notes(try await store()) == [nil, nil, nil])
    }

    @Test("番号を読めず、数えていないものもあれば、両方を示す")
    func bothReasons() async throws {
        try write("形式: いち\n")
        try FileManager.default.createDirectory(
            at: root.appending(path: "科研費A_10万円/20_発注済/机"), withIntermediateDirectories: true)
        let note = Self.unknownFormat + "、数えていないもの 1 件"
        #expect(try notes(try await store()) == [note, note, "説明"])
    }

    @Test("まだ読めていなければ取得しに行き、読めるまでは変えない。一度読めたら、その番号を使う")
    func unread() async throws {
        let isLocal = Mutex(false)
        let canFetch = Mutex(false)
        let store = try await store { url, fetching in
            let found = try FolderScanner.scan(url, fetching: true)
            let isRead = isLocal.withLock { $0 } || fetching && canFetch.withLock { $0 }
            return FolderScan(
                root: found.root, urls: found.urls, identifiers: found.identifiers,
                format: isRead ? found.format : .unread)
        }
        #expect(try notes(store).first == Self.unknownFormat)
        await store.setExcluded(true, Self.item)
        #expect(store.problem == LedgerFormat.unread.message)

        canFetch.withLock { $0 = true }
        await store.refresh()
        #expect(store.format == .supported)
        #expect(try notes(store) == [nil, nil, nil])
        canFetch.withLock { $0 = false }
        await store.refresh()
        #expect(store.format == .supported)
        #expect(try notes(store) == [nil, nil, nil])
        await store.setExcluded(true, Self.item)
        #expect(store.problem == nil)
        #expect(exists("科研費A_10万円/10_検討中/_電球_500円"))

        // 手元に無くても、取得すれば新しい番号だと分かる
        try write("形式: 2\n")
        canFetch.withLock { $0 = true }
        try await wait {
            Task { await store.refresh() }
            return store.format == .newer(2)
        }
        // 取得すれば、元に戻ったことも分かる
        try write("形式: 1\n")
        try await wait {
            Task { await store.refresh() }
            return store.ledger != nil
        }
    }

    private func newBudget(_ store: LedgerStore) throws -> NewBudget {
        var new = NewBudget(in: try #require(store.ledger), today: .today)
        new.name = "寄付金"
        new.period = ""
        return new
    }

    @Test("最初の予算と一緒に番号を書き、取り消すと一緒に消え、やり直すと戻る")
    func firstBudget() async throws {
        try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円"))
        let store = try await store()
        #expect(await store.create(try newBudget(store)) != nil)
        #expect(try String(contentsOf: guide, encoding: .utf8) == LedgerFormat.guide)
        #expect(try String(contentsOf: agents, encoding: .utf8) == RootGuide.agents.text)
        try await wait { store.ledger?.budgets.count == 1 }
        #expect(store.ledger?.reviews == [])
        #expect(store.ledger?.others == [])
        undoManager.undo()
        try await wait { store.ledger?.budgets.isEmpty == true }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        undoManager.redo()
        try await wait { store.ledger?.budgets.count == 1 }
        #expect(exists(LedgerFormat.fileName))
        #expect(exists("AGENTS.md"))
    }

    @Test("すでに予算があっても、AI 向けの案内は無ければ置く。取り消すと、置いたものだけが消える", arguments: [true, false])
    func addsAgentsGuide(hasGuide: Bool) async throws {
        let written = "# 研究室の決まり\n"
        if hasGuide { try Data(written.utf8).write(to: agents) }
        let store = try await store()
        #expect(await store.create(try newBudget(store)) != nil)
        #expect(
            try String(contentsOf: agents, encoding: .utf8) == (hasGuide ? written : RootGuide.agents.text))
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == true }
        #expect(store.ledger?.reviews == [])
        #expect(store.ledger?.others == [])
        undoManager.undo()
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == false }
        #expect(exists("AGENTS.md") == hasGuide)
    }

    @Test("AI 向けの案内を置けなくても、予算は作る")
    func createsBudgetWithoutAgentsGuide() async throws {
        // 同じ名前のフォルダがあると、ファイルは置けない
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: false)
        let store = try await store()
        #expect(await store.create(try newBudget(store)) != nil)
        #expect(store.problem == nil)
        undoManager.undo()
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == false }
        #expect(exists("AGENTS.md"))
    }

    @Test("すでに予算があれば、番号の案内は置かない。前からある案内は、取り消しても残す", arguments: [true, false])
    func keepsGuide(hasBudget: Bool) async throws {
        if !hasBudget {
            try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円"))
            try write(LedgerFormat.guide)
        }
        let store = try await store()
        #expect(await store.create(try newBudget(store)) != nil)
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == true }
        #expect(exists(LedgerFormat.fileName) == !hasBudget)
        undoManager.undo()
        try await wait { store.ledger?.budgets.contains { $0.name == "寄付金" } == false }
        #expect(exists(LedgerFormat.fileName) == !hasBudget)
    }
}
