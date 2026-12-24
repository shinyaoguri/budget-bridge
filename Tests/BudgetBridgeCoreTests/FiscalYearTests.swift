import Foundation
import Testing

@testable import BudgetBridgeCore

@Suite struct FiscalYearTests {
    private static func day(_ year: Int, _ month: Int, _ day: Int) throws -> CalendarDate {
        try #require(CalendarDate(year: year, month: month, day: day))
    }

    @Test(
        "まとまりの名前が年度で始まるときだけ読む",
        arguments: [
            ("2026年度", 2026), ("２０２６年度", 2026), ("2026年度 科研費", 2026), ("科研費", nil), ("2026年", nil),
            ("旧2026年度", nil), ("26年度", nil),
            // いつ終わるか決められない
            ("2026年度-2028年度", nil), ("2026-2028年度", nil),
            // 終わりの日を表せない
            ("2099年度", nil),
        ] as [(String, Int?)])
    func reads(name: String, year: Int?) {
        #expect(FiscalYear(periodName: name)?.start.year == year)
    }

    @Test("年度の初日と最終日を含み、その外では残りも割合も出さない")
    func boundaries() throws {
        let year = try #require(FiscalYear(periodName: "2026年度"))
        let (first, last) = (try Self.day(2026, 4, 1), try Self.day(2027, 3, 31))
        #expect(year.daysLeft(on: first) == 364)
        #expect(year.elapsedRatio(on: first) == 1.0 / 365)
        #expect(year.daysLeft(on: last) == 0)
        #expect(year.elapsedRatio(on: last) == 1)
        #expect(!year.isOver(on: last))
        let (before, after) = (try Self.day(2026, 3, 31), try Self.day(2027, 4, 1))
        #expect(year.isOver(on: after))
        #expect(!year.isOver(on: before))
        for outside in [before, after] {
            #expect(year.daysLeft(on: outside) == nil)
            #expect(year.elapsedRatio(on: outside) == nil)
        }
    }

    @Test("日数は、うるう日も含めて暦と一致する")
    func days() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let origin = try Self.day(2000, 1, 1)
        let start = try #require(calendar.date(from: DateComponents(year: 2000, month: 1, day: 1)))
        for offset in 0..<36_525 {
            let date = try #require(calendar.date(byAdding: .day, value: offset, to: start))
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let day = try Self.day(parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            guard day.days(since: origin) == offset else {
                Issue.record("\(day.text) が \(day.days(since: origin)) 日になる")
                return
            }
        }
        #expect(origin.days(since: try Self.day(2000, 1, 3)) == -2)
        #expect(FiscalYear(periodName: "2027年度")?.daysLeft(on: try Self.day(2027, 4, 1)) == 365)
    }
}
