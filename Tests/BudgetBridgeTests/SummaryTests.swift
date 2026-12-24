import BudgetBridgeFiles
import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeCore

@MainActor @Suite struct SummaryTests {
    private static let budgetA = FolderPath(["2026年度", "科研費A_1000円"])
    private static let budgetB = FolderPath(["2026年度", "科研費B_500円"])
    private static let bulb = FolderPath(budgetA.components + ["20_発注済", "2026-04-01_電球_300円"])

    private static func budget(_ name: String, _ cases: String...) -> FolderNode {
        .folder(name, [.folder("20_発注済", cases.map { .folder($0) }), .folder("80_完了")])
    }

    private static let tree = FolderNode.folder(
        "研究費",
        [
            .folder("2025年度", [budget("科研費A_10万円", "机_7円"), budget("寄附金")]),
            .folder(
                "2026年度", [budget("科研費A_1000円", "2026-04-01_電球_300円"), budget("科研費B_500円", "椅子_600円")]),
        ])

    private func store() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "SummaryTests-\(UUID().uuidString)"))
        let tree = Self.tree
        let store = LedgerStore(defaults: defaults, scan: { _, _ in FolderScan(root: tree, urls: [:]) })
        await store.choose(URL(filePath: "/ダミー/研究費"))
        return store
    }

    @Test("詳細は、その案件のある予算を見ているときだけ出す")
    func showsDetailOnlyOnItsBoard() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        #expect(store.edit != nil)
        // 選んだ直後は「すべての予算」
        #expect(store.selectedBudget == nil)
        #expect(store.shownEdit == nil)
        store.budgetSelection = .budget(Self.budgetA)
        #expect(store.shownEdit?.card.id == Self.bulb)
        store.budgetSelection = .budget(Self.budgetB)
        #expect(store.shownEdit == nil)
    }

    @Test("保存していない入力があれば、サマリーへ移っても詳細を出し続ける")
    func keepsUnsavedDetail() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.budgetA)
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机" }
        store.budgetSelection = .all
        #expect(store.shownEdit?.card.id == Self.bulb)
    }

    @Test("選んだ予算が見つからなければ、選んでいないものとして扱う")
    func missingBudget() async throws {
        let store = try await store()
        store.budgetSelection = .budget(FolderPath(["2026年度", "無い予算_1円"]))
        #expect(store.selectedBudget == nil)
    }

    @Test("与えられた広さを埋め、上の帯の位置を動かさない")
    func fillsSpace() async throws {
        let ledger = try #require(try await store().ledger)
        let space = CGSize(width: 800, height: 600)
        let view = SummaryView(periods: ledger.periodGroups, balance: ledger.balance(of:), open: { _ in })
        #expect(NSHostingController(rootView: view).sizeThatFits(in: space) == space)
    }

    private static func balance(_ budget: Int, _ deducted: Int) -> Balance {
        Balance(budget: budget, deducted: deducted, notDeducted: 0, uncounted: [])
    }

    @Test("棒は同じ縮尺で並べ、予算を超えた分を分ける")
    func barLengths() {
        let (inside, over) = (Self.balance(1000, 250), Self.balance(500, 2000))
        let scale = BudgetBar.scale(of: [inside, over])
        #expect(scale == 2000)
        let first = BudgetBar.Lengths(inside, scale: scale)
        #expect([first.used, first.remaining, first.over] == [0.125, 0.375, 0])
        let second = BudgetBar.Lengths(over, scale: scale)
        #expect([second.used, second.remaining, second.over] == [0.25, 0, 0.75])
        // 0 円の予算しか無くても、割り算で壊れない
        let zero = BudgetBar.Lengths(Self.balance(0, 0), scale: BudgetBar.scale(of: [Self.balance(0, 0)]))
        #expect([zero.used, zero.remaining, zero.over] == [0, 0, 0])
    }

    @Test(
        "輪は予算を 1 周とし、超えた分を 2 周目に分ける",
        arguments: [
            (1000, 0, 0, 0), (1000, 250, 0.25, 0), (1000, 1000, 1, 0), (1000, 1500, 1, 0.5),
            // 2 周を超えても、3 周目には回さない
            (1000, 5000, 1, 1),
            // 返金などで引いた額がマイナスでも、逆には塗らない
            (1000, -500, 0, 0),
        ] as [(Int, Int, Double, Double)])
    func ringArcs(budget: Int, deducted: Int, used: Double, over: Double) throws {
        let arcs = UsageRing.Arcs(ratio: try #require(Self.balance(budget, deducted).usedRatio))
        #expect([arcs.used, arcs.over] == [used, over])
    }

    @Test("0 円の予算では、輪の場所を取らない")
    func ringWithoutRatio() {
        let size = { (balance: Balance) in
            NSHostingController(rootView: UsageRing(balance: balance)).sizeThatFits(
                in: CGSize(width: 100, height: 100))
        }
        #expect(size(Self.balance(1000, 100)) == CGSize(width: 38, height: 38))
        #expect(size(Self.balance(0, 100)) == .zero)
    }

    @Test(
        "残りがあるのに 100%、超えたのに 100% とは書かない",
        arguments: [
            (1000, 999, "99% を引いた"), (1000, 1000, "100% を引いた"), (1000, 1001, "101% を引いた"),
            (0, 100, nil),
        ] as [(Int, Int, String?)])
    func usedText(budget: Int, deducted: Int, expected: String?) {
        #expect(Self.balance(budget, deducted).usedText == expected)
    }
}
