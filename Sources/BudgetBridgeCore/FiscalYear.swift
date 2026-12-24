import Foundation

/// 4 月 1 日から翌年 3 月 31 日までの年度
public struct FiscalYear: Hashable, Sendable {
    public let start: CalendarDate
    public let end: CalendarDate

    /// まとまりの名前から読む。`2026年度` で始まらなければ `nil`。
    /// `2026年度-2028年度` のように後ろにも数字があれば、いつ終わるか決められないので `nil`
    public init?(periodName: String) {
        guard
            let match = NameText.canonical(periodName).wholeMatch(of: /(20[0-9]{2})年度[^0-9]*/),
            let year = Int(match.1),
            let start = CalendarDate(year: year, month: 4, day: 1),
            let end = CalendarDate(year: year + 1, month: 3, day: 31)
        else { return nil }
        self.start = start
        self.end = end
    }

    public func isOver(on today: CalendarDate) -> Bool { end < today }

    /// 年度末までの日数。年度末の日は 0。年度の外なら `nil`
    public func daysLeft(on today: CalendarDate) -> Int? {
        contains(today) ? end.days(since: today) : nil
    }

    /// 年度のうち、今日までに過ぎた割合。年度の外なら `nil`
    public func elapsedRatio(on today: CalendarDate) -> Double? {
        guard contains(today) else { return nil }
        return Double(today.days(since: start) + 1) / Double(end.days(since: start) + 1)
    }

    private func contains(_ day: CalendarDate) -> Bool { start <= day && day <= end }
}

extension CalendarDate {
    /// `other` からの日数。`other` のほうが後なら負
    public func days(since other: CalendarDate) -> Int { dayNumber - other.dayNumber }

    /// 決まった日からの通し番号。3 月を年の始めとみなすと、うるう日が年の最後に来て、月の日数が式で書ける
    private var dayNumber: Int {
        let shiftedYear = month > 2 ? year : year - 1
        let shiftedMonth = (month + 9) % 12
        return 365 * shiftedYear + shiftedYear / 4 - shiftedYear / 100 + shiftedYear / 400
            + (153 * shiftedMonth + 2) / 5 + day
    }
}
