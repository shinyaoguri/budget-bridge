import Testing

@testable import BudgetBridgeCore

@Suite struct LabelFilterTests {
    private let budgets = Ledger.read(
        root: .folder(
            "研究費",
            [
                .folder(
                    "科研費A_10万円",
                    [
                        .folder(
                            "10_検討中",
                            [
                                .folder("電球_500円_#カード #展示"), .folder("工具_800円_#カード #カード"),
                                .folder("本棚_900円_#展示会"), .folder("机_700円"),
                            ]),
                        .folder("80_完了"),
                    ])
            ])
    ).budgets

    private func filter(_ labels: String...) -> LabelFilter {
        var filter = LabelFilter()
        for label in labels { filter.toggle(label) }
        return filter
    }

    private func titles(_ filter: LabelFilter) -> Set<String> {
        Set(budgets.flatMap(\.cases).map(\.name).filter(filter.matches).map(\.title))
    }

    @Test("何も選んでいなければ、ラベルの無い取引も出す")
    func empty() {
        #expect(titles(filter()) == ["電球", "工具", "本棚", "机"])
        // 2 回選ぶと外れる
        #expect(filter("展示", "展示").isEmpty)
    }

    @Test("選んだラベルがすべて付いた取引だけにする。名前の一部が同じラベルは別のもの")
    func matchesAll() {
        #expect(titles(filter("カード")) == ["電球", "工具"])
        #expect(titles(filter("展示")) == ["電球"])
        #expect(titles(filter("カード", "展示")) == ["電球"])
        #expect(titles(filter("カード", "展示会")).isEmpty)
    }

    @Test("選べるのは、加えても取引が残るラベルだけ。選んであるものは、0 件でも外せるように残す")
    func choices() throws {
        let budget = try #require(budgets.first)
        func choices(_ filter: LabelFilter) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: filter.choices(in: budget).map { ($0.label, $0.count) })
        }
        #expect(choices(filter()) == ["カード": 2, "展示": 1, "展示会": 1])
        #expect(choices(filter("カード")) == ["カード": 2, "展示": 1])
        #expect(choices(filter("無い")) == ["無い": 0])
        #expect(filter().choices(in: Budget(path: budget.path, name: "空", amount: nil)).isEmpty)
    }
}
