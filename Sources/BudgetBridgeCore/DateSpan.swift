/// 始まりの日から終わりの日まで。両端の日を含む
public struct DateSpan: Hashable, Sendable {
    public let start: CalendarDate
    public let end: CalendarDate

    /// 終わりのほうが前なら `nil`
    public init?(start: CalendarDate, end: CalendarDate) {
        guard start <= end else { return nil }
        self.start = start
        self.end = end
    }

    public func contains(_ day: CalendarDate) -> Bool { start <= day && day <= end }

    /// 終わりの日までの日数。終わりの日は 0。期間の外なら `nil`
    public func daysLeft(on today: CalendarDate) -> Int? {
        contains(today) ? end.days(since: today) : nil
    }

    /// 期間のうち、この日の終わりまでに過ぎる割合。期間の外なら `nil`
    public func elapsedRatio(on day: CalendarDate) -> Double? {
        guard contains(day) else { return nil }
        return Double(day.days(since: start) + 1) / Double(end.days(since: start) + 1)
    }
}
