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
    private static let budget = FolderPath(["2026年度", "A_10万円"])
    private static let (red, blue) = (
        BudgetColor(red: 193, green: 48, blue: 69), BudgetColor(red: 44, green: 142, blue: 254)
    )

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for stage in ["20_発注済/電球_500円", "80_完了"] {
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

    private var folder: URL { root.appending(path: "2026年度/A_10万円") }
    private var memo: String? {
        try? String(contentsOf: folder.appending(path: "メモ.txt"), encoding: .utf8)
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: folder.appending(path: "メモ.txt"))
    }

    /// 画面と同じく、今の色から始める
    private func edit(_ store: LedgerStore, _ color: BudgetColor?) throws -> BudgetColorEdit {
        let budget = try #require(store.ledger?.budgets.first)
        var edit = BudgetColorEdit(budget, color: store.ledger?.budgetColors[budget.path])
        edit.input.choose(color)
        return edit
    }

    private func color(_ store: LedgerStore) -> BudgetColor? { store.ledger?.budgetColors.values.first }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("付けた色を予算のメモに書き、同じフォルダを開いた別の Mac でも同じ色になる。取り消してやり直せる")
    func shares() async throws {
        let store = await store()
        try await store.save(edit(store, Self.blue))
        #expect(memo == "色: #2C8EFE\n")
        try await wait { color(store) == Self.blue }
        #expect(color(await self.store()) == Self.blue)

        undoManager.undo()
        try await wait { color(store) == nil }
        #expect(memo == nil)
        undoManager.redo()
        try await wait { color(store) == Self.blue }
        #expect(store.problem == nil)
    }

    @Test("同じ色を選び直しても、何も書かず、取り消すものも増やさない")
    func unchanged() async throws {
        try write("色：#2c8efe")
        let store = await store()
        try await store.save(edit(store, Self.blue))
        #expect(memo == "色：#2c8efe")
        #expect(!undoManager.canUndo)
    }

    @Test("シートを開いた後に別の Mac で書き足された日付を残す")
    func keepsOthers() async throws {
        let store = await store()
        let edit = try edit(store, Self.blue)
        try write("終了: 2027-01-31\n")
        await store.refresh()
        try await wait { store.ledger?.budgetMemos[Self.budget] == .text("終了: 2027-01-31\n") }
        try await store.save(edit)
        #expect(memo == "終了: 2027-01-31\n色: #2C8EFE\n")
    }

    @Test("読み直す前にほかで書き換えられていれば、上書きせずに理由を出す")
    func changedElsewhere() async throws {
        let store = await store()
        let edit = try edit(store, Self.blue)
        try write("ほかで書いた")
        let refusal = await #expect(throws: ChangeRefusal.self) { try await store.save(edit) }
        #expect(refusal?.message.contains("ほかで書き換えられた") == true)
        #expect(memo == "ほかで書いた")
        // 読み直した後なら、足して書ける
        try await wait { store.ledger?.budgetMemos[Self.budget] == .text("ほかで書いた") }
        try await store.save(edit)
        #expect(memo == "色: #2C8EFE\n\nほかで書いた")
    }

    @Test("UTF-8 で読めないメモは、書き換えずに理由を出す")
    func unsupported() async throws {
        let data = Data([0x82, 0xA0, 0xFF])
        try data.write(to: folder.appending(path: "メモ.txt"))
        let store = await store()
        await #expect(throws: ChangeRefusal(message: "「メモ.txt」が UTF-8 のテキストではないので、色を変えられません")) {
            try await store.save(edit(store, Self.blue))
        }
        #expect(try Data(contentsOf: folder.appending(path: "メモ.txt")) == data)
    }

    @Test("アプリの外で予算の名前を変えても、色は付いたまま")
    func renamedOutside() async throws {
        let store = await store()
        try await store.save(edit(store, Self.blue))
        // 保存した後の読み直しが続いている間は、`refresh` を呼んでも読まない
        try await wait { color(store) == Self.blue }
        try FileManager.default.moveItem(at: folder, to: root.appending(path: "2026年度/Z_20万円"))
        await store.refresh()
        #expect(store.ledger?.budgetColors == [FolderPath(["2026年度", "Z_20万円"]): Self.blue])
    }

    @Test("色のシートは、今の色から始める")
    func opensWithCurrentColor() async throws {
        try write("色: #2C8EFE\n")
        let store = await store()
        store.budgetSelection = .budget(Self.budget)
        let sheets = SheetPresenter { store }
        sheets.chooseColorOfSelectedBudget()
        guard case .budgetColor(let edit) = sheets.sheet else {
            Issue.record("色のシートではない")
            return
        }
        #expect(edit.budget == Self.budget)
        #expect(try edit.input.color() == Self.blue)
    }

    /// 輪の、真上から時計回りに 1/4 の所の色
    private func ringColor(_ colors: [FolderPath: BudgetColor]) throws -> BudgetColor {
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
        let painted = try ringColor([Self.budget: Self.red])
        for (found, expected) in [
            (painted.red, Self.red.red), (painted.green, Self.red.green), (painted.blue, Self.red.blue),
        ] { #expect(abs(Int(found) - Int(expected)) <= 4) }
        let plain = try ringColor([:])
        #expect(plain != painted)
        #expect(try ringColor([FolderPath(["B_1円"]): Self.red]) == plain)
    }
}
