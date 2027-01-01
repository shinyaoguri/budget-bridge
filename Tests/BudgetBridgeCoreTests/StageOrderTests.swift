import Testing

@testable import BudgetBridgeCore

@Suite struct StageOrderTests {
    /// 段階ごとの、次の段階の名前
    private func next(_ folderNames: [String]) throws -> [String: [String]] {
        let stages = try folderNames.map { try #require(Stage(folderName: $0)) }
        let order = StageOrder(stages)
        return Dictionary(uniqueKeysWithValues: stages.map { ($0.name, order.next(after: $0).map(\.name)) })
    }

    @Test("分岐の中は枝ごとに進み、先の共通の段階で合流する。枝の長さは違ってよい")
    func fork() throws {
        let names = ["50_提出済", "30b_発注済", "20_見積中", "40a_明細待ち", "30a_カード", "45a_明細確認"]
        #expect(
            try next(names) == [
                "見積中": ["カード", "発注済"], "カード": ["明細待ち"], "明細待ち": ["明細確認"], "明細確認": ["提出済"],
                "発注済": ["提出済"], "提出済": [],
            ])
        let stages = try names.map { try #require(Stage(folderName: $0)) }
        #expect(StageOrder(stages).stages.map(\.name) == ["見積中", "カード", "明細待ち", "明細確認", "発注済", "提出済"])
    }

    @Test("枝が無ければ、番号の順に 1 つずつ進む")
    func line() throws {
        #expect(try next(["80_完了", "10_検討中", "20_発注済"]) == ["検討中": ["発注済"], "発注済": ["完了"], "完了": []])
        #expect(StageOrder([]).stages.isEmpty)
    }

    @Test("枝が 1 本だけなら、通るか飛ばすかを選べる")
    func optional() throws {
        #expect(
            try next(["10_受取済", "20a_印刷済", "30a_押印済", "40_提出済"]) == [
                "受取済": ["印刷済", "提出済"], "印刷済": ["押印済"], "押印済": ["提出済"], "提出済": [],
            ])
    }

    @Test("始まりと終わりでも分かれ、合流した後に同じ英字をもう一度使える")
    func edges() throws {
        #expect(
            try next(["10a_甲", "10b_乙", "20_合流", "30a_完了", "30b_見送り"]) == [
                "甲": ["合流"], "乙": ["合流"], "合流": ["完了", "見送り"], "完了": [], "見送り": [],
            ])
    }

    @Test("番号が同じ段階は、どちらが先とも決めない")
    func sameNumber() throws {
        #expect(
            try next(["10_検討中", "20_甲", "20_乙", "30a_丙", "30a_丁", "30b_戊", "40_完了"]) == [
                "検討中": ["乙", "甲"], "甲": ["丁", "丙", "戊"], "乙": ["丁", "丙", "戊"], "丙": ["完了"], "丁": ["完了"],
                "戊": ["完了"], "完了": [],
            ])
    }

    @Test("取引の次の段階は、同じ流れの中から選ぶ")
    func budget() throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "科研費A_10万円",
                        [
                            .folder("10_検討中", [.folder("電球_500円")]), .folder("20a_発注済"), .folder("20b_見送り"),
                            .folder("出張", [.folder("10_検討中", [.folder("宿_900円")]), .folder("30_精算済")]),
                        ])
                ]))
        let budget = try #require(ledger.budgets.first)
        let next = budget.cases.map { item in budget.stages(after: item).map(\.path.description) }
        #expect(
            Set(next) == [
                ["科研費A_10万円 > 20a_発注済", "科研費A_10万円 > 20b_見送り"], ["科研費A_10万円 > 出張 > 30_精算済"],
            ])
    }

    @Test("流れは、フォルダの並びのまま 1 度ずつ出す。文字コードの順にすると、Finder や編集の画面と並びが変わる")
    func flows() throws {
        func flow(_ name: String) -> FolderNode { .folder(name, [.folder("10_検討中"), .folder("30_精算済")]) }
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "科研費A_10万円", [.folder("10_検討中"), .folder("20_発注済"), flow("出張 9月"), flow("出張 10月")])
                ]))
        let budget = try #require(ledger.budgets.first)
        #expect(budget.flows == [nil, "出張 9月", "出張 10月"])
        #expect(BudgetEdit(budget).flows.map(\.name) == budget.flows)
    }
}
