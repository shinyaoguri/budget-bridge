import Testing

@testable import BudgetBridgeCore

@Suite struct PeriodGroupTests {
    private static func budget(_ name: String, _ cases: String...) -> FolderNode {
        .folder(name, [.folder("20_発注済", cases.map { .folder($0) }), .folder("80_完了")])
    }

    @Test("予算をまとまりごとに分け、まとまりの無い予算も 1 つにまとめる")
    func groups() {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("2025年度", [Self.budget("科研費A_10万円"), Self.budget("科研費B_10万円")]),
                    .folder("2026年度", [Self.budget("科研費A_10万円")]),
                    Self.budget("学内_10万円"),
                ]))
        let groups = Dictionary(
            uniqueKeysWithValues: ledger.periodGroups.map { ($0.path, $0.budgets.map(\.name)) })
        #expect(
            groups == [
                FolderPath(["2025年度"]): ["科研費A", "科研費B"],
                FolderPath(["2026年度"]): ["科研費A"],
                FolderPath(): ["学内"],
            ])
        #expect(ledger.periodGroups.flatMap(\.budgets) == ledger.budgets)
        #expect(Ledger().periodGroups.isEmpty)
    }

    @Test(
        "残額がマイナスか不完全の予算があるときだけ知らせる",
        arguments: [
            ("科研費B_500円", "電球_500円", false), ("科研費B_500円", "電球_501円", true),
            // 金額が無いと数えられない
            ("科研費B_500円", "電球", true),
            // 残額を計算しない予算
            ("科研費B", "電球_501円", false),
        ])
    func needsAttention(name: String, item: String, expected: Bool) throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("2025年度", [Self.budget("科研費A_10万円")]),
                    .folder("2026年度", [Self.budget("科研費A_10万円"), Self.budget(name, item)]),
                ]))
        try #require(ledger.budgets.count == 3)
        let attention = ledger.periodGroups.filter(\.needsAttention).map(\.path)
        #expect(attention == (expected ? [FolderPath(["2026年度"])] : []))
    }

    /// 2026年度に置いた予算の合計。ほかの年度の予算は足さない
    private static func group(_ budgets: FolderNode...) throws -> PeriodGroup {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [.folder("2025年度", [budget("科研費A_10万円", "机_7円")]), .folder("2026年度", budgets)]))
        return try #require(ledger.periodGroups.first { $0.path == FolderPath(["2026年度"]) })
    }

    @Test("まとまりの中の予算だけを足し、マイナスの予算はそのまま差し引く")
    func total() throws {
        let group = try Self.group(
            Self.budget("科研費A_1000円", "電球_300円", "机_200円"), Self.budget("科研費B_500円", "椅子_600円"))
        let total = try #require(group.total)
        #expect(total.budget == 1500)
        #expect(total.deducted == 1100)
        #expect(total.remaining == 400)
        #expect(!total.isIncomplete)
        #expect(group.budgetsWithoutAmount == 0)
        // 合計はプラスでも、マイナスの予算があることは知らせる
        #expect(group.needsAttention)
    }

    @Test("金額の無い予算は、案件の金額も足さずに、数だけを知らせる")
    func budgetsWithoutAmount() throws {
        let group = try Self.group(
            Self.budget("科研費A_1000円", "電球_300円"), Self.budget("科研費B", "椅子_600円"))
        #expect(group.total?.budget == 1000)
        #expect(group.total?.deducted == 300)
        #expect(group.budgetsWithoutAmount == 1)

        let onlyWithout = try Self.group(Self.budget("科研費B", "椅子_600円"))
        #expect(onlyWithout.total == nil)
        #expect(onlyWithout.budgetsWithoutAmount == 1)
    }

    @Test("数えられない案件が 1 つでもあれば、合計も不完全にする")
    func incompleteTotal() throws {
        let group = try Self.group(
            Self.budget("科研費A_1000円", "電球", "机"), Self.budget("科研費B_500円", "椅子"),
            Self.budget("科研費C_500円", "棚_100円"))
        let total = try #require(group.total)
        #expect(total.remaining == 1900)
        #expect(total.uncounted.count == 3)
    }
}
