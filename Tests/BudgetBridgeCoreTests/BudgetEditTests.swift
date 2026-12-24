import Testing

@testable import BudgetBridgeCore

@Suite struct BudgetEditTests {
    private static let year = FolderPath(["2026年度"])

    private static func ledger(
        _ budget: String = "科研費A_10万円", stages: [String] = ["10_検討中", "３０＿発注済", "50b_完了"],
        flows: [String: [String]] = [:], rules: String = "", excluded: [FolderPath] = []
    ) -> Ledger {
        let own = stages.map { FolderNode.folder($0) }
        let nested = flows.map { FolderNode.folder($0.key, $0.value.map { .folder($0) }) }
        let other = FolderNode.folder("科研費B_5万円", [.folder("10_検討中"), .folder("80_完了")])
        return Ledger.read(
            root: .folder("研究費", [.folder("2026年度", [.folder(budget, own + nested), other])]),
            excluded: Set(excluded), rules: [year.appending(budget): BalanceRules(text: rules)])
    }

    private static func edit(_ ledger: Ledger) throws -> BudgetEdit {
        let budget = try #require(ledger.budgets.first { $0.path.name?.hasPrefix("科研費B") == false })
        return try #require(BudgetEdit(budget))
    }

    /// `#expect` の中では、書き換える関数を直接呼べない
    private static func rename(_ rules: inout BalanceRules, _ names: [StageRename]) -> String? {
        rules.rename(names)
    }

    private static func rename(_ list: inout ExclusionList, _ renames: [FolderRename]) -> Bool {
        list.rename(renames)
    }

    private static func names(_ plan: BudgetEdit.Plan) -> [String] {
        plan.renames.map { "\($0.from.name ?? "") → \($0.to.name ?? "")" }
    }

    private static func problem(
        _ edit: BudgetEdit, in ledger: Ledger, rootName: String = "研究費", excluded: [FolderPath] = []
    ) -> BudgetProblem? {
        do throws(BudgetProblem) {
            _ = try edit.plan(in: ledger, rootName: rootName, excluded: excluded)
            return nil
        } catch { return error }
    }

    @Test("何も変えなければ、書き方が標準と違う名前もそのまま残す")
    func unchanged() throws {
        let ledger = Self.ledger("科研費A 100,000円")
        let edit = try Self.edit(ledger)
        #expect(edit.name == "科研費A")
        #expect(edit.amount == "10万円")
        #expect(edit.flows.map { $0.stages.map(\.name) } == [["検討中", "発注済", "完了"]])
        #expect(try edit.plan(in: ledger, rootName: "研究費").isEmpty)
    }

    @Test("段階の番号と枝は残して名前だけを変え、予算のフォルダは最後に変える")
    func rename() throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.name = " 基盤研究 "
        edit.amount = "1234567"
        edit.flows[0].stages[1].name = " 注文済 "
        edit.flows[0].stages[2].name = "終了"
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(
            Self.names(plan) == ["３０＿発注済 → 30_注文済", "50b_完了 → 50b_終了", "科研費A_10万円 → 基盤研究_1234567円"])
        #expect(plan.budget == Self.year.appending("基盤研究_1234567円"))
        let item = FolderPath(["2026年度", "科研費A_10万円", "50b_完了", "電球_500円"])
        #expect(
            item.relocated(by: plan.renames)
                == FolderPath(["2026年度", "基盤研究_1234567円", "50b_終了", "電球_500円"]))
        #expect(
            item.relocated(by: plan.renames).relocated(by: plan.renames.reversedRenames) == item)
    }

    @Test("金額を空にすると、残額を計算しない予算になる")
    func withoutAmount() throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.amount = " "
        #expect(Self.names(try edit.plan(in: ledger, rootName: "研究費")) == ["科研費A_10万円 → 科研費A"])
    }

    @Test(
        "そのとおりの予算にならない名前は、理由を示して断る",
        arguments: [
            ("", "10万円", .missingName), ("科研費A", "たくさん", .unreadableAmount),
            (".科研費A", "10万円", .hiddenName), ("科研費:A", "10万円", .unusableCharacter),
            ("科研費 500円", "", .misread), ("10_科研費", "10万円", .misread),
            ("科研費b", "5万円", .nameTaken(FolderPath(["2026年度", "科研費B_5万円"]))),
        ] as [(String, String, BudgetProblem)])
    func refusedBudget(name: String, amount: String, expected: BudgetProblem) throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.name = name
        edit.amount = amount
        #expect(Self.problem(edit, in: ledger) == expected)
    }

    @Test(
        "段階として読めない名前と、重なる名前は断る",
        arguments: [
            (" ", .missingStageName), ("検討中", .repeatedStage("検討中")), ("a\nb", .unusableCharacter),
            ("a:b", .unusableCharacter),
        ] as [(String, BudgetProblem)])
    func refusedStage(name: String, expected: BudgetProblem) throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.flows[0].stages[1].name = name
        #expect(Self.problem(edit, in: ledger) == expected)
    }

    @Test("元から同じ名前の段階が 2 つあっても、ほかを変えられる")
    func alreadyRepeated() throws {
        let ledger = Self.ledger(stages: ["10_検討中", "20_発注済", "30_発注済"])
        var edit = try Self.edit(ledger)
        edit.flows[0].stages[0].name = "相談中"
        #expect(Self.names(try edit.plan(in: ledger, rootName: "研究費")) == ["10_検討中 → 10_相談中"])
        edit.flows[0].stages[1].name = "注文済"
        edit.flows[0].stages[2].name = "注文済"
        #expect(
            Self.names(try edit.plan(in: ledger, rootName: "研究費")).suffix(2)
                == ["20_発注済 → 20_注文済", "30_発注済 → 30_注文済"])
        edit.flows[0].stages[2].name = "相談中"
        #expect(Self.problem(edit, in: ledger) == .repeatedStage("相談中"))
    }

    @Test("同じ番号の段階は、空いた名前から順に変える。入れ替えは断る")
    func order() throws {
        let ledger = Self.ledger(stages: ["10_A", "10_B"])
        var edit = try Self.edit(ledger)
        edit.flows[0].stages[0].name = "B"
        edit.flows[0].stages[1].name = "C"
        #expect(Self.names(try edit.plan(in: ledger, rootName: "研究費")) == ["10_B → 10_C", "10_A → 10_B"])
        edit.flows[0].stages[1].name = "A"
        #expect(Self.problem(edit, in: ledger) == .tangledNames)
        edit.flows[0].stages[0].name = "a"
        edit.flows[0].stages[1].name = "B"
        #expect(Self.names(try edit.plan(in: ledger, rootName: "研究費")) == ["10_A → 10_a"])
    }

    @Test("流れごとに段階を分け、流れの中の段階も変えられる")
    func flows() throws {
        let ledger = Self.ledger(flows: ["出張": ["20_申請済", "80_完了"]], rules: "完了: 引かない\n")
        var edit = try Self.edit(ledger)
        #expect(Set(edit.flows.map(\.name)) == [nil, "出張"])
        let trip = try #require(edit.flows.firstIndex { $0.name == "出張" })
        edit.flows[trip].stages[1].name = "精算済"
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Self.names(plan) == ["80_完了 → 80_精算済"])
        #expect(plan.renames.first?.from.parent.name == "出張")
        var rules = BalanceRules(text: "完了: 引かない\n")
        #expect(Self.rename(&rules, plan.stageNames) == nil)
        #expect(rules.text == "完了: 引かない\n精算済: 引かない\n")

        edit.flows[trip].stages[1].name = "検討中"
        #expect(Self.problem(edit, in: ledger) == .mixedRules("検討中"))
    }

    @Test("設定に書けない名前は断る。書く行が無ければ変えられる")
    func unwritable() throws {
        for (rules, expected) in [("発注済: 引かない\n", BudgetProblem.unwritableStage("2")), ("", nil)] {
            let ledger = Self.ledger(rules: rules)
            var edit = try Self.edit(ledger)
            edit.flows[0].stages[1].name = "2"
            #expect(Self.problem(edit, in: ledger) == expected)
        }
    }

    @Test("開いた後にほかで変わっていれば断る。案件が増えただけなら変えられる")
    func changedElsewhere() throws {
        let edit = try Self.edit(Self.ledger())
        #expect(Self.problem(edit, in: Self.ledger(stages: ["10_検討中", "30_発注済"])) == .changedElsewhere)
        #expect(Self.problem(edit, in: Self.ledger("科研費A_20万円")) == .changedElsewhere)
        #expect(Self.problem(edit, in: Ledger()) == .changedElsewhere)
    }

    @Test("対象外の場所と同じ名前には変えない。中にある対象外は一緒に動くので妨げない")
    func excluded() throws {
        let inside = FolderPath(["2026年度", "科研費A_10万円", "10_検討中", "写真"])
        let ledger = Self.ledger(excluded: [inside])
        var edit = try Self.edit(ledger)
        edit.name = "基盤"
        #expect(Self.problem(edit, in: ledger, excluded: [inside]) == nil)
        #expect(Self.problem(edit, in: ledger, excluded: [Self.year.appending("基盤_10万円")]) == .excluded)
    }

    @Test("ルート自身が予算なら変えられない")
    func root() throws {
        let ledger = Ledger.read(root: .folder("科研費A_10万円", [.folder("10_検討中"), .folder("80_完了")]))
        #expect(BudgetEdit(try #require(ledger.budgets.first)) == nil)
        #expect(PeriodRename(FolderPath()) == nil)
    }

    @Test(
        "まとまりの名前を変える。中の予算の読まれ方が変わる名前は断る",
        arguments: [
            ("R8", nil), ("", .missingPeriodName), ("2026年度_300万円", .misread), ("10_昔", .misread),
            (".隠す", .hiddenName), ("2025年度", .nameTaken(FolderPath(["2025年度"]))),
        ] as [(String, BudgetProblem?)])
    func period(name: String, expected: BudgetProblem?) throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                ["2025年度", "2026年度"].map {
                    .folder(
                        $0,
                        [
                            .folder("科研費A_10万円", [.folder("10_検討中"), .folder("80_完了")]),
                            .folder("寄付金", [.folder("10_検討中"), .folder("80_完了")]),
                        ])
                }))
        var period = try #require(PeriodRename(Self.year))
        #expect(try period.plan(in: ledger, rootName: "研究費") == nil)
        period.name = name
        do throws(BudgetProblem) {
            let rename = try period.plan(in: ledger, rootName: "研究費")
            #expect(expected == nil)
            #expect(rename == FolderRename(from: Self.year, to: FolderPath([name])))
        } catch { #expect(error == expected) }
    }

    @Test(
        "設定の行は、位置と値を残して名前だけを変える",
        arguments: [
            // 改行の種類、空白、全角のコロン、読み取れない値も残す
            (
                "検討中 ： 引かない\r\n担当: 山田\r\n発注済: ?\r\n\r\n検討中は毎月見直す",
                "相談中 ： 引かない\r\n担当: 山田\r\n注文済: ?\r\n\r\n検討中は毎月見直す"
            ),
            // 前から新しい名前の行があれば、変える元の行を残す
            ("相談中: 引く\n検討中: 引かない\n", "相談中: 引かない\n"),
            // 変える元の行が無ければ、前からある行がそのまま効く
            ("相談中: 引かない\n", "相談中: 引かない\n"),
            ("", ""),
        ])
    func rules(text: String, expected: String) {
        var rules = BalanceRules(text: text)
        let names = [
            StageRename(from: "検討中", to: "相談中"), StageRename(from: "発注済", to: "注文済"),
            StageRename(from: "完了", to: "完了"),
        ]
        #expect(Self.rename(&rules, names) == nil)
        #expect(rules.text == expected)
    }

    @Test("設定の名前を入れ替えても混ざらず、2 つに分かれた名前も元に戻る")
    func swapRules() {
        var rules = BalanceRules(text: "A: 引かない\nB: 引く\n")
        let swap = [StageRename(from: "A", to: "B"), StageRename(from: "B", to: "A")]
        #expect(Self.rename(&rules, swap) == nil)
        #expect(rules.text == "B: 引かない\nA: 引く\n")

        rules = BalanceRules(text: "A: 引かない\n")
        let split = [StageRename(from: "A", to: "A"), StageRename(from: "A", to: "B")]
        #expect(Self.rename(&rules, split) == nil)
        #expect(rules["B"] == false)
        #expect(Self.rename(&rules, split.map(\.reversed)) == nil)
        #expect(rules["A"] == false)
        #expect(rules.problems(in: ["A"]).isEmpty)
    }

    @Test("対象外の一覧は、場所の変わった行だけを、飾りを残して変える")
    func exclusions() {
        let renames = [
            FolderRename(from: FolderPath(["年度", "A", "10_x"]), to: FolderPath(["年度", "A", "10_y"])),
            FolderRename(from: FolderPath(["年度", "A"]), to: FolderPath(["年度", "B"])),
        ]
        let text = "説明 年度 > A\n\n■ 管理の対象にしないフォルダ\n - 年度 > A > 10_x > 写真\n・年度>A2\n年度 > A"
        var list = ExclusionList(text: text)
        #expect(Self.rename(&list, renames))
        #expect(
            list.text
                == "説明 年度 > A\n\n■ 管理の対象にしないフォルダ\n - 年度 > B > 10_y > 写真\n・年度>A2\n年度 > B")
        #expect(Self.rename(&list, renames.reversedRenames))
        #expect(list.text == text)
        #expect(!Self.rename(&list, [FolderRename(from: FolderPath(["年度"]), to: FolderPath(["2026>7"]))]))
    }
}
