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

    @Test("予算と流れをまたいで、同じ名前の段階を合わせる")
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

    /// 段階だけを持つ予算を並べたときの、列の名前
    private func columns(_ budgets: [String]...) -> [String] {
        let folders = budgets.enumerated().map { index, stages in
            FolderNode.folder("予算\(index)_10万円", stages.map { .folder($0) })
        }
        return Board(budgets: ledger(folders).budgets).columns.map(\.name)
    }

    @Test("番号の付け方が予算ごとに違っても、それぞれの予算の中での前後を崩さない")
    func keepsOrderInEachBudget() {
        // 間に「内定」を足した予算は、後ろの番号がずれる
        let old = ["10_検討中", "15_見積中", "20_発注済", "80_完了"]
        let new = ["10_検討中", "20_見積中", "30_内定", "40_発注済", "50_完了"]
        #expect(columns(old, new) == ["検討中", "見積中", "内定", "発注済", "完了"])
        #expect(columns(new, old) == ["検討中", "見積中", "内定", "発注済", "完了"])
        #expect(columns(["15_確認済", "90_見送り"], ["20_発注済", "80_確認済"]) == ["発注済", "確認済", "見送り"])
    }

    @Test("同じ枝の列は続けて並べ、合流する段階をその後に置く")
    func branches() {
        let fork = ["10_見積中", "20b_発注済", "30b_請求書待ち", "20a_カード", "30a_明細待ち", "40_提出済"]
        let expected = ["見積中", "カード", "明細待ち", "発注済", "請求書待ち", "提出済"]
        #expect(columns(fork) == expected)
        #expect(columns(["15_見積中", "70_提出済"], fork) == expected)
    }

    @Test("どの予算でも枝が同じ列だけが、枝を持つ")
    func branchOfColumn() {
        let folders = [
            ["10_検討中", "20a_発注済", "20b_見送り"], ["10_検討中", "20_発注済", "30b_見送り"],
            ["10_検討中", "20a_発注済"],
        ].enumerated().map { index, stages in
            FolderNode.folder("予算\(index)_10万円", stages.map { .folder($0) })
        }
        let columns = Board(budgets: ledger(folders).budgets).columns
        #expect(columns.map(\.name) == ["検討中", "発注済", "見送り"])
        #expect(columns.map(\.branch) == [nil, nil, "b"])
    }

    @Test("どちらが先とも決まらない列は、番号の順に並べる")
    func unrelatedStages() {
        #expect(columns(["20_発注済", "80_完了"], ["10_申請済", "30_精算済"]) == ["申請済", "発注済", "精算済", "完了"])
        #expect(columns(["20_乙", "20_甲", "30_完了"], ["10_甲", "20_乙"]) == ["甲", "乙", "完了"])
    }

    @Test("予算どうしで順番が食い違っても、すべての列を 1 度ずつ並べる")
    func contradictingBudgets() {
        #expect(columns(["10_受取済", "20_発注済", "30_完了"], ["15_発注済", "25_受取済"]) == ["受取済", "発注済", "完了"])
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

    @Test("ラベルで絞ると、件数と小計は出ている案件の分だけになる。空になった列も同じ並びで残る")
    func filtered() {
        let ledger = ledger([
            .folder(
                "科研費A_10万円",
                [
                    .folder("10_検討中", [.folder("机_700円")]),
                    .folder(
                        "20_発注済",
                        [.folder("電球_500円_#カード"), .folder("工具_#カード"), .folder("棚"), .folder("本棚_900円")]),
                    .folder("80_完了"),
                ])
        ])
        var filter = LabelFilter()
        filter.toggle("カード")
        let columns = Board(budgets: ledger.budgets, filter: filter).columns
        #expect(columns.map(\.name) == ["検討中", "発注済", "完了"])
        #expect(columns.map(\.cards.count) == [0, 2, 0])
        #expect(columns.map(\.subtotal.yen) == [0, 500, 0])
        #expect(columns.map(\.subtotal.uncounted) == [0, 1, 0])

        filter.toggle("無い")
        #expect(Board(budgets: ledger.budgets, filter: filter).columns.map(\.cards.count) == [0, 0, 0])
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
