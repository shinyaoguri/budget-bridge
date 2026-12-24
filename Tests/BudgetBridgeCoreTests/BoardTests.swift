import Testing

@testable import BudgetBridgeCore

@Suite struct BoardTests {
    /// 中に置いたものを 1 つの予算として読み、列に並べる
    private func columns(
        _ folders: [FolderNode], filter: LabelFilter = LabelFilter()
    ) throws -> [Board.Column] {
        let ledger = Ledger.read(root: .folder("研究費", [.folder("科研費A_10万円", folders)]))
        try #require(ledger.budgets.count == 1)
        return Board(budget: ledger.budgets[0], filter: filter).columns
    }

    /// 段階だけを、流れごとに並べたときの列の名前
    private func names(_ stages: [String], flow: [String] = []) throws -> [String] {
        try columns(folders(stages, flow: flow)).map(\.name)
    }

    private func folders(_ stages: [String], flow: [String]) -> [FolderNode] {
        stages.map { .folder($0) } + (flow.isEmpty ? [] : [.folder("出張", flow.map { .folder($0) })])
    }

    @Test("案件の無い段階も列になり、番号順に並ぶ")
    func emptyStages() throws {
        let columns = try columns([
            .folder("80_完了"), .folder("20_発注済", [.folder("Acme 電球_500円")]), .folder("10_検討中"),
        ])
        #expect(columns.map(\.name) == ["検討中", "発注済", "完了"])
        #expect(columns.map(\.cards.count) == [0, 1, 0])
    }

    @Test("流れをまたいで、同じ名前の段階を合わせる")
    func mergesAcrossFlows() throws {
        let columns = try columns([
            .folder("30_発注済", [.folder("Acme 電球_500円")]), .folder("80_完了"),
            .folder(
                "出張", [.folder("40_発注済", [.folder("宿_900円")]), .folder("50_精算済"), .folder("80_完了")]),
        ])
        #expect(columns.map(\.name) == ["発注済", "精算済", "完了"])
        #expect(columns[0].cards.map(\.item.flow) == [nil, "出張"])
        #expect(columns[0].subtotal.yen == 1400)
    }

    @Test("流れによって番号が違う段階は、小さいほうの番号の位置に置く")
    func smallestNumber() throws {
        let stages = ["20_発注済", "80_確認済"]
        #expect(try names(stages, flow: ["15_確認済", "90_見送り"]) == ["確認済", "発注済", "見送り"])
        #expect(try names(stages, flow: ["85_確認済", "90_見送り"]) == ["発注済", "確認済", "見送り"])
    }

    @Test("同じ枝の列は続けて並べ、合流する段階をその後に置く")
    func branches() throws {
        let fork = ["10_見積中", "20b_発注済", "30b_請求書待ち", "20a_カード", "30a_明細待ち", "40_提出済"]
        #expect(try names(fork) == ["見積中", "カード", "明細待ち", "発注済", "請求書待ち", "提出済"])
    }

    @Test("どの流れでも枝が同じ列だけが、枝を持つ")
    func branchOfColumn() throws {
        let columns = try columns(
            folders(["10_検討中", "20a_発注済", "20b_見送り"], flow: ["10_検討中", "20_発注済", "30b_見送り"]))
        #expect(columns.map(\.name) == ["検討中", "発注済", "見送り"])
        #expect(columns.map(\.branch) == [nil, nil, "b"])
    }

    @Test("番号が同じ段階は、名前の順に並べる")
    func sameNumber() throws {
        #expect(try names(["20_甲", "20_乙", "30_完了"]) == ["乙", "甲", "完了"])
    }

    @Test("約が 1 つでもあれば、小計も約にする")
    func subtotal() throws {
        let columns = try columns([
            .folder("20_発注済", [.folder("Acme 電球_500円"), .folder("Acme 工具_1000円+200円")]),
            .folder("30_受取済", [.folder("Acme 机_約3000円"), .folder("Acme 椅子_1円")]), .folder("80_完了"),
        ])
        #expect(columns.map(\.subtotal.yen) == [1700, 3001, 0])
        #expect(columns.map(\.subtotal.isApproximate) == [false, true, false])
        #expect(columns.map(\.subtotal.uncounted) == [0, 0, 0])
    }

    @Test("金額が無い案件と、金額を決めきれない案件は足さず、その数を持つ")
    func subtotalWithUncounted() throws {
        let column = try columns([
            .folder(
                "20_発注済",
                [
                    .folder("Acme 電球_500円"), .folder("Acme 工具"), .folder("Acme 机_$120"),
                    .folder("Acme 椅子_800円_900円"), .folder("Acme 棚_約700円のコピー"),
                ]),
            .folder("80_完了"),
        ])[0]
        #expect(column.cards.count == 5)
        #expect(column.subtotal.yen == 500)
        #expect(!column.subtotal.isApproximate)
        #expect(column.subtotal.uncounted == 4)
    }

    @Test("ラベルで絞ると、件数と小計は出ている案件の分だけになる。空になった列も同じ並びで残る")
    func filtered() throws {
        let folders: [FolderNode] = [
            .folder("10_検討中", [.folder("机_700円")]),
            .folder(
                "20_発注済", [.folder("電球_500円_#カード"), .folder("工具_#カード"), .folder("棚"), .folder("本棚_900円")]),
            .folder("80_完了"),
        ]
        var filter = LabelFilter()
        filter.toggle("カード")
        let filtered = try columns(folders, filter: filter)
        #expect(filtered.map(\.name) == ["検討中", "発注済", "完了"])
        #expect(filtered.map(\.cards.count) == [0, 2, 0])
        #expect(filtered.map(\.subtotal.yen) == [0, 500, 0])
        #expect(filtered.map(\.subtotal.uncounted) == [0, 1, 0])

        filter.toggle("無い")
        #expect(try columns(folders, filter: filter).map(\.cards.count) == [0, 0, 0])
    }

    @Test("日付の古い順に並べ、日付の無いものは後ろに置く")
    func order() throws {
        let cards = try columns([
            .folder(
                "20_発注済",
                [
                    .folder("Acme 10番_1円"), .folder("2026-12-22_新しい_1円"), .folder("Acme 9番_1円"),
                    .folder("2026-11-01_古い_1円"),
                ]),
            .folder("80_完了"),
        ])[0].cards
        #expect(cards.map(\.item.name.title) == ["古い", "新しい", "Acme 9番", "Acme 10番"])
    }
}
