import Foundation

/// 時刻も時差も持たない日付。
public struct CalendarDate: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// 暦に無い日付なら `nil`
    public init?(year: Int, month: Int, day: Int) {
        guard (2000...2099).contains(year), (1...12).contains(month) else { return nil }
        let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        guard (1...days).contains(day) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// `2026-12-22`
    public var text: String {
        let pad = { (number: Int) in number < 10 ? "0\(number)" : "\(number)" }
        return "\(year)-\(pad(month))-\(pad(day))"
    }

    enum Reading: Equatable {
        case date(CalendarDate)
        /// 日付の形をしているのに、暦に無い
        case impossible
        case notDate
    }

    nonisolated(unsafe) private static let separated = /([0-9]{4})[-.]([0-9]{1,2})[-.]([0-9]{1,2})/
    nonisolated(unsafe) private static let joined = /(20[0-9]{2})([0-9]{2})([0-9]{2})/

    /// `2026-12-22` `2026.12.22` `20261222` を読む
    static func read(_ text: String) -> Reading {
        let canonical = NameText.canonical(text)
        let fields: (Substring, Substring, Substring)
        if let match = canonical.wholeMatch(of: separated) {
            fields = (match.1, match.2, match.3)
        } else if let match = canonical.wholeMatch(of: joined) {
            fields = (match.1, match.2, match.3)
        } else {
            return .notDate
        }
        guard let year = Int(fields.0), let month = Int(fields.1), let day = Int(fields.2),
            let date = CalendarDate(year: year, month: month, day: day)
        else { return .impossible }
        return .date(date)
    }
}
