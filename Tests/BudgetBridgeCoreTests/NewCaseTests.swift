import Testing

@testable import BudgetBridgeCore

@Suite struct NewCaseTests {
    private static let a = FolderPath(["2026年度", "科研費A_10万円"])
    private static let b = FolderPath(["2026年度", "科研費B_10万円"])
    private static let c = FolderPath(["2026年度", "科研費C_10万円"])
    private static let old = FolderPath(["2025年度", "科研費A_10万円"])

    private let ledger = Ledger.read(
        root: .folder(
            "研究費",
            [
                .folder(
                    "2026年度",
                    [
                        .folder(
                            "科研費A_10万円",
                            [
                                .folder("12_見積中"), .folder("10_検討中", [.folder("電球_500円")]),
                                .folder("20_発注済"), .folder("80_完了", [.folder("Acme 工具_800円")]),
                            ]),
                        .folder(
                            "科研費B_10万円",
                            [
                                .folder("物品", [.folder("10_検討中"), .folder("20_発注済"), .folder("80_完了")]),
                                .folder("出張", [.folder("10_検討中"), .folder("30_申請済"), .folder("80_完了")]),
                            ]),
                        .folder("科研費C_10万円", [.folder("20_発注済"), .folder("80_完了")]),
                    ]),
                .folder(
                    "2025年度",
                    [
                        .folder(
                            "科研費A_10万円",
                            [.folder("10_検討中"), .folder("80_完了", [.folder("本棚_900円")])])
                    ]),
            ]))

    private func column(_ folderName: String) throws -> Board.Column.ID {
        Board.Column.ID(try #require(Stage(folderName: folderName)))
    }

    private func newCase(
        _ title: String, amount: String = "", in budget: FolderPath = a, column: Board.Column.ID? = nil
    ) -> NewCase {
        var new = NewCase(in: ledger, budget: budget, column: column)
        new.draft.title = title
        new.draft.amount = amount
        return new
    }

    @Test("件名だけで、選んでいる予算のいちばん小さい番号の段階に作れる")
    func titleOnly() throws {
        let new = newCase("机")
        #expect(
            try new.destination(in: ledger)
                == FolderPath(["2026年度", "科研費A_10万円", "10_検討中", "机"]))
    }

    @Test("10 番台が無くても、いちばん小さい番号の段階に作る")
    func smallestNumber() throws {
        #expect(
            try newCase("机", in: Self.c).destination(in: ledger)
                == FolderPath(["2026年度", "科研費C_10万円", "20_発注済", "机"]))
    }

    @Test("選んだ列の段階に作る")
    func inColumn() throws {
        let new = newCase("机", amount: "700", column: try column("20_発注済"))
        #expect(
            try new.destination(in: ledger)
                == FolderPath(["2026年度", "科研費A_10万円", "20_発注済", "机_700円"]))
    }

    @Test("予算が 2 つ以上あるのに選んでいなければ、空のままにする")
    func undecidedBudget() {
        var new = NewCase(in: ledger)
        new.draft.title = "机"
        #expect(new.budget == nil)
        #expect(new.problem(in: ledger) == .noBudget)
    }

    @Test("予算が 1 つなら、選んでいなくてもそれにする")
    func onlyBudget() {
        let single = Ledger.read(
            root: .folder("研究費", [.folder("科研費_10万円", [.folder("10_検討中"), .folder("80_完了")])]))
        #expect(NewCase(in: single).stage == FolderPath(["科研費_10万円", "10_検討中"]))
    }

    @Test("段階が 1 つに決まらなければ、空のままにする")
    func undecidedStage() throws {
        // 流れごとに検討中がある
        #expect(newCase("机", in: Self.b).problem(in: ledger) == .noStage)
        // 選んだ列が、その予算に無い
        #expect(
            newCase("机", in: Self.c, column: try column("12_見積中")).problem(in: ledger) == .noStage)
    }

    @Test("予算を変えても、選んだ段階と同じ列に作る")
    func keepsColumn() throws {
        var new = newCase("机")
        let ordered = try #require(
            ledger.budgets.first { $0.path == Self.a }?.stages.first { $0.stage.name == "発注済" })
        new.choose(stage: ordered)
        new.choose(budget: Self.b, in: ledger)
        #expect(new.stage == FolderPath(["2026年度", "科研費B_10万円", "物品", "20_発注済"]))
    }

    @Test("読み直したら予算や段階が無くなっていれば、作れない")
    func removedPlace() {
        let new = newCase("机")
        #expect(new.problem(in: Ledger()) == .noBudget)
        var ledger = ledger
        for index in ledger.budgets.indices { ledger.budgets[index].stages = [] }
        #expect(new.problem(in: ledger) == .noStage)
    }

    @Test("書けない名前は、編集と同じ理由で断る")
    func unusableName() {
        #expect(newCase(" ").problem(in: ledger) == .draft(.name(.missingTitle)))
        #expect(newCase(".机").problem(in: ledger) == .draft(.name(.hiddenTitle)))
        #expect(newCase("机", amount: "たくさん").problem(in: ledger) == .draft(.unreadableAmount))
    }

    @Test(
        "同じまとまりに同じ名前があれば、別の段階や予算でも断り、件名に番号を付けた案を出す",
        arguments: [a, c])
    func nameTaken(budget: FolderPath) throws {
        let new = newCase("acme 工具", amount: "800円", in: budget, column: try column("20_発注済"))
        #expect(
            new.problem(in: ledger)
                == .nameTaken(FolderPath(["2026年度", "科研費A_10万円", "80_完了", "Acme 工具_800円"])))
        #expect(new.suggestedTitle(in: ledger) == "acme 工具 2")
    }

    @Test("別のまとまりにある同じ名前は、妨げにしない")
    func otherPeriod() {
        #expect(newCase("本棚", amount: "900円").problem(in: ledger) == nil)
        #expect(newCase("電球", amount: "500円", in: Self.old).problem(in: ledger) == nil)
        #expect(newCase("本棚", amount: "900円").suggestedTitle(in: ledger) == nil)
    }

    @Test("案の名前も使われていれば、次の番号にする")
    func nextNumber() {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "科研費_10万円",
                        [
                            .folder("10_検討中", [.folder("電球_500円"), .folder("電球 2_500円")]),
                            .folder("80_完了"),
                        ])
                ]))
        var new = NewCase(in: ledger)
        new.draft.title = "電球 "
        new.draft.amount = "500"
        #expect(new.suggestedTitle(in: ledger) == "電球 3")
    }

    @Test("続けて作る案件は、場所だけを引き継ぐ。前に打った欄にも、読めた値が入る")
    func following() throws {
        var new = newCase("机", amount: "700円", column: try column("20_発注済"))
        new.draft.labels = "備品"
        var next = new.following()
        #expect(next.id != new.id)
        #expect(next.draft == CaseDraft())
        #expect((next.budget, next.stage) == (new.budget, new.stage))
        // 選んだ列も引き継ぐので、予算を変えても同じ列の段階になる
        next.choose(budget: Self.c, in: ledger)
        #expect(next.stage == Self.c.appending("20_発注済"))

        next.fill(
            with: DocumentProposal([
                .init(kind: .receipt, facts: DocumentFacts(lines: ["領収書", "領収金額 14,300円"]), title: "棚")
            ]))
        #expect(next.draft.title == "棚")
        #expect(next.draft.yen == 14300)
    }

    @Test("場所だけをほかの案件に合わせ、打った内容は残す")
    func takePlace() throws {
        var new = newCase("机")
        new.take(placeOf: newCase("棚", in: Self.c, column: try column("80_完了")))
        #expect(new.draft.title == "机")
        #expect(
            try new.destination(in: ledger) == Self.c.appending("80_完了").appending("机"))
    }
}
