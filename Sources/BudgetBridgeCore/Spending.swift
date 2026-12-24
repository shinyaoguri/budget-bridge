/// 暦の年と月
public struct YearMonth: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int

    public init(_ date: CalendarDate) { (year, month) = (date.year, date.month) }

    private init(year: Int, month: Int) { (self.year, self.month) = (year, month) }

    public var next: YearMonth {
        month == 12 ? YearMonth(year: year + 1, month: 1) : YearMonth(year: year, month: month + 1)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

/// 残額から引いている案件を、名前にある日付の月ごとに積んだもの。
///
/// フォルダに履歴は無いので、その時点の残額ではない。段階を動かすと、過去の月の額も変わる。
public struct Spending: Hashable, Sendable {
    public struct Month: Hashable, Sendable {
        public let month: YearMonth
        public let yen: Int
        /// この月までの合計
        public let cumulative: Int
    }

    /// 最初の月から最後の月まで。間の月は、案件が無くても 0 円で入れる
    public let months: [Month]
    /// 日付が無く、どの月にも入れていない案件の数と合計
    public let undatedCount: Int
    public let undatedYen: Int

    init(of deductions: [Budget.Deduction]) {
        var byMonth: [YearMonth: Int] = [:]
        var undated: [Int] = []
        for deduction in deductions {
            if let date = deduction.date {
                byMonth[YearMonth(date), default: 0] += deduction.yen
            } else {
                undated.append(deduction.yen)
            }
        }
        var months: [Month] = []
        if var month = byMonth.keys.min(), let last = byMonth.keys.max() {
            var cumulative = 0
            while month <= last {
                let yen = byMonth[month] ?? 0
                cumulative += yen
                months.append(Month(month: month, yen: yen, cumulative: cumulative))
                month = month.next
            }
        }
        self.months = months
        undatedCount = undated.count
        undatedYen = undated.reduce(0, +)
    }
}

extension PeriodGroup {
    /// 引いた額の推移。`total` と同じく、金額の無い予算は入れない
    public var spending: Spending {
        Spending(of: budgets.filter { $0.amount != nil }.flatMap(\.deductions))
    }
}
