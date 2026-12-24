import Testing

@testable import BudgetBridgeCore

@Suite struct BudgetEditTests {
    private static let year = FolderPath(["2026年度"])

    private static func ledger(
        _ budget: String = "科研費A_10万円", stages: [String] = ["10_検討中", "３０＿発注済", "50b_完了"],
        flows: [String: [String]] = [:]
    ) -> Ledger {
        let own = stages.map { FolderNode.folder($0) }
        let nested = flows.map { FolderNode.folder($0.key, $0.value.map { .folder($0) }) }
        let other = FolderNode.folder("科研費B_5万円", [.folder("10_検討中"), .folder("80_完了")])
        return Ledger.read(
            root: .folder("研究費", [.folder("2026年度", [.folder(budget, own + nested), other])]))
    }

    private static func edit(_ ledger: Ledger) throws -> BudgetEdit {
        let budget = try #require(ledger.budgets.first { $0.path.name?.hasPrefix("科研費B") == false })
        return BudgetEdit(budget)
    }

    private static func names(_ plan: BudgetEdit.Plan) -> [String] {
        plan.renames.map { "\($0.from.name ?? "") → \($0.to.name ?? "")" }
    }

    private static func problem(
        _ edit: BudgetEdit, in ledger: Ledger, rootName: String = "研究費"
    ) -> BudgetProblem? {
        do throws(BudgetProblem) {
            _ = try edit.plan(in: ledger, rootName: rootName)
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
        let ledger = Self.ledger(flows: ["出張": ["20_申請済", "80_(完了)"]])
        var edit = try Self.edit(ledger)
        #expect(Set(edit.flows.map(\.name)) == [nil, "出張"])
        let trip = try #require(edit.flows.firstIndex { $0.name == "出張" })
        edit.flows[trip].stages[1].name = "精算済"
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Self.names(plan) == ["80_(完了) → 80_(精算済)"])
        #expect(plan.renames.first?.from.parent.name == "出張")
    }

    /// 作る・消すフォルダ
    private static func others(_ plan: BudgetEdit.Plan) -> [String] {
        plan.created.map { "+\($0.name ?? "")" } + plan.removed.map { "-\($0.name ?? "")" }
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

    @Test("空の段階を消すと、残りの番号は変えない")
    func remove() throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.flows[0].stages.remove(at: 1)
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(plan.renames.isEmpty)
        #expect(Self.others(plan) == ["-３０＿発注済"])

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

    @Test("案件・確認が必要なもの・対象外のものがある段階は消せない", arguments: ["電球_500円", "請求書.pdf", "_写真", "_控え.pdf"])
    func removeFilled(name: String) throws {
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
                ]))
        var edit = try Self.edit(ledger)
        let stages = edit.flows[0].stages
        #expect(stages.map { edit.canRemove($0, in: ledger) } == [true, false, true])
        #expect(edit.canRemove(NewStage(name: "発注済"), in: ledger))
        edit.flows[0].stages.remove(at: 1)
        #expect(Self.problem(edit, in: ledger) == .stageNotEmpty("発注済"))
    }

    @Test("残額から引くかどうかだけを変えると、番号と枝を残して、かっこだけを付け外しする")
    func changeDeducts() throws {
        let ledger = Self.ledger(stages: ["10_(検討中)", "３０＿発注済", "50b_完了"])
        var edit = try Self.edit(ledger)
        #expect(edit.flows[0].stages.map(\.name) == ["検討中", "発注済", "完了"])
        #expect(edit.flows[0].stages.map(\.deducts) == [false, true, true])
        edit.flows[0].stages[0].deducts = true
        edit.flows[0].stages[2].deducts = false
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Self.names(plan) == ["10_(検討中) → 10_検討中", "50b_完了 → 50b_(完了)"])
        edit.flows[0].stages[0].deducts = false
        edit.flows[0].stages[2].deducts = true
        #expect(try edit.plan(in: ledger, rootName: "研究費").isEmpty)
    }

    @Test("改名しても番号を振り直しても、引かない段階のかっこは残る。新しい段階も引かないと決められる")
    func keepsMark() throws {
        let ledger = Self.ledger(stages: ["10_（検討中）", "20_発注済"])
        var edit = try Self.edit(ledger)
        #expect(try edit.plan(in: ledger, rootName: "研究費").isEmpty)
        edit.flows[0].stages[0].name = "相談中"
        #expect(Self.names(try edit.plan(in: ledger, rootName: "研究費")) == ["10_（検討中） → 10_(相談中)"])
        edit.flows[0].stages.insert(NewStage(name: "見積中", deducts: false), at: 0)
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(Set(Self.names(plan)) == ["10_（検討中） → 20_(相談中)", "20_発注済 → 30_発注済"])
        #expect(Self.others(plan) == ["+10_(見積中)"])
    }

    @Test("印と読まれる名前は断る。片方が欠けた段階は、直すまで保存できない", arguments: ["(保留)", "（保留", "保留)"])
    func markedName(name: String) throws {
        let ledger = Self.ledger()
        var edit = try Self.edit(ledger)
        edit.flows[0].stages[1].name = name
        #expect(Self.problem(edit, in: ledger) == .markedStageName(name))

        let broken = Self.ledger(stages: ["10_(検討中", "20_発注済"])
        edit = try Self.edit(broken)
        edit.name = "基盤"
        #expect(Self.problem(edit, in: broken) == .markedStageName("(検討中"))
        edit.flows[0].stages[0].name = "検討中"
        edit.flows[0].stages[0].deducts = false
        #expect(Self.names(try edit.plan(in: broken, rootName: "研究費")).first == "10_(検討中 → 10_(検討中)")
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

    @Test("開いた後にほかで変わっていれば断る。案件が増えただけなら変えられる")
    func changedElsewhere() throws {
        let edit = try Self.edit(Self.ledger())
        #expect(Self.problem(edit, in: Self.ledger(stages: ["10_検討中", "30_発注済"])) == .changedElsewhere)
        #expect(Self.problem(edit, in: Self.ledger("科研費A_20万円")) == .changedElsewhere)
        #expect(Self.problem(edit, in: Ledger()) == .changedElsewhere)
    }

    @Test("対象外の印になる名前には変えない。中にある対象外は一緒に動くので妨げない")
    func excluded() throws {
        let ledger = Self.ledger(flows: ["_控え": ["10_検討中", "80_完了"]])
        var edit = try Self.edit(ledger)
        edit.name = "基盤"
        #expect(Self.problem(edit, in: ledger) == nil)
        edit.name = "_基盤"
        #expect(Self.problem(edit, in: ledger) == .excluded)
        edit.name = "＿基盤"
        #expect(Self.problem(edit, in: ledger) == .excluded)
    }

    @Test("流れが違う同じ名前の段階も、流れごとに残額に入れるかを選べる。印のほかは変えない")
    func deductsPerFlow() throws {
        let ledger = Self.ledger(
            stages: ["10_検討中", "３０＿発注済"], flows: ["出張": ["25b_発注済", "80_精算済"]])
        var edit = try Self.edit(ledger)
        let trip = try #require(edit.flows.firstIndex { $0.name == "出張" })
        edit.flows[trip].stages[0].deducts = false
        #expect(try Self.names(edit.plan(in: ledger, rootName: "研究費")) == ["25b_発注済 → 25b_(発注済)"])
        edit.flows[1 - trip].stages[1].deducts = false
        #expect(
            try Set(Self.names(edit.plan(in: ledger, rootName: "研究費")))
                == ["25b_発注済 → 25b_(発注済)", "３０＿発注済 → 30_(発注済)"])
    }

    @Test("ルート自身が予算なら、段階だけを変える。名前と金額は、入力が変わっていても変えない", arguments: ["科研費A_10万円", "科研費A"])
    func root(name: String) throws {
        let ledger = Ledger.read(root: .folder(name, [.folder("10_検討中"), .folder("80_完了")]))
        var edit = BudgetEdit(try #require(ledger.budgets.first))
        #expect(!edit.canRename)
        #expect(try edit.plan(in: ledger, rootName: name).isEmpty)
        edit.name = "基盤"
        edit.amount = "20万円"
        #expect(try edit.plan(in: ledger, rootName: name).isEmpty)
        edit.flows[0].stages[0].deducts = false
        edit.flows[0].stages.append(NewStage(name: "報告済"))
        let plan = try edit.plan(in: ledger, rootName: name)
        #expect(plan.budget == FolderPath())
        #expect(plan.renames.map(\.to) == [["10_(検討中)"], ["20_完了"]].map { FolderPath($0) })
        #expect(plan.created == [FolderPath(["30_報告済"])])
        #expect(PeriodRename(FolderPath()) == nil)
    }

    @Test(
        "まとまりの名前を変える。中の予算の読まれ方が変わる名前は断る",
        arguments: [
            ("R8", nil), ("", .missingPeriodName), ("2026年度_300万円", .misread), ("10_昔", .misread),
            (".隠す", .hiddenName), ("_昔", .excluded), ("2025年度", .nameTaken(FolderPath(["2025年度"]))),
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

    @Test("日付だけを変えると、名前は変えずにメモだけを書く。名前だけなら、メモに触れない")
    func dates() throws {
        var ledger = Self.ledger()
        let path = Self.year.appending("科研費A_10万円")
        ledger.budgetMemos[path] = .text("終了: 2027-01-31\n")
        let budget = try #require(ledger.budgets.first { $0.path == path })
        var edit = BudgetEdit(budget, memo: ledger.budgetMemos[path])
        edit.name = "基盤"
        #expect(try edit.plan(in: ledger, rootName: "研究費").memo == nil)
        edit.name = "科研費A"
        edit.schedule?.end = "2027-02-28"
        let plan = try edit.plan(in: ledger, rootName: "研究費")
        #expect(plan.memo == "終了: 2027-02-28\n")
        #expect(plan.renames.isEmpty)
        #expect(!plan.isEmpty)
        // 取得を待っているだけなら、書く直前の確認に任せる
        ledger.budgetMemos[path] = .unread
        #expect(Self.problem(edit, in: ledger) == nil)
        ledger.budgetMemos[path] = .text("終了: 2027-03-01\n")
        #expect(Self.problem(edit, in: ledger) == .changedElsewhere)
    }

    @Test("メモを読めていなければ、日付のほかは変えられる")
    func unreadMemo() throws {
        var ledger = Self.ledger()
        let path = Self.year.appending("科研費A_10万円")
        ledger.budgetMemos[path] = .unread
        let budget = try #require(ledger.budgets.first { $0.path == path })
        var edit = BudgetEdit(budget, memo: .unread)
        #expect(edit.schedule == nil)
        edit.name = "基盤"
        #expect(try edit.plan(in: ledger, rootName: "研究費").memo == nil)
    }
}
