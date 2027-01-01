import SwiftUI
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeCore

/// 左の一覧と、予算の画面の上に出す金額
@Suite struct BudgetFiguresTests {
    private static func balance(
        _ budget: Int, _ deducted: Int, notDeducted: Int = 0, considering: Int = 0,
        consideringUncounted: Int = 0
    ) -> Balance {
        Balance(
            budget: budget, deducted: deducted, notDeducted: notDeducted, considering: considering,
            consideringUncounted: consideringUncounted, uncounted: [])
    }

    private static func figures(_ balance: Balance) -> [String] {
        BudgetHeader.Figure.all(of: balance).map { "\($0.name) \($0.yen)" }
    }

    @Test("検討中と見送りは、あるときだけ出し、同じ取引を 2 つに数えない")
    func figures() {
        #expect(Self.figures(Self.balance(1000, 0)) == ["予算 1000", "引いた額 0"])
        #expect(
            Self.figures(Self.balance(1000, 300, notDeducted: 200, considering: 200))
                == ["予算 1000", "引いた額 300", "検討中 200"])
        #expect(
            Self.figures(Self.balance(1000, 300, notDeducted: 200))
                == ["予算 1000", "引いた額 300", "見送り 200"])
        // 予算を超えていても、引いた額はそのまま出す
        #expect(
            Self.figures(Self.balance(1000, 1500, notDeducted: 250, considering: 200))
                == ["予算 1000", "引いた額 1500", "検討中 200", "見送り 50"])
    }

    @Test("検討中と見送りを、段階の並びで分ける")
    func figuresFromFolders() throws {
        let ledger = Ledger.read(
            root:
                .folder(
                    "研究費",
                    [
                        .folder(
                            "科研費A_1000円",
                            [
                                .folder("10_(検討中)", [.folder("机_200円")]),
                                .folder("20_発注済", [.folder("電球_300円")]),
                                .folder("90_(見送り)", [.folder("椅子_50円")]),
                            ])
                    ]))
        let budget = try #require(ledger.budgets.first)
        let balance = try #require(ledger.balance(of: budget))
        #expect(Self.figures(balance) == ["予算 1000", "引いた額 300", "検討中 200", "見送り 50"])
    }

    /// すべての種別と、種別の無い取引、2 つ付いた取引がある予算
    private static let manyKinds = FolderNode.folder(
        "研究費",
        [
            .folder(
                "科研費A_1200万円",
                [
                    .folder(
                        "20_発注済",
                        (ExpenseKinds.standard.names.map { "#\($0)" } + ["#旅費 #設備", "#展示"]).enumerated()
                            .map { .folder("物\($0.offset)_1234567円_\($0.element)") }),
                    .folder("80_完了"),
                ])
        ])

    @Test("種別ごとの額の、画面での名前")
    func kindNames() throws {
        let budget = try #require(Ledger.read(root: Self.manyKinds).budgets.first)
        let rows = KindSpending(of: budget.deductions, by: .standard).rows
        #expect(rows.map(\.group.name) == ExpenseKinds.standard.names + ["種別が 2 つ以上", "種別なし"])
    }

    @Test("種別の割合を書く。少しでも使っていれば、0% とは書かない")
    func kindShares() {
        let spending = KindSpending(
            of: [
                Budget.Deduction(yen: 1, labels: ["設備"]), Budget.Deduction(yen: 2_000, labels: ["旅費"]),
                Budget.Deduction(yen: 1_000, labels: []),
            ], by: .standard)
        #expect(
            spending.rows.map { spending.text(of: $0, .shown) } == [
                "設備 1円 (1% 未満)", "旅費 2,000円 (67%)", "種別なし 1,000円 (33%)",
            ])
        let refunded = KindSpending(
            of: [Budget.Deduction(yen: -5, labels: ["設備"]), Budget.Deduction(yen: 9, labels: ["旅費"])],
            by: .standard)
        #expect(!refunded.isDivisible)
        #expect(refunded.rows.map { refunded.text(of: $0, .shown) } == ["設備 -5円", "旅費 9円"])
    }

    @Test("予算の画面の上は、狭くてもその幅に収まる。はみ出すと、左の一覧が画面の外へ押し出される", arguments: [1000, 600, 280, 200])
    @MainActor func headerFitsWidth(width: Double) {
        let view = BudgetHeader(
            balance: Self.balance(
                12_000_000, 5_135_000, notDeducted: 1_650_000, considering: 1_130_000, consideringUncounted: 2
            ),
            kinds: Ledger.read(root: Self.manyKinds).budgets.first.map {
                KindSpending(of: $0.deductions, by: .standard)
            },
            schedule: BudgetSchedule(
                memo: .text(
                    (1...9).map { "とても長い名前の付いた締切\($0): 2026-12-0\($0)\n" }.joined() + "提出: 2026-11-31\n終了: 未定"
                ),
                fiscalYear: nil),
            today: .today)
        let size = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 1000))
        #expect(size.width <= width)
    }

    @Test("予算の行には、金額と引いた割合を書く。0 円の予算では、割合を書かない")
    func usageText() {
        #expect(Self.balance(1_200_000, 513_500).usageText(.shown) == "1,200,000円 の 42% を引いた")
        #expect(Self.balance(0, 100).usageText(.shown) == "0円")
    }

    @Test("まとまりの見出しには合計だと書き、金額のある予算が無ければ何も書かない")
    func periodTotal() throws {
        let stages: [FolderNode] = [.folder("20_発注済", [.folder("電球_300円")]), .folder("80_完了")]
        let groups = Ledger.read(
            root:
                .folder(
                    "研究費",
                    [
                        .folder("2025年度", [.folder("寄附金", stages)]),
                        .folder("2026年度", [.folder("科研費A_1000円", stages), .folder("科研費B_100円", stages)]),
                    ])
        ).periodGroups
        #expect(groups.map(\.displayName) == ["2025年度", "2026年度"])
        #expect(groups.map { $0.totalText(.shown) } == [nil, "合計の残り 500円"])
    }

    @Test("検討中の額に足していない取引があれば、件数を断る")
    func consideringNote() {
        #expect(Self.balance(1000, 0).consideringNote == nil)
        #expect(
            Self.balance(1000, 0, consideringUncounted: 2).consideringNote == "検討中のうち金額の無い 2 件は含まない")
    }
}
