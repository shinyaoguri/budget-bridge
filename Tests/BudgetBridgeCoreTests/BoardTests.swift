import Testing

@testable import BudgetBridgeCore

@Suite struct BoardTests {
    private func ledger(_ budgets: [FolderNode]) -> Ledger {
        Ledger.read(root: .folder("研究費", budgets))
    }

    @Test("案件の無い段階も列になり、番号順に並ぶ")
    func emptyStages() {
        let ledger = ledger([
            .folder(
                "科研費A_10万円",
                [.folder("80_完了"), .folder("20_発注済", [.folder("Acme 電球_500円")]), .folder("10_検討中")])
        ])
        let columns = Board(budgets: ledger.budgets).columns
        #expect(columns.map(\.name) == ["検討中", "発注済", "完了"])
        #expect(columns.map(\.cards.count) == [0, 1, 0])
    }

    @Test("予算と流れをまたいで同じ名前の段階を合わせ、小さい方の番号で並べる")
    func mergesAcrossBudgets() {
        let ledger = ledger([
            .folder(
                "科研費A_10万円",
                [
                    .folder("30_発注済", [.folder("Acme 電球_500円")]), .folder("80_完了"),
                    .folder("出張", [.folder("40_発注済", [.folder("宿_900円")]), .folder("80_完了")]),
                ]),
            .folder(
                "科研費B_10万円",
                [.folder("20_発注済", [.folder("Acme 工具_800円")]), .folder("25_受取済"), .folder("80_完了")]),
            .folder("科研費C_10万円", [.folder("50_発注済"), .folder("80_完了")]),
        ])
        let columns = Board(budgets: ledger.budgets).columns
        #expect(columns.map(\.name) == ["発注済", "受取済", "完了"])
        #expect(columns[0].number == 20)
        #expect(Set(columns[0].cards.map(\.budgetName)) == ["科研費A", "科研費B"])
        #expect(columns[0].cards.count == 3)
    }

    @Test("番号が大きく違っても、名前が同じ段階は 1 列に合わせる")
    func mergesDistantNumbers() {
        let ledger = ledger([
            .folder("科研費A_10万円", [.folder("15_確認済"), .folder("90_見送り")]),
            .folder("科研費B_10万円", [.folder("20_発注済"), .folder("80_確認済")]),
        ])
        #expect(Board(budgets: ledger.budgets).columns.map(\.name) == ["確認済", "発注済", "見送り"])
    }

    @Test("渡した予算の段階と案件だけを並べる")
    func onlyGivenBudgets() {
        let ledger = ledger([
            .folder("科研費A_10万円", [.folder("20_発注済", [.folder("Acme 電球_500円")]), .folder("80_完了")]),
            .folder("科研費B_10万円", [.folder("30_受取済", [.folder("Acme 工具_800円")]), .folder("80_完了")]),
        ])
        let columns = Board(budgets: [ledger.budgets[1]]).columns
        #expect(columns.map(\.name) == ["受取済", "完了"])
        #expect(columns[0].cards.map(\.item.name.title) == ["Acme 工具"])
        #expect(Board(budgets: []).columns.isEmpty)
    }

    @Test("列の案件の金額を、予算をまたいで足す。約が 1 つでもあれば、小計も約にする")
    func subtotal() {
        let ledger = ledger([
            .folder(
                "科研費A_10万円",
                [
                    .folder("20_発注済", [.folder("Acme 電球_500円"), .folder("Acme 工具_1000円+200円")]),
                    .folder("30_受取済", [.folder("Acme 机_約3000円"), .folder("Acme 椅子_1円")]),
                ]),
            .folder("科研費B_10万円", [.folder("20_発注済", [.folder("宿_900円")]), .folder("80_完了")]),
        ])
        let columns = Board(budgets: ledger.budgets).columns
        #expect(columns.map(\.subtotal.yen) == [2600, 3001, 0])
        #expect(columns.map(\.subtotal.isApproximate) == [false, true, false])
        #expect(columns.map(\.subtotal.uncounted) == [0, 0, 0])
        #expect(Board(budgets: [ledger.budgets[1]]).columns[0].subtotal.yen == 900)
    }

    @Test("金額が無い案件と、金額を決めきれない案件は足さず、その数を持つ")
    func subtotalWithUncounted() {
        let ledger = ledger([
            .folder(
                "科研費A_10万円",
                [
                    .folder(
                        "20_発注済",
                        [
                            .folder("Acme 電球_500円"), .folder("Acme 工具"), .folder("Acme 机_$120"),
                            .folder("Acme 椅子_800円_900円"), .folder("Acme 棚_約700円のコピー"),
                        ]),
                    .folder("80_完了"),
                ])
        ])
        let column = Board(budgets: ledger.budgets).columns[0]
        #expect(column.cards.count == 5)
        #expect(column.subtotal.yen == 500)
        #expect(!column.subtotal.isApproximate)
        #expect(column.subtotal.uncounted == 4)
    }

    @Test("日付の古い順に並べ、日付の無いものは後ろに置く")
    func order() {
        let ledger = ledger([
            .folder(
                "科研費A_10万円",
                [
                    .folder(
                        "20_発注済",
                        [
                            .folder("Acme 10番_1円"), .folder("2026-12-22_新しい_1円"), .folder("Acme 9番_1円"),
                            .folder("2026-11-01_古い_1円"),
                        ]),
                    .folder("80_完了"),
                ])
        ])
        let cards = Board(budgets: ledger.budgets).columns[0].cards
        #expect(cards.map(\.item.name.title) == ["古い", "新しい", "Acme 9番", "Acme 10番"])
    }
}
