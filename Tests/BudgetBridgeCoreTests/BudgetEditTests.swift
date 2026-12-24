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

    /// 作る・消すフォルダと、残額の決めごとの変更
    private static func others(_ plan: BudgetEdit.Plan) -> [String] {
        plan.created.map { "+\($0.name ?? "")" } + plan.removed.map { "-\($0.name ?? "")" }
            + plan.rules.map { "\($0.stage): \(String(describing: $0.old)) → \(String(describing: $0.new))" }
    }

    @Test("段階を間に足すと番号を振り直し、番号の変わるものだけを改名する。名前の無い行は数えない")
    func insert() throws {
        let ledger = Self.ledger(stages: ["10_検討中", "20_発注済", "30b_完了"])
        var edit = try Self.edit(ledger)
        edit.flows[0].stages.insert(NewStage(name: " 見積中 "), at: 1)
        edit.flows[0].stages.append(NewStage(name: " "))
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        // 後ろの番号から順に空ける必要は無い。名前が違えばぶつからない
        #expect(Set(Self.names(plan)) == ["20_発注済 → 30_発注済", "30b_完了 → 40b_完了"])
        #expect(Self.others(plan) == ["+20_見積中"])
        #expect(plan.stageNames.isEmpty)
    }

    @Test("並べ替えるか枝を変えると、番号を振り直す")
    func reorder() throws {
        let ledger = Self.ledger(stages: ["10_検討中", "20_発注済", "50_完了"])
        var edit = try Self.edit(ledger)
        edit.flows[0].stages.swapAt(0, 1)
        var plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(
            Set(Self.names(plan)) == ["20_発注済 → 10_発注済", "10_検討中 → 20_検討中", "50_完了 → 30_完了"])

        edit = try Self.edit(ledger)
        edit.flows[0].stages[1].branch = "a"
        plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Set(Self.names(plan)) == ["20_発注済 → 20a_発注済", "50_完了 → 30_完了"])
    }

    @Test("空の段階を消すと、残りの番号は変えず、その段階の決めごとも消す")
    func remove() throws {
        let ledger = Self.ledger(rules: "発注済: 引かない\n")
        var edit = try Self.edit(ledger)
        edit.flows[0].stages.remove(at: 1)
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(plan.renames.isEmpty)
        #expect(Self.others(plan) == ["-３０＿発注済", "発注済: Optional(false) → nil"])

        edit.flows[0].stages.remove(at: 1)
        #expect(Self.problem(edit, in: ledger) == .tooFewStages)
    }

    @Test("元から段階が 1 つなら、名前を変えられる。金額を消すと予算として読めない")
    func singleStage() throws {
        let ledger = Self.ledger(stages: ["10_検討中"])
        var edit = try Self.edit(ledger)
        edit.flows[0].stages[0].name = "相談中"
        #expect(Self.names(try edit.plan(in: ledger, rootName: "研究費")) == ["10_検討中 → 10_相談中"])
        edit.amount = ""
        #expect(Self.problem(edit, in: ledger) == .tooFewStages)
    }

    @Test("案件・確認が必要なもの・対象外のものがある段階は消せない", arguments: ["電球_500円", "請求書.pdf", "写真"])
    func removeFilled(name: String) throws {
        let budget = Self.year.appending("科研費A_10万円")
        let excluded = name == "写真" ? [budget.appending("30_発注済").appending(name)] : []
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "2026年度",
                        [
                            .folder(
                                "科研費A_10万円",
                                [
                                    .folder("10_検討中"),
                                    .folder("30_発注済", [name.hasSuffix(".pdf") ? .file(name) : .folder(name)]),
                                    .folder("50_完了"),
                                ])
                        ])
                ]), excluded: Set(excluded))
        var edit = try Self.edit(ledger)
        let stages = edit.flows[0].stages
        #expect(stages.map { edit.canRemove($0, in: ledger, excluded: excluded) } == [true, false, true])
        #expect(edit.canRemove(NewStage(name: "発注済"), in: ledger, excluded: excluded))
        edit.flows[0].stages.remove(at: 1)
        #expect(Self.problem(edit, in: ledger, excluded: excluded) == .stageNotEmpty("発注済"))
    }

    @Test("残額から引くかどうかだけを変えられる。引くなら行を残さない")
    func changeRules() throws {
        let ledger = Self.ledger(rules: "検討中: 引かない\n")
        var edit = try Self.edit(ledger)
        #expect(edit.flows[0].stages.map(edit.deducts) == [false, true, true])
        edit.setDeducts(true, for: edit.flows[0].stages[0])
        edit.setDeducts(false, for: edit.flows[0].stages[2])
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(plan.renames.isEmpty)
        #expect(Self.others(plan) == ["完了: nil → Optional(false)", "検討中: Optional(false) → nil"])
        edit.setDeducts(false, for: edit.flows[0].stages[0])
        edit.setDeducts(true, for: edit.flows[0].stages[2])
        #expect(try edit.plan(in: ledger, rootName: "研究費").isEmpty)
    }

    @Test("新しい段階も引かないと決められる。設定に書けない名前なら断る", arguments: ["見積中", "2: 見積"])
    func rulesOfNewStage(name: String) throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        var stage = NewStage(name: name)
        stage.deducts = false
        edit.flows[0].stages.append(stage)
        if name == "見積中" {
            let plan = try edit.plan(in: ledger, rootName: "研究費")
            #expect(Self.others(plan) == ["+40_見積中", "見積中: nil → Optional(false)"])
        } else {
            #expect(Self.problem(edit, in: ledger) != nil)
        }
    }

    @Test("消した段階の名前に改名しても、その段階の決めごとは引き継がない")
    func takeOverName() throws {
        let ledger = Self.ledger(stages: ["10_検討中", "20_保留", "30_完了"], rules: "保留: 引かない\n")
        var edit = try Self.edit(ledger)
        edit.flows[0].stages.remove(at: 1)
        edit.flows[0].stages[0].name = "保留"
        #expect(edit.deducts(edit.flows[0].stages[0]))
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Self.names(plan) == ["10_検討中 → 10_保留"])
        #expect(Self.others(plan) == ["-20_保留", "保留: Optional(false) → nil"])
    }

    @Test("流れが違っても、同じ名前の段階の決めごとは一緒に変わる。名前の無い行は 1 つずつ")
    func rulesAcrossFlows() throws {
        let ledger = Self.ledger(flows: ["出張": ["20_申請済", "80_完了"]])
        var edit = try Self.edit(ledger)
        let done = try #require(edit.flows[1].stages.last)
        edit.setDeducts(false, for: done)
        #expect(edit.flows.map { $0.stages.map(edit.deducts) } == [[true, true, false], [true, false]])
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Self.others(plan) == ["完了: nil → Optional(false)"])

        edit.flows[1].stages += [NewStage(), NewStage()]
        edit.setDeducts(false, for: edit.flows[1].stages[2])
        #expect(edit.flows[1].stages.suffix(2).map(edit.deducts) == [false, true])
    }

    @Test("流れの中に足した段階は、流れのフォルダに作る。ほかの流れの番号は変えない")
    func insertIntoFlow() throws {
        let ledger = Self.ledger(flows: ["出張": ["20_申請済", "80_完了"]])
        var edit = try Self.edit(ledger)
        edit.flows[1].stages.append(NewStage(name: "精算済"))
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Set(Self.names(plan)) == ["20_申請済 → 10_申請済", "80_完了 → 20_完了"])
        #expect(
            plan.created == [Self.year.appending("科研費A_10万円").appending("出張").appending("30_精算済")])
    }

    @Test("足した段階も、同じ名前と多すぎるものは断る")
    func refuseAdded() throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.flows[0].stages.append(NewStage(name: "完了"))
        #expect(Self.problem(edit, in: ledger) == .repeatedStage("完了"))
        edit = try Self.edit(ledger)
        edit.flows[0].stages += (1...87).map { NewStage(name: "段階\($0)") }
        #expect(try edit.plan(in: ledger, rootName: "研究費").created.last?.name == "99_段階87")
        edit.flows[0].stages.append(NewStage(name: "段階88"))
        #expect(Self.problem(edit, in: ledger) == .tooManyStages)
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
