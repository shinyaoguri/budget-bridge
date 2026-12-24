import Foundation

/// 案件と、それがある予算。カンバン・検索・詳細など、案件を予算の外で扱うところで使う
public struct LocatedCase: Hashable, Sendable, Identifiable {
    public let item: Case
    public let budgetPath: FolderPath
    public let budgetName: String

    init(_ item: Case, in budget: Budget) {
        self.item = item
        budgetPath = budget.path
        budgetName = budget.name
    }

    public var id: FolderPath { item.path }
    /// 今のフォルダ名
    public var folderName: String { id.name ?? "" }
    /// 予算を置いているまとまり。省略されていれば `nil`
    public var period: String? { budgetPath.parent.name }

    /// 日付の古い順。日付の無いものは後ろ
    static func isOrderedBefore(_ lhs: LocatedCase, _ rhs: LocatedCase) -> Bool {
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

extension Budget {
    /// 予算のすべての案件
    var cards: [LocatedCase] { cases.map { LocatedCase($0, in: self) } }
}

extension Ledger {
    /// すべての予算の案件
    public var cards: [LocatedCase] { budgets.flatMap(\.cards) }

    /// 案件に付いているすべてのラベル
    public var labels: [String] {
        Set(budgets.flatMap(\.cases).flatMap(\.name.labels))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// 案件の金額の合計。残額に入れない段階でも、同じように足す
public struct CaseTotal: Hashable, Sendable {
    public let yen: Int
    /// 足した中に、まだ確定していない金額がある
    public let isApproximate: Bool
    /// 金額が無いか決めきれず、足していない案件の数
    public let uncounted: Int

    public init(of cases: [Case]) {
        let amounts = cases.compactMap(\.countableAmount)
        yen = amounts.reduce(0) { $0 + $1.yen }
        isApproximate = amounts.contains(where: \.isApproximate)
        uncounted = cases.count - amounts.count
    }
}
