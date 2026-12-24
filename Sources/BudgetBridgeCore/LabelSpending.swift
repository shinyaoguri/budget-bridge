import Foundation

/// 残額から引いている額を、案件のラベルごとに足したもの
public struct LabelSpending: Hashable, Sendable {
    public struct Row: Hashable, Sendable {
        /// ラベルの無い案件をまとめた行なら `nil`
        public let label: String?
        public let yen: Int
    }

    /// 額の大きい順。ラベルの無い案件の行は最後。ラベルの付いた案件が 1 件も無ければ空
    public let rows: [Row]
    /// ラベルが 2 つ以上の案件を、それぞれの行に足している。行の和は、引いた額より大きくなる
    public let hasOverlap: Bool

    init(of deductions: [Budget.Deduction]) {
        var byLabel: [String: Int] = [:]
        for deduction in deductions {
            for label in deduction.labels { byLabel[label, default: 0] += deduction.yen }
        }
        let unlabeled = deductions.filter(\.labels.isEmpty)
        let ordered = byLabel.sorted { lhs, rhs in
            guard lhs.value == rhs.value else { return lhs.value > rhs.value }
            return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
        }
        var rows = ordered.map { Row(label: $0.key, yen: $0.value) }
        if !rows.isEmpty, !unlabeled.isEmpty {
            rows.append(Row(label: nil, yen: unlabeled.reduce(0) { $0 + $1.yen }))
        }
        self.rows = rows
        hasOverlap = deductions.contains { $0.labels.count > 1 }
    }
}

extension PeriodGroup {
    /// 何に使ったか。`total` と同じく、金額の無い予算は入れない
    public var labelSpending: LabelSpending {
        LabelSpending(of: budgets.filter { $0.amount != nil }.flatMap(\.deductions))
    }
}
