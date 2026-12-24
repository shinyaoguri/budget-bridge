import Testing

@testable import BudgetBridgeCore

@Suite struct ProgressTests {
    private static func progress(_ folderNames: [String]) throws -> [CaseProgress] {
        let stages = try folderNames.map { try #require(Stage(folderName: $0)) }
        let order = StageOrder(stages)
        return stages.map(order.progress(at:))
    }

    @Test("見送りが完了の後ろに並んでいても、完了を手続きの途中とみなさない")
    func line() throws {
        #expect(
            try Self.progress(["10_(検討中)", "20_(見積中)", "30_発注済", "80_完了", "90_(見送り)"])
                == [.considering, .considering, .underway, .finished, .dropped])
    }

    @Test("終わりが 2 つに分かれていても、枝の途中でも、先に引く段階があるかで決める")
    func forks() throws {
        #expect(
            try Self.progress(["10_(検討中)", "20a_注文", "30a_明細待ち", "20b_発注済", "40_提出済", "50a_確認済", "50b_(見送り)"])
                == [.considering, .underway, .underway, .underway, .underway, .finished, .dropped])
        // 共通の段階に合流しない枝は、枝ごとに終わる
        #expect(
            try Self.progress(["10_発注済", "20a_受取済", "30a_完了", "20b_(返品中)", "30b_(返品済)"])
                == [.underway, .underway, .finished, .dropped, .dropped])
    }

    @Test("引く段階が 1 つも無いか、1 つしか無くても決められる")
    func edges() throws {
        #expect(try Self.progress(["10_(検討中)", "20_(見送り)"]) == [.dropped, .dropped])
        #expect(try Self.progress(["10_発注済"]) == [.finished])
    }

    private static let ledger = Ledger.read(
        root: .folder(
            "研究費",
            [
                .folder(
                    "2025年度",
                    [
                        .folder(
                            "寄附金",
                            [.folder("20_発注済", [.folder("2026-03-01_机_500円")]), .folder("80_完了")])
                    ]),
                .folder(
                    "2026年度",
                    [
                        .folder(
                            "科研費A_10万円",
                            [
                                .folder(
                                    "10_(検討中)",
                                    [.folder("棚_300円"), .folder("椅子"), .folder("2026-01-01_本_20円")]),
                                .folder("20_発注済", [.folder("電球"), .folder("2026-05-01_紙_約40円")]),
                                .folder("80a_完了", [.folder("2026-01-01_工具_7円")]),
                                .folder("80b_(見送り)", [.folder("時計_9000円")]),
                                .folder(
                                    "出張",
                                    [
                                        // 同じ名前の段階でも、この流れではここで終わる
                                        .folder("10_(申請前)", [.folder("学会_600円")]),
                                        .folder("20_発注済", [.folder("2026-04-01_宿_900円")]),
                                    ]),
                            ])
                    ]),
            ]))

    @Test("手続きの途中の案件を、予算をまたいで古い順に並べる。日付の無いものは最後")
    func underway() throws {
        let underway = Self.ledger.underway
        #expect(underway.map(\.name.title) == ["机", "紙", "電球"])
        // 金額の無い予算の案件も、手続きは要る
        #expect(underway.map(\.card.budgetName) == ["寄附金", "科研費A", "科研費A"])
        #expect(underway.map(\.card.period) == ["2025年度", "2026年度", "2026年度"])
        // 見送りは、進む先に出さない
        #expect(underway.map { $0.next.map(\.name) } == [["完了"], ["完了"], ["完了"]])
        #expect(Ledger().underway.isEmpty)
    }

    @Test("検討中の額に見送りを含めず、金額の無いものは件数で知らせる")
    func considering() throws {
        let budget = try #require(Self.ledger.budgets.first { $0.amount != nil })
        let balance = try #require(Self.ledger.balance(of: budget))
        #expect(balance.considering == 300 + 20 + 600)
        #expect(balance.consideringUncounted == 1)
        #expect(balance.notDeducted == 300 + 20 + 600 + 9000)
        #expect(balance.remaining == 100_000 - 40 - 7 - 900)
        #expect(balance.remainingAfterConsidering == balance.remaining - 920)
        let total = try #require(Self.ledger.periodGroups.first { $0.path.name == "2026年度" }?.total)
        #expect(total.considering == 920)
        #expect(total.consideringUncounted == 1)
    }

    @Test(
        "使った割合は超過すると 1 を超え、0 円の予算では計算しない",
        arguments: [("1000円", 0.25), ("250円", 1), ("100円", 2.5), ("0円", nil)] as [(String, Double?)])
    func usedRatio(amount: String, expected: Double?) throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [.folder("科研費A_\(amount)", [.folder("20_発注済", [.folder("電球_250円")]), .folder("80_完了")])]))
        #expect(try #require(ledger.periodGroups.first?.total).usedRatio == expected)
    }
}
