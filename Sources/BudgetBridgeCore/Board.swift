import Foundation

/// 段階ごとの列に案件を並べたもの。予算と流れをまたいで、同じ段階を 1 列に合わせる。
public struct Board: Hashable, Sendable {
    public struct Column: Hashable, Sendable, Identifiable {
        /// 番号が違っても、名前が同じなら同じ列にする
        public struct ID: Hashable, Sendable {
            public let name: String

            public init(name: String) { self.name = name }
            public init(_ stage: Stage) { self.init(name: stage.name) }
        }

        public let id: ID
        /// 合わせた段階のうち、いちばん小さい番号。列の並びを決める
        public fileprivate(set) var number: Int
        public fileprivate(set) var cards: [Card] = []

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
        public let budgetName: String
        public let budgetPath: FolderPath

        public var id: FolderPath { item.path }
    }

    public let columns: [Column]

    public init(budgets: [Budget]) {
        var columns: [Column.ID: Column] = [:]
        for budget in budgets {
            for stage in budget.stages.map(\.stage) {
                let id = Column.ID(stage)
                var column = columns[id] ?? Column(id: id, number: stage.number)
                column.number = min(column.number, stage.number)
                columns[id] = column
            }
            for item in budget.cases {
                columns[Column.ID(item.stage)]?.cards.append(
                    Card(item: item, budgetName: budget.name, budgetPath: budget.path))
            }
        }
        self.columns = columns.values
            .map { column in
                var column = column
                column.cards.sort(by: Self.isOrderedBefore)
                return column
            }
            .sorted { ($0.number, $0.name) < ($1.number, $1.name) }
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
