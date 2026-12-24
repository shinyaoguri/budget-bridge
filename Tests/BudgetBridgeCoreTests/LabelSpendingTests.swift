import Testing

@testable import BudgetBridgeCore

@Suite struct LabelSpendingTests {
    private static func group(_ budgets: FolderNode...) throws -> PeriodGroup {
        let ledger = Ledger.read(root: .folder("研究費", [.folder("2026年度", budgets)]))
        return try #require(ledger.periodGroups.first)
    }

    private static func budget(_ name: String, ordered: [String], considering: [String] = []) -> FolderNode {
        .folder(
            name,
            [
                .folder("10_(検討中)", considering.map { .folder($0) }),
                .folder("20_発注済", ordered.map { .folder($0) }),
            ])
    }

    private static func text(_ spending: LabelSpending) -> [String] {
        spending.rows.map { "\($0.label ?? "なし") \($0.yen)" }
    }

    @Test("額の大きい順に並べ、ラベルの無い案件は、額が大きくても最後にまとめる")
    func rows() throws {
        let group = try Self.group(
            Self.budget("科研費A_10万円", ordered: ["電球_100円_#展示", "机_9000円", "棚_1円"]),
            Self.budget("科研費B_10万円", ordered: ["本_300円_#授業", "紙_50円_#展示"]))
        #expect(Self.text(group.labelSpending) == ["授業 300", "展示 150", "なし 9001"])
        #expect(!group.labelSpending.hasOverlap)
        #expect(group.total?.deducted == 300 + 150 + 9001)
    }

    @Test("ラベルが 2 つの案件はそれぞれに足して知らせる。同じラベルの重なりは 1 回だけ足す")
    func overlap() throws {
        let both = try Self.group(Self.budget("科研費A_1000円", ordered: ["電球_100円_#展示 #授業"])).labelSpending
        #expect(Set(Self.text(both)) == ["展示 100", "授業 100"])
        #expect(both.hasOverlap)
        let same = try Self.group(Self.budget("科研費A_1000円", ordered: ["電球_100円_#展示 #展示"])).labelSpending
        #expect(Self.text(same) == ["展示 100"])
        #expect(!same.hasOverlap)
    }

    @Test("残額から引いていないものは足さない")
    func onlyDeducted() throws {
        let group = try Self.group(
            Self.budget(
                "科研費A_1000円", ordered: ["電球_100円_#展示", "椅子_#展示"], considering: ["机_200円_#展示"]),
            // 金額の無い予算は、合計にも入れない
            Self.budget("科研費C", ordered: ["時計_7円_#展示"]))
        #expect(Self.text(group.labelSpending) == ["展示 100"])
    }

    @Test("ラベルの付いた案件が無ければ、行を作らない")
    func noLabels() throws {
        #expect(try Self.group(Self.budget("科研費A_1000円", ordered: ["電球_100円"])).labelSpending.rows.isEmpty)
        #expect(try Self.group(Self.budget("科研費A_1000円", ordered: [])).labelSpending.rows.isEmpty)
    }
}
