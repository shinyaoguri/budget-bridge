import Testing

@testable import BudgetBridgeCore

@Suite struct PeriodListTests {
    private static let ledger = Ledger.read(
        root: .folder(
            "研究費",
            ["2025年度", "FY2026"].map {
                .folder($0, [.folder("科研費A_10万円", [.folder("10_検討中"), .folder("80_完了")])])
            }))
    private let choices = ledger.periodChoices(typed: "2027年度")

    @Test(
        "まだ無い名前を打ったときだけ、新しく作る行を足す",
        arguments: [
            ("2027年度", "2027年度"), (" 2027年度 ", "2027年度"), ("2025", "2025"),
            ("2025年度", nil), (" fy2026 ", nil), ("", nil), (" ", nil),
        ])
    func choices(text: String, new: String?) {
        let existing: [PeriodList.Choice] = [.existing("2025年度"), .existing("FY2026")]
        #expect(Self.ledger.periodChoices(typed: text) == existing + (new.map { [.new($0)] } ?? []))
        #expect(Ledger().periodChoices(typed: text).count == (text.allSatisfy(\.isWhitespace) ? 0 : 1))
    }

    @Test("矢印キーは、閉じていれば開くだけで、端では止まる")
    func move() {
        var list = PeriodList()
        list.move(by: 1, in: choices)
        #expect(list.isOpen && list.highlighted == nil)
        list.move(by: 1, in: choices)
        #expect(list.highlighted == .existing("2025年度"))
        list.move(by: -1, in: choices)
        #expect(list.highlighted == .existing("2025年度"))
        for _ in 0..<5 { list.move(by: 1, in: choices) }
        #expect(list.highlighted == .new("2027年度"))
        list.close()
        list.open()
        list.move(by: -1, in: choices)
        #expect(list.highlighted == .new("2027年度"))
        list.close()
        list.open()
        list.move(by: 1, in: [])
        #expect(list.highlighted == nil)
    }

    @Test("Return は、選びかけた行があるときだけ選んで閉じる")
    func confirm() {
        var list = PeriodList()
        list.open()
        #expect(list.confirm() == nil)
        list.move(by: 1, in: choices)
        #expect(list.confirm() == .existing("2025年度"))
        #expect(list == PeriodList())
        // 続けて押した Return は、選び直さずに先へ進める
        #expect(list.confirm() == nil)
    }

    @Test("選びかけた後に打ち直せば、次の Return は打った名前を捨てない")
    func typed() {
        var list = PeriodList()
        list.open()
        list.move(by: 1, in: choices)
        list.typed()
        #expect(list.isOpen)
        #expect(list.confirm() == nil)
        // 閉じていても、打てば開く
        list.close()
        list.typed()
        #expect(list.isOpen)
    }
}
