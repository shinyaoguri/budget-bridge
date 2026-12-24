import Foundation
import Testing

@testable import BudgetBridgeCore

/// 正規表現は使い回していて、走査と書類の読み取りは別々のスレッドから同時に使う (#178)
struct ConcurrentReadingTests {
    @Test("同時に読んでも、1 つずつ読んだときと同じ結果になる")
    func readsConcurrently() async {
        let names = (0..<200).map { "2026-04-\($0 % 28 + 1)_部品\($0)_$\($0 + 1)_\(1000 + $0)円_#消耗品" }
        let lines = ["請求書番号: A-0001", "請求日 2026年4月1日", "合計 12,800円", "TOTAL $120.50"]
        let results = await withTaskGroup(of: ([CaseName.Reading], DocumentFacts).self) { group in
            for _ in 0..<16 {
                group.addTask { (names.map(CaseName.read), DocumentFacts(lines: lines)) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        let expected = names.indices.map { index in
            CaseName(
                date: CalendarDate(year: 2026, month: 4, day: index % 28 + 1), title: "部品\(index)",
                foreignAmount: ForeignAmount(currency: "USD", value: Decimal(index + 1)),
                amount: Amount(parts: [1000 + index]), labels: ["消耗品"])
        }
        #expect(results.count == 16)
        for (readings, facts) in results {
            #expect(readings.map(\.name) == expected)
            #expect(readings.flatMap(\.issues) == [])
            #expect(facts.labeledInvoiceNumbers == ["A-0001"])
            #expect(facts.amounts.first == 12800)
            #expect(facts.foreignAmounts.first?.value == Decimal(string: "120.5"))
            #expect(facts.decisiveDate == CalendarDate(year: 2026, month: 4, day: 1))
        }
    }
}
