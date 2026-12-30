import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeCore

/// 一時的に作った本物のフォルダで、設定から支出の種別と色を変える
@MainActor @Suite final class KindStoreTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let budget = FolderPath(["2026年度", "A_10万円"])
    private static let blue = BudgetColor(red: 44, green: 142, blue: 254)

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

    private var memoFile: URL { root.appending(path: "メモ.txt") }
    private var memo: String? { try? String(contentsOf: memoFile, encoding: .utf8) }
    private func write(_ text: String) throws { try Data(text.utf8).write(to: memoFile) }

    /// 設定で、旅費の色を選ぶ
    private func edit(_ store: LedgerStore, _ target: SettingsTarget = .common) throws -> KindEdit {
        store.settings.kinds.choose(target, in: try #require(store.ledger))
        var edit = try #require(store.settings.kinds.edit)
        edit.selected = "旅費"
        edit.input.choose(Self.blue)
        return edit
    }

    private func color(_ store: LedgerStore) -> BudgetColor? { store.ledger?.kindColors["旅費"] }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("選んだ色を管理するフォルダのメモに書き、別の Mac でも同じ色になる。取り消してやり直せる")
    func shares() async throws {
        let store = await store()
        try await store.save(edit(store))
        #expect(memo == "旅費の色: #2C8EFE\n")
        try await wait { color(store) == Self.blue }
        #expect(color(await self.store()) == Self.blue)

        undoManager.undo()
        try await wait { color(store) == nil }
        #expect(memo == nil)
        undoManager.redo()
        try await wait { color(store) == Self.blue }
        #expect(store.problem == nil)
    }

    @Test("何も変えずに決めたときは、何も書かず、取り消すものも増やさない")
    func unchanged() async throws {
        try write("旅費の色：#2c8efe")
        let store = await store()
        try await store.save(edit(store))
        #expect(memo == "旅費の色：#2c8efe")
        #expect(!undoManager.canUndo)
    }

    @Test("読み直す前にほかで書き換えられていれば、上書きせずに理由を出す")
    func changedElsewhere() async throws {
        let store = await store()
        let edit = try edit(store)
        try write("ほかで書いた")
        let refusal = await #expect(throws: ChangeRefusal.self) { try await store.save(edit) }
        #expect(refusal?.message.contains("ほかで書き換えられた") == true)
        #expect(memo == "ほかで書いた")
    }

    @Test("予算だけの一覧と、どの予算でも使う色を一緒に書き、1 回で取り消せる")
    func writesBoth() async throws {
        let store = await store()
        var edit = try edit(store, .budget(Self.budget))
        edit.setSeparate(true)
        edit.selected = "旅費"
        edit.input.choose(Self.blue)
        edit.remove("設備")
        try await store.save(edit)
        let budgetMemo = root.appending(path: "2026年度/A_10万円/メモ.txt")
        #expect(memo == "旅費の色: #2C8EFE\n")
        #expect(try String(contentsOf: budgetMemo, encoding: .utf8) == "支出の種別: 消耗品、旅費、謝金、その他\n")
        try await wait { store.ledger?.expenseKinds(of: Self.budget)?.names.count == 4 }

        undoManager.undo()
        try await wait { store.ledger?.expenseKinds(of: Self.budget) == .standard }
        #expect(memo == nil)
        #expect(!FileManager.default.fileExists(atPath: budgetMemo.path))
        #expect(store.problem == nil)
    }

    @Test("読み直した一覧が、開いたときと違えば、ほかで足された種別を消さずに理由を出す")
    func outdated() async throws {
        let store = await store()
        var edit = try edit(store)
        edit.remove("設備")
        try write("支出の種別: 図書\n")
        await store.refresh()
        try await wait { store.ledger?.expenseKinds(of: Self.budget)?.names == ["図書"] }
        await #expect(throws: ChangeRefusal.self) { try await store.save(edit) }
        #expect(memo == "支出の種別: 図書\n")
    }

    @Test("UTF-8 で読めないルートのメモでは、変え始められず、書き換えない")
    func unsupported() async throws {
        let data = Data([0x82, 0xA0, 0xFF])
        try data.write(to: memoFile)
        let store = await store()
        #expect(store.settings.kinds.edit == nil)
        #expect(store.settings.stages.edit == nil)
        try await store.saveKindSettings()
        #expect(try Data(contentsOf: memoFile) == data)
    }

    @Test("予算のメモを読めないと、その予算の種別は変え始められないが、どの予算でも使う一覧は変えられる")
    func unreadableBudgetMemo() async throws {
        try Data([0xFF]).write(to: root.appending(path: "2026年度/A_10万円/メモ.txt"))
        let store = await store()
        store.chooseInSettings(Self.budget)
        #expect(store.settings.kinds.edit == nil)
        store.settings.kinds.choose(.common, in: try #require(store.ledger))
        #expect(store.settings.kinds.edit != nil)
    }

    @Test("選んだ色を、標準の色より優先する。標準の色が足りない種別にも付けられる")
    func prefersChosen() {
        for position in [0, 100] {
            #expect(ChartStyle.kind(at: position, chosen: Self.blue).resolve(in: .init()) == .init(Self.blue))
            #expect(ChartStyle.kind(at: position, chosen: nil).resolve(in: .init()) != .init(Self.blue))
        }
    }
}

extension Color.Resolved {
    fileprivate init(_ color: BudgetColor) { self = Color(color).resolve(in: .init()) }
}
