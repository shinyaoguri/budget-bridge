import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridge

@Suite struct CalendarDayTests {
    @Test("カレンダーに渡した日が、同じ日のまま戻る", arguments: ["2000-01-01", "2026-12-22", "2028-02-29", "2099-12-31"])
    func roundTrip(text: String) throws {
        var draft = CaseDraft()
        draft.date = text
        let day = try #require(draft.day)
        #expect(CalendarDate(try #require(day.noon)) == day)
    }

    @Test("名前に書けない年の日は、選べない")
    func outOfRange() throws {
        let last = try #require(CalendarDate(year: 2099, month: 12, day: 31)?.noon)
        #expect(CalendarDate(last.addingTimeInterval(24 * 60 * 60)) == nil)
    }
}
