import Testing

@testable import BudgetBridgeCore

@Suite struct SpendingTests {
    private static func group(_ budgets: FolderNode...) throws -> PeriodGroup {
        let ledger = Ledger.read(root: .folder("研究費", [.folder("2026年度", budgets)]))
        return try #require(ledger.periodGroups.first)
    }

    private static func budget(_ name: String, ordered: [String], considering: [String] = []) -> FolderNode {
        .folder(
            name,
            [
                .folder("10_検討中", considering.map { .folder($0) }),
                .folder("20_発注済", ordered.map { .folder($0) }),
            ])
    }

    private static func text(_ spending: Spending) -> [String] {
        spending.months.map { "\($0.month.year)-\($0.month.month) \($0.yen) \($0.cumulative)" }
    }

    @Test("月ごとに積み、年をまたいで、案件の無い月も 0 円で埋める")
    func months() throws {
        let spending = try Self.group(
            Self.budget("科研費A_10万円", ordered: ["2027-02-01_机_300円", "2026-11-30_電球_100円"]),
            Self.budget("科研費B_10万円", ordered: ["2026-11-01_棚_20円"])
        ).spending
        #expect(
            Self.text(spending) == ["2026-11 120 120", "2026-12 0 120", "2027-1 0 120", "2027-2 300 420"])
        #expect(spending.undatedCount == 0)
        #expect(spending.undatedYen == 0)
    }

    @Test("累計と日付の無い額の和は、引いた額の合計と一致する")
    func matchesTotal() throws {
        let group = try Self.group(
            Self.budget(
                "科研費A_1000円",
                ordered: ["2026-04-01_電球_100円", "机_200円", "2026-13-01_棚_30円", "2026-05-01_椅子"]),
            Self.budget("科研費B_500円", ordered: ["2026-04-02_工具_600円"]),
            // 金額の無い予算は、合計にも推移にも入れない
            Self.budget("科研費C", ordered: ["2026-04-03_時計_7円", "本_8円"]))
        let spending = group.spending
        #expect(Self.text(spending) == ["2026-4 700 700"])
        #expect(spending.undatedCount == 2)
        #expect(spending.undatedYen == 230)
        #expect(group.total?.deducted == 700 + 230)
    }

    @Test("残額に入れない段階の案件は積まない")
    func excludesStagesNotDeducted() throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    Self.budget(
                        "科研費A_1000円", ordered: ["2026-04-01_電球_100円"], considering: ["2026-06-01_机_200円"])
                ]),
            rules: [FolderPath(["科研費A_1000円"]): BalanceRules(text: "検討中: 引かない")])
        let group = try #require(ledger.periodGroups.first)
        #expect(Self.text(group.spending) == ["2026-4 100 100"])
        #expect(group.total?.deducted == 100)
        #expect(group.total?.notDeducted == 200)
    }

    @Test("日付のある案件が無ければ、月は 1 つも無い")
    func noDates() throws {
        let undated = try Self.group(Self.budget("科研費A_1000円", ordered: ["電球_100円"])).spending
        #expect(undated.months.isEmpty)
        #expect(undated.undatedCount == 1)
        #expect(try Self.group(Self.budget("科研費A_1000円", ordered: [])).spending.months.isEmpty)
    }

    @Test(
        "使った割合は超過すると 1 を超え、0 円の予算では計算しない",
        arguments: [("1000円", 0.25), ("250円", 1), ("100円", 2.5), ("0円", nil)] as [(String, Double?)])
    func usedRatio(amount: String, expected: Double?) throws {
        let group = try Self.group(Self.budget("科研費A_\(amount)", ordered: ["電球_250円"]))
        #expect(try #require(group.total).usedRatio == expected)
    }
}
