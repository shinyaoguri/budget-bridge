import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、設定のウィンドウから段階を変える
@MainActor @Suite final class SettingsStoreTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let budget = FolderPath(["2026年度", "A_10万円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for stage in ["20_発注済/切符_500円_#旅費", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/A_10万円/\(stage)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store() async -> LedgerStore {
        let store = LedgerStore(
            root: root, defaults: TemporaryDefaults(), trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    private var memo: String? {
        try? String(contentsOf: root.appending(path: "メモ.txt"), encoding: .utf8)
    }

    private func stageFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            atPath: root.appending(path: "2026年度/A_10万円").path
        ).map(\.precomposedStringWithCanonicalMapping).filter { !$0.hasPrefix(".") }.sorted()
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// 選んでいるものの最初の段階の名前を変える
    private func rename(_ store: LedgerStore, to name: String) {
        switch store.settings.stages.edit {
        case .newBudgets(var edit):
            edit.stages[0].name = name
            store.settings.stages.edit = .newBudgets(edit)
        case .budget(var edit):
            edit.flows[0].stages[0].name = name
            store.settings.stages.edit = .budget(edit)
        case nil: Issue.record("段階を変え始められない")
        }
    }

    @Test("これから作る予算の段階を変えても、すでにある予算のフォルダは変わらない。次に作る予算から使い、⌘Z で戻る")
    func startingStages() async throws {
        let store = await store()
        rename(store, to: "相談中")
        #expect(store.settings.unsavedName == "段階の設定")
        try await store.saveStageSettings()
        #expect(memo == "新しい予算の段階: 10_(相談中)、20_(検討中)、30_発注済、40_完了\n")
        #expect(try stageFolders() == ["20_発注済", "80_完了"])
        try await wait { !store.settings.stages.isSaved }
        #expect(store.settings.unsavedName == nil)
        let ledger = try #require(store.ledger)
        #expect(NewBudget(in: ledger, today: .today).stages.first?.name == "相談中")
        #expect(undoManager.undoActionName == "新しい予算の段階の変更")

        undoManager.undo()
        try await wait { store.ledger?.startingStages == .standard }
        #expect(memo == nil)
        #expect(store.settings.stages.edit?.rows.first?.first?.name == "未整理")
        #expect(store.problem == nil)
    }

    @Test("予算から開くと、その予算の段階のフォルダだけを変え、⌘Z で戻る。設定もフォルダに従う")
    func budgetStages() async throws {
        let store = await store()
        store.chooseInSettings(Self.budget)
        #expect(store.settings.pane == .stages)
        #expect(store.settings.kinds.target == .budget(Self.budget))
        rename(store, to: "注文済")
        let edit = try #require(store.settings.stages.edit)
        #expect(try store.changes(for: edit) == ["20_発注済 → 20_注文済"])
        try await store.saveStageSettings()
        #expect(try stageFolders() == ["20_注文済", "80_完了"])
        #expect(memo == nil)
        try await wait { store.ledger?.cards.first?.item.stage.name == "注文済" }
        #expect(!store.settings.stages.isChanged)
        undoManager.undo()
        try await wait { store.settings.stages.edit?.rows.first?.first?.name == "発注済" }
        #expect(try stageFolders() == ["20_発注済", "80_完了"])
    }

    @Test("ほかで段階が変わっていれば、保存せずに理由を出し、入力を残す")
    func changedElsewhere() async throws {
        let store = await store()
        store.chooseInSettings(Self.budget)
        rename(store, to: "注文済")
        let folder = root.appending(path: "2026年度/A_10万円")
        try FileManager.default.moveItem(
            at: folder.appending(path: "80_完了"), to: folder.appending(path: "80_受取済"))
        await store.refresh()
        try await wait { store.ledger?.budgets.first?.stages.contains { $0.stage.name == "受取済" } == true }
        await #expect(throws: ChangeRefusal.self) { try await store.saveStageSettings() }
        #expect(try stageFolders() == ["20_発注済", "80_受取済"])
        #expect(store.settings.stages.edit?.rows.first?.first?.name == "注文済")
    }

    @Test("保存していない設定があれば、終了やフォルダの選び直しの前に確かめる。捨てると、確かめない")
    func confirmsDiscarding() async throws {
        let store = await store()
        #expect(store.mayDiscardInput { _ in false })
        rename(store, to: "相談中")
        store.settings.kinds.edit?.newName = "図書"
        var asked: [String] = []
        #expect(
            !store.mayDiscardInput {
                asked.append($0)
                return false
            })
        #expect(asked == ["段階と支出の種別の設定"])
        store.discardSettings()
        #expect(store.mayDiscardInput { _ in false })
        #expect(memo == nil)
    }
}
