import Testing

@testable import BudgetBridgeCore

@Suite struct NewBudgetTests {
    private static let december = CalendarDate(year: 2026, month: 12, day: 23)!

    private func new(
        _ name: String, amount: String = "120万円", period: String = "2026年度", stages: [String]? = nil
    ) -> NewBudget {
        var new = NewBudget(in: Ledger(), today: Self.december)
        new.name = name
        new.amount = amount
        new.period = period
        if let stages { new.stages = stages.map { NewStage(name: $0) } }
        return new
    }

    private func problem(
        _ new: NewBudget, in ledger: Ledger = Ledger(), rootName: String = "研究費", excluded: [FolderPath] = []
    ) -> NewBudgetProblem? {
        do throws(NewBudgetProblem) {
            _ = try new.plan(in: ledger, rootName: rootName, excluded: excluded)
            return nil
        } catch { return error }
    }

    /// 残額に入れない段階の名前
    private func ignored(_ new: NewBudget, in ledger: Ledger) -> [String] {
        new.stages.filter { !new.deducts($0, in: ledger) }.map(\.name)
    }

    @Test("何も無いところから、標準の段階を持つ予算になる")
    func standard() throws {
        let plan = try new(" 科研費A ").plan(in: Ledger(), rootName: "研究費")
        #expect(plan.budget == FolderPath(["2026年度", "科研費A_120万円"]))
        #expect(
            plan.stages.map(\.name) == [
                "10_検討中", "20_見積中", "30_発注済", "40_受取済", "50_印刷済", "60_カード処理待", "70_事務提出済",
                "80a_財務システム確認済", "80b_見送り",
            ])
        #expect(plan.rules.text.hasPrefix("検討中: 引かない\n見積中: 引かない\n見送り: 引かない\n\n"))
        let ledger = Ledger.read(
            root: .folder("研究費", [.folder("2026年度", [.folder("科研費A_120万円", plan.stages)])]),
            rules: [plan.budget: plan.rules])
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.balance(of: ledger.budgets[0])?.remaining == 1_200_000)
    }

    @Test(
        "金額は、割り切れれば万円で書く",
        arguments: [
            ("1200000", "_120万円"), ("1,234,567円", "_1234567円"), ("100万円+5000円", "_100万円+5000円"),
            ("0円", "_0円"), (" ", ""),
        ])
    func amount(text: String, suffix: String) throws {
        let plan = try new("科研費A", amount: text).plan(in: Ledger(), rootName: "研究費")
        #expect(plan.budget.name == "科研費A" + suffix)
    }

    @Test("まとまりは今の年度にし、省けばルートの直下に作る")
    func period() throws {
        func initial(_ month: Int, _ day: Int) -> String {
            NewBudget(in: Ledger(), today: CalendarDate(year: 2027, month: month, day: day)!).period
        }
        #expect(initial(3, 31) == "2026年度")
        #expect(initial(4, 1) == "2027年度")
        let plan = try new("科研費A", period: " ").plan(in: Ledger(), rootName: "研究費")
        #expect(plan.budget == FolderPath(["科研費A_120万円"]))
    }

    @Test("すでにあるまとまりを、重ねずに名前の順で選べる")
    func existingPeriods() throws {
        let stages: [FolderNode] = [.folder("10_検討中"), .folder("80_完了")]
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("2027年度", [.folder("科研費A_10万円", stages)]),
                    .folder("2026年度", [.folder("科研費A_10万円", stages), .folder("科研費B_10万円", stages)]),
                    // まとまりに入っていない予算と、予算の無いフォルダ
                    .folder("寄付金_10万円", stages), .folder("資料"),
                    // 選んでも、同じ場所には作れない
                    .folder("過去", [.folder("2020年度", [.folder("科研費C_10万円", stages)])]),
                ]))
        #expect(ledger.budgets.count == 5)
        #expect(ledger.periods == ["2026年度", "2027年度"])
        #expect(Ledger().periods.isEmpty)
        // 選んだものは、そのまとまりの中に作られる
        let plan = try new("科研費D", period: ledger.periods[1]).plan(in: ledger, rootName: "研究費")
        #expect(plan.budget == FolderPath(["2027年度", "科研費D_120万円"]))
    }

    @Test("すでに予算があれば、選んでいる予算か最後の予算の段階をまねる")
    func likeExisting() {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("A_10万円", [.folder("85_終わり"), .folder("20_注文")]),
                    .folder("B_10万円", [.folder("10_検討"), .folder("80_完了")]),
                    // 流れに分かれているので、段階だけではまねられない
                    .folder("C_10万円", [.folder("出張", [.folder("20_申請"), .folder("80_精算")])]),
                ]))
        func stages(like budget: String?) -> [String] {
            NewBudget(in: ledger, like: budget.map { FolderPath([$0]) }, today: Self.december).stages.map(
                \.name)
        }
        #expect(stages(like: "A_10万円") == ["注文", "終わり"])
        #expect(stages(like: "B_10万円") == ["検討", "完了"])
        #expect(stages(like: nil) == NewBudget.standardStages)
        // 番号だけが違う同じ名前は、1 つにする
        let repeated = Ledger.read(
            root: .folder(
                "研究費", [.folder("D_10万円", [.folder("10_検討"), .folder("20_注文"), .folder("30_検討")])]))
        #expect(NewBudget(in: repeated, today: Self.december).stages.map(\.name) == ["検討", "注文"])
        // まとまりを使っていないなら、それに合わせる
        #expect(NewBudget(in: ledger, today: Self.december).period == "")
    }

    /// 設定のある予算 1 つだけの台帳
    private func ledger(rules: String, unread: Bool = false, stages: [String] = Self.stages) -> Ledger {
        let path = FolderPath(["A_10万円"])
        return Ledger.read(
            root: .folder("研究費", [.folder("A_10万円", stages.map { .folder($0) })]),
            rules: unread ? [:] : [path: BalanceRules(text: rules)], unreadRules: unread ? [path] : [])
    }

    private static let stages = ["10_検討中", "15_見積中", "20_発注済", "80_完了"]

    private func like(_ ledger: Ledger) -> NewBudget {
        var new = NewBudget(in: ledger, today: Self.december)
        new.name = "B"
        return new
    }

    @Test("まねた予算の、残額に入れない段階の設定を引き継ぐ。その予算の控えは写さない")
    func inheritRules() throws {
        let ledger = ledger(rules: "完了: 引かない\n担当: 山田\n発注済: 引く\n見積中: 引かない\n受取済: 引かない\n\n年度末に見直す。")
        let new = like(ledger)
        #expect(ignored(new, in: ledger) == ["見積中", "完了"])
        let rules = try new.plan(in: ledger, rootName: "研究費").rules
        #expect(rules.text.hasPrefix("見積中: 引かない\n完了: 引かない\n\n"))
        #expect(!rules.text.contains("山田") && !rules.text.contains("年度末"))
        #expect(BalanceRules(text: rules.text)["見積中"] == false)
    }

    @Test("引くかどうかは人が選んだものを優先し、並べ替えても改名しても変わらない")
    func chosen() throws {
        let ledger = ledger(rules: "見積中: 引かない\n完了: 引かない")
        var new = like(ledger)
        new.stages[0].deducts = false
        new.stages[3].deducts = true
        new.stages[1].name = "見積り"
        new.stages.swapAt(1, 2)
        let plan = try new.plan(in: ledger, rootName: "研究費")
        #expect(plan.stages.map(\.name) == ["10_検討中", "20_発注済", "30_見積り", "40_完了"])
        #expect(plan.rules.text.hasPrefix("検討中: 引かない\n見積り: 引かない\n\n"))

        for index in new.stages.indices { new.stages[index].deducts = true }
        #expect(try new.plan(in: ledger, rootName: "研究費").rules.text.isEmpty)
    }

    @Test("標準の段階で始めるときは、まねずに決まった段階を外す。消した段階は書かず、足した段階は引く")
    func standardIgnored() throws {
        // 段階が 1 つでは、まねられない
        let unusable = ledger(rules: "発注済: 引かない", stages: ["20_発注済"])
        var new = like(unusable)
        #expect(new.model == nil)
        #expect(ignored(new, in: unusable) == ["検討中", "見積中", "見送り"])
        #expect(!new.isMissingRules(in: unusable))
        new.stages.removeAll { $0.name == "見積中" }
        new.stages.append(NewStage(name: "見積中"))
        let rules = try new.plan(in: unusable, rootName: "研究費").rules
        #expect(rules.text.hasPrefix("検討中: 引かない\n見送り: 引かない\n\n"))
    }

    @Test("まねた予算に設定が無ければ、標準の段階と同じ名前でも外さない")
    func nothingToInherit() {
        let plain = ledger(rules: "発注済: 引く\n見積中: たぶん")
        #expect(ignored(like(plain), in: plain).isEmpty)
        #expect(!like(plain).isMissingRules(in: plain))
    }

    @Test("まねた予算の設定を読めていなければ、そうと分かり、読めたら引き継ぐ")
    func unreadRules() {
        let unread = ledger(rules: "", unread: true)
        let new = like(unread)
        #expect(new.isMissingRules(in: unread))
        #expect(new.isMissingRules(in: Ledger()))
        let read = ledger(rules: "見積中: 引かない")
        #expect(!new.isMissingRules(in: read))
        #expect(ignored(new, in: read) == ["見積中"])
    }

    @Test(
        "入力したとおりに読まれない名前は断る",
        arguments: [
            // 金額が名前に含まれる、段階として読まれる、まとまりの方が予算として読まれる
            ("科研費 500円", "", "2026年度"), ("10_科研費", "10万円", "2026年度"), ("科研費A", "", "全体_100万円"),
            ("科研費A", "10万円", "10_まとまり"), ("科研費__A", "10万円", "2026年度"),
        ])
    func misread(name: String, amount: String, period: String) {
        #expect(problem(new(name, amount: amount, period: period)) == .misread)
    }

    @Test("ルートの名前に金額があると、金額の無い予算は作れない")
    func rootWithAmount() {
        #expect(problem(new("科研費A", amount: ""), rootName: "研究費_100万円") == .misread)
        #expect(problem(new("科研費A"), rootName: "研究費_100万円") == nil)
    }

    @Test("名前と金額の間違いを見分ける")
    func names() {
        #expect(problem(new("  ")) == .missingName)
        #expect(problem(new("科研費A", amount: "たくさん")) == .unreadableAmount)
        #expect(problem(new(".科研費A")) == .hiddenName)
        #expect(problem(new("科研費A", period: ".2026年度")) == .hiddenName)
        #expect(problem(new("科研費:A")) == .unusableCharacter)
        #expect(problem(new("科研費/A")) == nil)
    }

    @Test(
        "段階の間違いを見分ける",
        arguments: [
            ([], .tooFewStages), (["完了", " "], .tooFewStages),
            (["Done", "発注済", "ｄone"], .repeatedStage("ｄone")), (["発:注", "完了"], .unusableCharacter),
            ((1...91).map { "段階\($0)" }, .tooManyStages),
        ] as [([String], NewBudgetProblem)])
    func stages(names: [String], expected: NewBudgetProblem) {
        #expect(problem(new("科研費A", stages: names)) == expected)
    }

    @Test("空の行と前後の空白は読み飛ばす")
    func blankLines() throws {
        let plan = try new("科研費A", stages: ["", " 検討中 ", " ", "完了"]).plan(in: Ledger(), rootName: "研究費")
        #expect(plan.stages.map(\.name) == ["10_検討中", "20_完了"])
    }

    @Test("段階がいくつあっても、並べた順の番号が 2 桁に収まる", arguments: [2, 9, 10, 46, 90])
    func numbers(count: Int) throws {
        let names = (1...count).map { "段階\($0)" }
        let plan = try new("科研費A", stages: names).plan(in: Ledger(), rootName: "研究費")
        let stages = plan.stages.compactMap { Stage(folderName: $0.name) }
        #expect(stages.map(\.name) == names)
        #expect(zip(stages, stages.dropFirst()).allSatisfy { $0.number < $1.number })
    }

    @Test("枝は、どれも分岐の始まりから番号を数え、いちばん長い枝の次で合流する")
    func branches() throws {
        var new = new("科研費A")
        new.stages = [
            NewStage(name: "見積中"), NewStage(name: "発注済", branch: "b"), NewStage(name: "カード", branch: "a"),
            NewStage(name: "明細待ち", branch: "a"), NewStage(name: "提出済"), NewStage(name: "印刷済", branch: "a"),
            NewStage(name: "完了"),
        ]
        let plan = try new.plan(in: Ledger(), rootName: "研究費")
        #expect(
            plan.stages.map(\.name) == [
                "10_見積中", "20b_発注済", "20a_カード", "30a_明細待ち", "40_提出済", "50a_印刷済", "60_完了",
            ])
        // まねると、枝ごとにまとめた順で同じ形になる
        let ledger = Ledger.read(root: .folder("研究費", [.folder("科研費A_120万円", plan.stages)]))
        let copy = NewBudget(in: ledger, today: Self.december)
        #expect(copy.stages.map(\.name) == ["見積中", "カード", "明細待ち", "発注済", "提出済", "印刷済", "完了"])
        #expect(copy.stages.map(\.branch) == [nil, "a", "a", "b", nil, "a", nil])
    }

    @Test("枝に分かれていれば、段階が 90 個より多くても、番号が 2 桁に収まれば作れる")
    func manyBranches() {
        let half = (1...90).map { NewStage(name: "甲\($0)", branch: "a") }
        var new = new("科研費A")
        new.stages = half + [NewStage(name: "乙", branch: "b")]
        #expect(problem(new) == nil)
        new.stages.append(NewStage(name: "完了"))
        #expect(problem(new) == .tooManyStages)
    }

    @Test("すでにある予算と、対象外の場所には作らない")
    func occupied() {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [.folder("2026年度", [.folder("acme_120万円", [.folder("10_検討中"), .folder("80_完了")])])]))
        let taken = FolderPath(["2026年度", "acme_120万円"])
        #expect(problem(new("Acme"), in: ledger) == .nameTaken(taken))
        #expect(problem(new("Acme", period: "2027年度"), in: ledger) == nil)
        #expect(problem(new("科研費A"), excluded: [FolderPath(["2026年度"])]) == .excluded)
        #expect(problem(new("科研費A"), excluded: [taken]) == nil)
    }
}
