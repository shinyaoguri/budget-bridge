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
        /// 合わせた段階のうち、いちばん小さい番号。予算の中の前後だけでは決まらない列の並びを決める
        public fileprivate(set) var number: Int
        /// 合わせた段階の枝。予算によって違えば `nil`
        public fileprivate(set) var branch: Character?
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

    /// - Parameter filter: 出す案件の条件。合う案件が無い段階も、列は残す
    public init(budgets: [Budget], filter: LabelFilter = LabelFilter()) {
        var columns: [Column.ID: Column] = [:]
        for budget in budgets {
            for stage in budget.stages.map(\.stage) {
                let id = Column.ID(stage)
                var column = columns[id] ?? Column(id: id, number: stage.number, branch: stage.branch)
                column.number = min(column.number, stage.number)
                if column.branch != stage.branch { column.branch = nil }
                columns[id] = column
            }
            for item in budget.cases where filter.matches(item.name) {
                columns[Column.ID(item.stage)]?.cards.append(
                    Card(item: item, budgetName: budget.name, budgetPath: budget.path))
            }
        }
        self.columns = Self.ordered(columns, in: budgets)
            .map { column in
                var column = column
                column.cards.sort(by: Self.isOrderedBefore)
                return column
            }
    }

    /// どの予算の中での前後も崩さない順に並べる。
    ///
    /// 番号の付け方は予算ごとに違うので、別の予算の番号とは、どちらが先でもよいときにだけ比べる。
    /// 予算どうしで順番が食い違うときも、番号で決める。同じ枝の列は、間にほかの枝を挟まずに続ける。
    private static func ordered(_ columns: [Column.ID: Column], in budgets: [Budget]) -> [Column] {
        var previous: [Column.ID: Set<Column.ID>] = [:]
        for budget in budgets {
            // 流れが違う同じ名前の段階は、番号の小さいほうで比べる
            let stages = Dictionary(
                budget.stages.map { (Column.ID($0.stage), $0.stage) },
                uniquingKeysWith: { $1.number < $0.number ? $1 : $0 })
            let order = StageOrder(stages.values)
            for stage in order.stages {
                for next in order.next(after: stage) {
                    previous[Column.ID(next), default: []].insert(Column.ID(stage))
                }
            }
        }

        var rest = columns.values.sorted {
            ($0.number, $0.branch.map(String.init) ?? "", $0.name)
                < ($1.number, $1.branch.map(String.init) ?? "", $1.name)
        }
        var result: [Column] = []
        while !rest.isEmpty {
            let waiting = Set(rest.map(\.id))
            let ready = rest.indices.filter { previous[rest[$0].id, default: []].isDisjoint(with: waiting) }
            let sameBranch = ready.first { index in
                guard let last = result.last, last.branch != nil else { return false }
                return rest[index].branch == last.branch
                    && previous[rest[index].id, default: []].contains(last.id)
            }
            result.append(rest.remove(at: sameBranch ?? ready.first ?? 0))
        }
        return result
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
