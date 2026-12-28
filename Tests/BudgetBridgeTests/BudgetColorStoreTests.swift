import AppKit
import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeCore

/// 一時的に作った本物のフォルダで、予算に色を付ける
@MainActor @Suite final class BudgetColorStoreTests {
    private let root: URL
    private let undoManager = UndoManager()
    private let defaults: UserDefaults
    private static let budget = FolderPath(["2026年度", "A_10万円"])
    private static let (red, blue) = (
        BudgetColor(red: 193, green: 48, blue: 69), BudgetColor(red: 44, green: 142, blue: 254)
    )

    init() throws {
        defaults = TemporaryDefaults()
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for stage in ["20_発注済/電球_500円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "2026年度/A_10万円/\(stage)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func store() async -> LedgerStore {
        let store = LedgerStore(
            root: root, defaults: defaults, trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    /// 次に起動したときに読む色
    private var saved: BudgetColors { LedgerStore(root: root, defaults: defaults).preferences.budgetColors }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("付けた色を、フォルダに何も書かずに、次の起動でも保つ。外すと設定にも残さない")
    func remembers() async throws {
        let store = await store()
        let before = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
        store.setColor(Self.blue, of: Self.budget)
        await store.refresh()
        #expect(store.preferences.budgetColors[Self.budget] == Self.blue)
        #expect(saved == BudgetColors([Self.budget: Self.blue]))
        #expect(try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted() == before)
        store.setColor(nil, of: Self.budget)
        #expect(saved == BudgetColors())
        #expect(defaults.dictionary(forKey: "budgetColors")?.isEmpty == true)
    }

    @Test("色の変更を取り消してやり直せる。同じ色を選び直しても、取り消すものを増やさない")
    func undo() async {
        undoManager.groupsByEvent = false
        let store = await store()
        func grouped(_ change: () -> Void) {
            undoManager.beginUndoGrouping()
            change()
            undoManager.endUndoGrouping()
        }
        store.setColor(nil, of: Self.budget)
        #expect(!undoManager.canUndo)
        grouped { store.setColor(Self.blue, of: Self.budget) }
        grouped { store.setColor(Self.red, of: Self.budget) }
        undoManager.undo()
        #expect(saved[Self.budget] == Self.blue)
        undoManager.undo()
        #expect(saved[Self.budget] == nil)
        #expect(!undoManager.canUndo)
        undoManager.redo()
        #expect(saved[Self.budget] == Self.blue)
    }

    @Test("予算の名前と金額を変えても、その取り消しの後も、色を保つ")
    func renames() async throws {
        let store = await store()
        store.setColor(Self.blue, of: Self.budget)
        undoManager.removeAllActions()
        var edit = BudgetEdit(try #require(store.ledger?.budgets.first))
        edit.name = "Z"
        edit.amount = "20万円"
        try await store.save(edit)
        try await wait { store.ledger?.budgets.first?.name == "Z" }
        let renamed = try #require(store.ledger?.budgets.first?.path)
        #expect(saved == BudgetColors([renamed: Self.blue]))
        undoManager.undo()
        try await wait { store.ledger?.budgets.first?.name == "A" }
        #expect(saved == BudgetColors([Self.budget: Self.blue]))
    }

    @Test("読めない色が設定にあっても、ほかの色は読む")
    func unreadable() {
        let path = Self.budget.components
        defaults.set(
            [
                root.path: [
                    ["path": path, "color": "青"], ["path": path], ["color": "#000000"],
                    ["path": ["B_1円"], "color": "#2C8EFE"],
                ] as [[String: Any]]
            ], forKey: "budgetColors")
        #expect(saved == BudgetColors([FolderPath(["B_1円"]): Self.blue]))
    }

    @Test("色のシートは、今の色から始める")
    func opensWithCurrentColor() async throws {
        let store = await store()
        store.setColor(Self.blue, of: Self.budget)
        store.budgetSelection = .budget(Self.budget)
        let sheets = SheetPresenter { store }
        sheets.chooseColorOfSelectedBudget()
        guard case .budgetColor(let edit) = sheets.sheet else {
            Issue.record("色のシートではない")
            return
        }
        #expect(edit.budget == Self.budget)
        #expect(try edit.color() == Self.blue)
    }

    /// 輪の、真上から時計回りに 1/4 の所の色
    private func ringColor(_ colors: BudgetColors) throws -> BudgetColor {
        let balance = Balance(
            budget: 100, deducted: 90, notDeducted: 0, considering: 0, consideringUncounted: 0, uncounted: [])
        let renderer = ImageRenderer(
            content: UsageRing(balance: balance).budgetTint(Self.budget).environment(\.budgetColors, colors))
        let image = try #require(renderer.cgImage)
        // 描いた画像の色空間は環境で変わるので、sRGB の 1 画素に写してから読む
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { bytes in
            let context = try #require(
                CGContext(
                    data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: -26, y: -14, width: image.width, height: image.height))
        }
        return BudgetColor(red: pixel[0], green: pixel[1], blue: pixel[2])
    }

    @Test("左の一覧の輪を、予算に付けた色で塗る。ほかの予算の色は使わない")
    func paintsRing() throws {
        let painted = try ringColor(BudgetColors([Self.budget: Self.red]))
        for (found, expected) in [
            (painted.red, Self.red.red), (painted.green, Self.red.green), (painted.blue, Self.red.blue),
        ] { #expect(abs(Int(found) - Int(expected)) <= 4) }
        let plain = try ringColor(BudgetColors())
        #expect(plain != painted)
        #expect(try ringColor(BudgetColors([FolderPath(["B_1円"]): Self.red])) == plain)
    }
}
