import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge

/// 右の画面の帯とボタンを、いつ出すか
@MainActor @Suite struct NoticeBarTests {
    private static let budget = FolderPath(["科研費A_1000円"])
    private static let bulb = FolderPath(budget.components + ["20_発注済", "電球_300円"])

    private static func tree(ordered: [FolderNode], extra: [FolderNode] = []) -> FolderNode {
        .folder(
            "研究費",
            [.folder("科研費A_1000円", [.folder("20_発注済", ordered), .folder("80_完了")])] + extra)
    }

    private func store(_ trees: FolderNode?...) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "NoticeBarTests-\(UUID().uuidString)"))
        let remaining = Trees(trees)
        let store = LedgerStore(
            defaults: defaults,
            scan: { _, _ in
                guard let tree = remaining.next() else { throw CocoaError(.fileReadNoSuchFile) }
                return FolderScan(root: tree, urls: [:])
            })
        await store.choose(URL(filePath: "/ダミー/研究費"))
        return store
    }

    /// 読むたびに 1 つずつ返す。`nil` なら読めない
    private final class Trees: @unchecked Sendable {
        private let lock = NSLock()
        private var trees: [FolderNode?]
        init(_ trees: [FolderNode?]) { self.trees = trees }
        func next() -> FolderNode? { lock.withLock { trees.count > 1 ? trees.removeFirst() : trees[0] } }
    }

    private func isNeeded(_ store: LedgerStore, scope: FolderPath = FolderPath()) throws -> Bool {
        let ledger = try #require(store.ledger)
        return NoticeBar.isNeeded(for: Notices(ledger: ledger, scope: scope), in: store)
    }

    @Test("知らせることが無ければ、帯を出さない")
    func hiddenWithoutNotices() async throws {
        #expect(try !isNeeded(await store(Self.tree(ordered: [.folder("電球_300円")]))))
    }

    @Test("数えていない案件があれば、その予算を見ているときも出す")
    func shownForUncounted() async throws {
        let store = try await store(Self.tree(ordered: [.folder("見本")]))
        #expect(try isNeeded(store))
        #expect(try isNeeded(store, scope: Self.budget))
        #expect(try !isNeeded(store, scope: FolderPath(["科研費B_1000円"])))
    }

    @Test("対象外にしたものだけでも、元に戻せるように出す")
    func shownForExcluded() async throws {
        let tree = Self.tree(ordered: [.folder("電球_300円")], extra: [.folder("_写真")])
        #expect(try isNeeded(await store(tree)))
    }

    @Test("操作の失敗、結果の知らせ、読み直しの失敗があれば出す")
    func shownForMessages() async throws {
        let tree = Self.tree(ordered: [.folder("電球_300円")])
        let store = try await store(tree, nil)
        store.problem = "動かせませんでした"
        #expect(try isNeeded(store))
        store.problem = nil
        store.notice = "書類を足しました"
        #expect(try isNeeded(store))
        store.notice = nil
        #expect(try !isNeeded(store))
        await store.refresh()
        #expect(store.failure != nil)
        #expect(try isNeeded(store))
    }

    @Test("予算が無いか、入力を捨てるかを確かめている間は、案件を作れない")
    func canCreateCase() async throws {
        #expect(try await !store(.folder("研究費")).canCreateCase)
        let store = try await store(Self.tree(ordered: [.folder("電球_300円"), .folder("工具_200円")]))
        #expect(store.canCreateCase)
        store.budgetSelection = .budget(Self.budget)
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机" }
        store.selectedCase = FolderPath(Self.budget.components + ["20_発注済", "工具_200円"])
        #expect(store.heldSelection != nil)
        #expect(!store.canCreateCase)
    }

    @Test("カードは、ライトでもダークでも、載せる面より明るい", arguments: [NSAppearance.Name.aqua, .darkAqua])
    func raisedIsLighterThanWell(appearance: NSAppearance.Name) throws {
        let window = try #require(NSAppearance(named: appearance))
        var (well, raised) = (0.0, 0.0)
        window.performAsCurrentDrawingAppearance {
            // 半透明の色なので、ウィンドウの地に重ねた明るさで比べる
            let ground = Self.brightness(
                NSColor(Look.well), over: Self.brightness(.windowBackgroundColor, over: 0))
            well = ground
            raised = Self.brightness(NSColor(Look.raised), over: ground)
        }
        #expect(raised > well)
    }

    private static func brightness(_ color: NSColor, over ground: Double) -> Double {
        guard let color = color.usingColorSpace(.deviceRGB) else { return .nan }
        return color.brightnessComponent * color.alphaComponent + ground * (1 - color.alphaComponent)
    }
}
