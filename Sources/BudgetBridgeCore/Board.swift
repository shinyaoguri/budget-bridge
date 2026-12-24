/// 1 つの予算の案件を、段階ごとの列に並べたもの。流れをまたいで、同じ名前の段階を 1 列に合わせる。
public struct Board: Hashable, Sendable {
    public struct Column: Hashable, Sendable, Identifiable {
        /// 番号が違っても、名前が同じなら同じ列にする
        public let id: StageName
        /// 合わせた段階の枝。流れによって違えば `nil`
        public let branch: Character?
        public let cards: [LocatedCase]

        public var name: String { id.name }
        public var subtotal: CaseTotal { CaseTotal(of: cards.map(\.item)) }
    }

    public let columns: [Column]

    /// - Parameter filter: 出す案件の条件。合う案件が無い段階も、列は残す
    public init(budget: Budget, filter: LabelFilter = LabelFilter()) {
        let stages = Dictionary(grouping: budget.stages.map(\.stage), by: StageName.init)
        let cards = Dictionary(
            grouping: budget.cards.filter { filter.matches($0.item.name) },
            by: { StageName($0.item.stage) })
        // 流れが違う同じ名前の段階は、番号の小さいほうの位置に置く
        let order = StageOrder(stages.values.compactMap { $0.min { $0.number < $1.number } })
        columns = order.stages.map { stage in
            let id = StageName(stage)
            let isSameBranch = stages[id, default: []].allSatisfy { $0.branch == stage.branch }
            return Column(
                id: id, branch: isSameBranch ? stage.branch : nil,
                cards: cards[id, default: []].sorted(by: LocatedCase.isOrderedBefore))
        }
    }
}
