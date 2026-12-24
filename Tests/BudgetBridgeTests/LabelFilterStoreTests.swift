import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、ラベルの絞り込みと、選択・作成・範囲の切り替えの関わりを試す
@MainActor @Suite final class LabelFilterStoreTests {
    private let root: URL
    private static let budget = FolderPath(["科研費A_10万円"])
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円_#カード"])
    private static let tool = FolderPath(["科研費A_10万円", "10_検討中", "工具_800円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in [Self.bulb, Self.tool, FolderPath(["科研費A_10万円", "80_完了"])] {
            try FileManager.default.createDirectory(
                at: url(path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func url(_ path: FolderPath) -> URL {
        root.appending(path: path.components.joined(separator: "/"))
    }

    /// 「カード」で絞った状態
    private func store() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "LabelFilterStoreTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        await store.choose(root)
        store.budgetSelection = .budget(Self.budget)
        store.labelFilter.toggle("カード")
        return store
    }

    private func create(_ store: LedgerStore, labels: String) async throws {
        var new = NewCase(in: try #require(store.ledger))
        new.draft.title = "机"
        new.draft.amount = "700円"
        new.draft.labels = labels
        #expect(await store.create(new))
        let deadline = ContinuousClock.now + .seconds(30)
        while store.edit?.draft.title != "机" {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("絞って見えなくなった案件は、選択から外す")
    func selection() async throws {
        let store = try await store()
        store.labelFilter = LabelFilter()
        store.selection.add([Self.bulb, Self.tool])
        store.labelFilter.toggle("カード")
        #expect(store.selection.items == [Self.bulb])
    }

    @Test("ラベルを消して保存し、条件に合わなくなった案件は、選択から外す。詳細は開いたままにする")
    func relabeled() async throws {
        let store = try await store()
        store.selection.add([Self.bulb])
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.labels = "" }
        await store.save()
        let renamed = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
        let deadline = ContinuousClock.now + .seconds(30)
        while store.selectedCase != renamed {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.selection.isEmpty)
        #expect(store.labelFilter.labels == ["カード"])
    }

    @Test("条件に合わない案件を作ったら、見えるように解除する。合うなら続ける")
    func create() async throws {
        let matching = try await store()
        try await create(matching, labels: "カード 展示")
        #expect(matching.labelFilter.labels == ["カード"])
        try FileManager.default.removeItem(
            at: url(FolderPath(["科研費A_10万円", "10_検討中", "机_700円_#カード #展示"])))

        let other = try await store()
        try await create(other, labels: "展示")
        #expect(other.labelFilter.isEmpty)
    }

    @Test("予算を切り替えても絞り込みを続け、ルートを選び直したら解除する")
    func scope() async throws {
        let store = try await store()
        store.budgetSelection = .all
        #expect(store.labelFilter.labels == ["カード"])
        await store.choose(root)
        #expect(store.labelFilter.isEmpty)
    }

    @Test("絞り込み中は、全体の何件を出しているかを示す")
    func summary() async throws {
        let store = try await store()
        #expect(store.labelFilter.summary(of: try #require(store.ledger).budgets) == "2 件中 1 件を表示")
    }
}
