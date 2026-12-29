import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeCore

/// 一時的に作った本物のフォルダで、支出の種別の色を選ぶ
@MainActor @Suite final class KindColorStoreTests {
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

    /// 画面と同じく、メニューからシートを開いて、旅費の色を選ぶ
    private func edit(_ store: LedgerStore) throws -> KindColorEdit {
        store.budgetSelection = .budget(Self.budget)
        let sheets = SheetPresenter { store }
        sheets.chooseKindColorsOfSelectedBudget()
        guard case .kindColors(var edit) = sheets.sheet else {
            throw ChangeRefusal(message: "種別の色のシートが開かない: \(store.problem ?? "")")
        }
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

    @Test("UTF-8 で読めないメモは、書き換えずに理由を出す")
    func unsupported() async throws {
        let data = Data([0x82, 0xA0, 0xFF])
        try data.write(to: memoFile)
        let store = await store()
        await #expect(throws: ChangeRefusal(message: "「メモ.txt」が UTF-8 のテキストではないので、色を変えられません")) {
            try await store.save(edit(store))
        }
        #expect(try Data(contentsOf: memoFile) == data)
    }

    @Test("予算のメモを読めないと種別が分からないので、シートを開かずに理由を出す")
    func unreadableBudgetMemo() async throws {
        try Data([0xFF]).write(to: root.appending(path: "2026年度/A_10万円/メモ.txt"))
        let store = await store()
        store.budgetSelection = .budget(Self.budget)
        let sheets = SheetPresenter { store }
        sheets.chooseKindColorsOfSelectedBudget()
        #expect(sheets.sheet == nil)
        #expect(store.problem?.contains("支出の種別が分かりません") == true)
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
