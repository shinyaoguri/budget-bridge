import Foundation

/// 1 つの予算の案件を、段階ごとの列に並べたもの。流れをまたいで、同じ名前の段階を 1 列に合わせる。
public struct Board: Hashable, Sendable {
    public struct Column: Hashable, Sendable, Identifiable {
        /// 番号が違っても、名前が同じなら同じ列にする
        public struct ID: Hashable, Sendable {
            public let name: String

            public init(name: String) { self.name = name }
            public init(_ stage: Stage) { self.init(name: stage.name) }
        }

        public let id: ID
        /// 合わせた段階の枝。流れによって違えば `nil`
        public let branch: Character?
        public let cards: [Card]

        public var name: String { id.name }
        public var subtotal: Subtotal { Subtotal(of: cards.map(\.item)) }
    }

    /// 1 つの列の案件の合計。残額に入れない段階でも、同じように足す
    public struct Subtotal: Hashable, Sendable {
        public let yen: Int
        /// 足した中に、まだ確定していない金額がある
        public let isApproximate: Bool
        /// 金額が無いか決めきれず、足していない案件の数
        public let uncounted: Int

        init(of cases: [Case]) {
            let amounts = cases.compactMap(\.countableAmount)
            yen = amounts.reduce(0) { $0 + $1.yen }
            isApproximate = amounts.contains(where: \.isApproximate)
            uncounted = cases.count - amounts.count
        }
    }

    public struct Card: Hashable, Sendable, Identifiable {
        public let item: Case
        public let budgetPath: FolderPath

        public var id: FolderPath { item.path }
    }

    public let columns: [Column]

    /// - Parameter filter: 出す案件の条件。合う案件が無い段階も、列は残す
    public init(budget: Budget, filter: LabelFilter = LabelFilter()) {
        let stages = Dictionary(grouping: budget.stages.map(\.stage), by: Column.ID.init)
        let cards = Dictionary(
            grouping: budget.cases.filter { filter.matches($0.name) }
                .map { Card(item: $0, budgetPath: budget.path) },
            by: { Column.ID($0.item.stage) })
        // 流れが違う同じ名前の段階は、番号の小さいほうの位置に置く
        let order = StageOrder(stages.values.compactMap { $0.min { $0.number < $1.number } })
        columns = order.stages.map { stage in
            let id = Column.ID(stage)
            let isSameBranch = stages[id, default: []].allSatisfy { $0.branch == stage.branch }
            return Column(
                id: id, branch: isSameBranch ? stage.branch : nil,
                cards: cards[id, default: []].sorted(by: Self.isOrderedBefore))
        }
    }

    /// 日付の古い順。日付の無いものは後ろ
    private static func isOrderedBefore(_ lhs: Card, _ rhs: Card) -> Bool {
        switch (lhs.item.name.date, rhs.item.name.date) {
        case (let left?, let right?) where left != right: return left < right
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        let order = lhs.item.name.title.localizedStandardCompare(rhs.item.name.title)
        return order == .orderedSame
            ? lhs.id.description < rhs.id.description : order == .orderedAscending
    }
}
