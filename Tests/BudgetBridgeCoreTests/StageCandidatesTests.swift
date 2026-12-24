import Testing

@testable import BudgetBridgeCore

@Suite struct StageCandidatesTests {
    private func ledger(_ budgets: [String: [String]]) -> Ledger {
        Ledger.read(
            root: .folder(
                "研究費",
                budgets.sorted { $0.key < $1.key }.map { name, stages in
                    .folder(name + "_10万円", stages.map { .folder($0) })
                }))
    }

    private func names(_ budgets: [String: [String]], like model: String? = nil) -> [String] {
        StageCandidates(in: ledger(budgets), like: model.map { FolderPath([$0 + "_10万円"]) }).all.map(\.name)
    }

    private func rows(_ names: String...) -> [NewStage] { names.map { NewStage(name: $0) } }

    @Test("予算が無ければ、基本の段階だけになる")
    func standard() {
        let candidates = StageCandidates(in: Ledger())
        #expect(candidates.all.map(\.name) == ["未整理", "検討中", "発注済", "完了"])
        #expect(candidates.all.map(\.deducts) == [false, false, true, true])
        #expect(candidates.unused(in: rows("未整理", "検討中", "発注済", "完了")).isEmpty)
        // 外した段階は、候補に戻る
        #expect(candidates.unused(in: rows("検討中", "発注済")).map(\.name) == ["未整理", "完了"])
    }

    @Test("ほかの予算の段階が、手続きの順に入る。隣に知っている段階が無ければ最後に置く")
    func merge() {
        #expect(
            names(["A": ["10_受信", "20_検討中", "30_見積中", "40_発注済", "50_受取済", "60_提出済"]])
                == ["未整理", "受信", "検討中", "見積中", "発注済", "受取済", "提出済", "完了"])
        #expect(names(["A": ["10_申請", "20_精算"]]) == ["未整理", "検討中", "発注済", "完了", "申請", "精算"])
        #expect(
            names(["A": ["10_発注済", "20_受取済"], "B": ["10_受取済", "20_提出済", "30_完了"]])
                == ["未整理", "検討中", "発注済", "受取済", "提出済", "完了"])
    }

    @Test("書き方だけが違う名前は 1 つにし、順番が食い違っても重ならない")
    func duplicates() {
        #expect(
            names(["A": ["10_Done", "20_完了"], "B": ["10_ｄone", "20_完了"]], like: "A")
                == ["未整理", "検討中", "発注済", "Done", "完了"])
        #expect(
            names(["A": ["10_完了", "20_甲", "30_検討中", "40_乙"], "B": ["10_乙", "20_検討中", "30_甲"]], like: "A")
                == ["未整理", "検討中", "乙", "発注済", "完了", "甲"])
    }

    @Test("選んでいる予算、無ければ最後の予算の順番と、残額から引くかに合わせる。基本の段階の値は変わらない")
    func model() {
        let ledger = ledger(["A": ["10_検討中", "20_(見送り)", "30_完了"], "B": ["10_検討中", "20_完了", "30_見送り"]])
        let last = StageCandidates(in: ledger)
        #expect(last.all.map(\.name) == ["未整理", "検討中", "発注済", "完了", "見送り"])
        #expect(last.all.last?.deducts == true)
        let first = StageCandidates(in: ledger, like: FolderPath(["A_10万円"]))
        #expect(first.all.map(\.name) == ["未整理", "検討中", "見送り", "発注済", "完了"])
        #expect(first.all.map(\.deducts) == [false, false, false, true, true])
    }

    @Test("引かずに終わる段階は最後に置き、足しても検討中と数えない")
    func skipped() throws {
        let source = ledger(["A": ["10_検討中", "20_発注済", "30a_受取済", "30b_(見送り)"]])
        let candidates = StageCandidates(in: source)
        #expect(candidates.all.map(\.name) == ["未整理", "検討中", "発注済", "受取済", "完了", "見送り"])
        var new = NewBudget(in: Ledger(), today: .init(year: 2026, month: 4, day: 1)!)
        new.name = "B"
        candidates.add(try #require(candidates.all.last), to: &new.stages)
        let plan = try new.plan(in: Ledger(), rootName: "研究費")
        let stages = plan.stages.compactMap { Stage(folderName: $0.name) }
        #expect(stages.last?.name == "見送り")
        #expect(StageOrder(stages).progress(at: try #require(stages.last)) == .dropped)
    }

    @Test("流れに分かれた予算の段階も入る。かっこの片方が欠けた名前は入れない")
    func flows() {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "A_10万円",
                        [
                            .folder("出張", [.folder("10_検討中"), .folder("20_申請")]),
                            .folder("物品", [.folder("10_発注済"), .folder("20_受取済"), .folder("30_(仮")]),
                        ])
                ]))
        #expect(
            StageCandidates(in: ledger).all.map(\.name) == ["未整理", "検討中", "申請", "発注済", "受取済", "完了"])
    }

    @Test("候補は手続きの順に合う位置に入り、枝は直前の段階に合わせる。並べたものは候補から消える")
    func add() throws {
        let candidates = StageCandidates(
            in: ledger(["A": ["10_受信", "20_検討中", "30_見積中", "40_発注済", "50_受取済", "60_完了"]]))
        func added(_ name: String, to rows: [NewStage]) throws -> [NewStage] {
            var rows = rows
            let candidate = try #require(candidates.unused(in: rows).first { $0.name == name })
            // 前もって見せる位置と、入る位置が同じになる
            let place = candidates.place(for: candidate, in: rows)
            defer { #expect(rows[place.index].name == name) }
            candidates.add(candidate, to: &rows)
            #expect(!candidates.unused(in: rows).contains { $0.name == name })
            return rows
        }
        #expect(try added("受取済", to: rows("検討中", "発注済", "完了")).map(\.name) == ["検討中", "発注済", "受取済", "完了"])
        // 直前の段階が無ければ、その前の段階を探す
        #expect(try added("受取済", to: rows("検討中", "完了")).map(\.name) == ["検討中", "受取済", "完了"])
        #expect(try added("未整理", to: rows("検討中", "完了")).map(\.name) == ["未整理", "検討中", "完了"])
        #expect(try added("受取済", to: rows("相談")).map(\.name) == ["相談", "受取済"])
        #expect(try added("受取済", to: []).map(\.name) == ["受取済"])
        #expect(try !added("検討中", to: rows("完了"))[0].deducts)

        var forked = rows("検討中", "発注済", "見送り", "完了")
        forked[1].branch = "a"
        forked[2].branch = "b"
        #expect(try added("受取済", to: forked).map(\.branch) == [nil, "a", "a", "b", nil])
        #expect(try added("見積中", to: forked).map(\.branch) == [nil, nil, "a", "b", nil])
    }

    @Test(
        "打った名前と似た候補を知らせる",
        arguments: [
            ("発注済み", "発注済"), ("発注", "発注済"), ("事務提出済", "提出済"), ("done", "Done"),
            // 候補と同じ、似ていない、1 文字、空、読み直すと同じになる
            ("発注済", nil), ("受取済", nil), ("済", nil), (" ", nil), ("Ｄｏｎｅ", nil),
        ] as [(String, String?)])
    func similar(name: String, expected: String?) {
        let candidates = StageCandidates(in: ledger(["A": ["10_検討中", "20_提出済", "30_Done"]]))
        let row = NewStage(name: name)
        #expect(candidates.similar(to: row, in: rows("検討中") + [row])?.name == expected)
    }

    @Test("もう並べた候補と、前からある名前については知らせない")
    func notSimilar() throws {
        let ledger = ledger(["A": ["10_検討中", "20_発注済み"], "B": ["10_検討中", "20_提出済"]])
        let budget = try #require(ledger.budgets.first { $0.name == "A" })
        var stages = try #require(BudgetEdit(budget)).flows[0].stages
        let candidates = StageCandidates(in: ledger, like: budget.path)
        #expect(candidates.similar(to: stages[1], in: stages) == nil)
        stages[1].name = "提出済み"
        let similar = try #require(candidates.similar(to: stages[1], in: stages))
        #expect(similar.name == "提出済")
        #expect(candidates.similar(to: stages[1], in: stages + rows("提出済")) == nil)
        // すでにある段階の、残額から引くかは変えない
        stages[1].deducts = false
        stages[1].use(similar)
        #expect(stages[1].name == "提出済")
        #expect(!stages[1].deducts)
    }
}
