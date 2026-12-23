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
}
