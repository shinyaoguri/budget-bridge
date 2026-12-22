import Foundation

/// 段階ごとの列に案件を並べたもの。予算と流れをまたいで、同じ段階を 1 列に合わせる。
public struct Board: Hashable, Sendable {
    public struct Column: Hashable, Sendable, Identifiable {
        /// 名前が同じでも、残額への効き方が違えば別の列にする
        public struct ID: Hashable, Sendable {
            public let name: String
            public let phase: Stage.Phase

            public init(_ stage: Stage) {
                name = stage.name
                phase = stage.phase
            }
        }

        public let id: ID
        /// 合わせた段階のうち、いちばん小さい番号。列の並びを決める
        public fileprivate(set) var number: Int
        public fileprivate(set) var cards: [Card] = []

        public var name: String { id.name }
        public var phase: Stage.Phase { id.phase }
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
