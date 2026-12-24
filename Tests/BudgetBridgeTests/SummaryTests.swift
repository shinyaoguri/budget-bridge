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

    @Test("案件を選んでいなければ、詳細の欄を開こうとしても開かない")
    func keepsEmptyDetailClosed() async throws {
        let store = try await store()
        #expect(!store.settleDetail(isOpen: true))
        store.budgetSelection = .budget(Self.budgetA)
        #expect(!store.settleDetail(isOpen: true))
        store.selectedCase = Self.bulb
        #expect(store.settleDetail(isOpen: true))
    }

    @Test("詳細の欄を閉じると、案件を閉じる")
    func closesCaseWithDetail() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.budgetA)
        store.selectedCase = Self.bulb
        #expect(!store.settleDetail(isOpen: false))
        #expect(store.selectedCase == nil)
    }

    @Test("保存していない入力があれば、詳細の欄を閉じる前に確かめ、それまで開いておく")
    func confirmsBeforeClosingDetail() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.budgetA)
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机" }
        #expect(store.settleDetail(isOpen: false))
        #expect(store.heldSelection == HeldSelection(item: nil))
        #expect(store.shownEdit?.draft.title == "机")
        store.discardAndSelect()
        #expect(store.shownEdit == nil)
    }

    @Test("ほかの予算へ移って欄が閉じても、案件は閉じない。戻るとまた出る")
    func keepsCaseWhileAway() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.budgetA)
        store.selectedCase = Self.bulb
        store.budgetSelection = .budget(Self.budgetB)
        #expect(!store.settleDetail(isOpen: false))
        store.budgetSelection = .budget(Self.budgetA)
        #expect(store.shownEdit?.card.id == Self.bulb)
    }

    @Test("選んだ予算が見つからなければ、選んでいないものとして扱う")
    func missingBudget() async throws {
        let store = try await store()
        store.budgetSelection = .budget(FolderPath(["2026年度", "無い予算_1円"]))
        #expect(store.selectedBudget == nil)
    }

    @Test("手続きの途中の案件を押すと、その予算へ移って詳細を開き、隠していた絞り込みを外す")
    func showsUnderwayCase() async throws {
        let store = try await store()
        store.labelFilter.toggle("展示")
        let item = try #require(store.ledger?.underway.first { $0.id == Self.bulb })
        store.show(item.card)
        #expect(store.selectedBudget?.path == Self.budgetA)
        #expect(store.shownEdit?.card.id == Self.bulb)
        #expect(store.labelFilter.isEmpty)
    }

    @Test("ほかの案件に保存していない入力があれば、開く前に確かめる")
    func confirmsBeforeShowing() async throws {
        let store = try await store()
        store.budgetSelection = .budget(Self.budgetA)
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机" }
        let other = try #require(store.ledger?.underway.first { $0.name.title == "椅子" })
        store.show(other.card)
        #expect(store.heldSelection != nil)
        #expect(store.shownEdit?.card.id == Self.bulb)
        store.discardAndSelect()
        #expect(store.shownEdit?.card.id == other.id)
    }

    private static func today(_ year: Int, _ month: Int) throws -> CalendarDate {
        try #require(CalendarDate(year: year, month: month, day: 1))
    }

    @Test("与えられた広さを埋め、上の帯の位置を動かさない")
    func fillsSpace() async throws {
        let ledger = try #require(try await store().ledger)
        let space = CGSize(width: 800, height: 600)
        let view = SummaryView(
            ledger: ledger, today: try Self.today(2026, 12), openBudget: { _ in }, openCase: { _ in })
        #expect(NSHostingController(rootView: view).sizeThatFits(in: space) == space)
    }

    @Test("終わった年度は畳んでおく。すべて終わっていれば、いちばん新しいものを開く")
    func initiallyOpen() async throws {
        let periods = try #require(try await store().ledger).periodGroups
        let opened = { SummaryView.initiallyOpen(periods, on: $0) }
        let (older, newer) = (FolderPath(["2025年度"]), FolderPath(["2026年度"]))
        #expect(opened(try Self.today(2026, 3)) == [older, newer])
        #expect(opened(try Self.today(2026, 12)) == [newer])
        #expect(opened(try Self.today(2030, 1)) == [newer])
        #expect(SummaryView.initiallyOpen([], on: try Self.today(2026, 12)).isEmpty)
    }

    @Test("日付からの日数を書き、日付が無いか先の日付なら、日数と読めない形にする")
    func elapsedText() async throws {
        let underway = try #require(try await store().ledger).underway
        let bulb = try #require(underway.first { $0.id == Self.bulb })
        #expect(bulb.elapsedText(on: try Self.today(2026, 5)) == "30 日")
        #expect(bulb.elapsedText(on: try Self.today(2026, 4)) == "今日")
        #expect(bulb.elapsedText(on: try Self.today(2026, 3)) == "31 日後")
        #expect(bulb.place == "2026年度・科研費A")
        #expect(bulb.stageText == "発注済 → 完了")
        let desk = try #require(underway.first { $0.name.title == "机" })
        #expect(desk.elapsedText(on: try Self.today(2026, 5)) == "日付なし")
    }

    private static func balance(_ budget: Int, _ deducted: Int, considering: Int = 0) -> Balance {
        Balance(
            budget: budget, deducted: deducted, notDeducted: considering, considering: considering,
            consideringUncounted: 0, uncounted: [])
    }

    @Test("棒は予算ごとに割合で塗り、予算を超えた分を分ける")
    func barLengths() {
        let inside = BudgetBar.Lengths(Self.balance(1000, 250, considering: 500), elapsed: 0.5)
        #expect([inside.used, inside.considering, inside.remaining, inside.over] == [0.25, 0.5, 0.25, 0])
        #expect(inside.elapsed == 0.5)
        // 検討中の額は、残りに収まる分だけを塗る
        let tooMany = BudgetBar.Lengths(Self.balance(1000, 750, considering: 600), elapsed: nil)
        #expect([tooMany.used, tooMany.considering, tooMany.remaining, tooMany.over] == [0.75, 0.25, 0, 0])
        #expect(tooMany.elapsed == nil)
        let over = BudgetBar.Lengths(Self.balance(500, 2000, considering: 600), elapsed: 0.5)
        #expect([over.used, over.considering, over.remaining, over.over] == [0.25, 0, 0, 0.75])
        // 年度の経過は、予算の分の中で測る
        #expect(over.elapsed == 0.125)
        // 0 円の予算でも、割り算で壊れない
        let zero = BudgetBar.Lengths(Self.balance(0, 0), elapsed: 0.5)
        #expect([zero.used, zero.considering, zero.remaining, zero.over] == [0, 0, 0, 0])
        #expect(zero.elapsed == nil)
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

    @Test("輪は予算の目印なので、金額が無くても 0 円でも、同じ場所を取る")
    func ringWithoutRatio() {
        let size = { (balance: Balance?) in
            NSHostingController(rootView: UsageRing(balance: balance)).sizeThatFits(
                in: CGSize(width: 100, height: 100))
        }
        let expected = CGSize(width: 28, height: 28)
        #expect(size(Self.balance(1000, 100)) == expected)
        #expect(size(Self.balance(0, 100)) == expected)
        #expect(size(nil) == expected)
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
