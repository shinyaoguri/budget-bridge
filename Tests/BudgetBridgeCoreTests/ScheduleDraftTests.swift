import Testing

@testable import BudgetBridgeCore

@Suite struct ScheduleDraftTests {
    private static let year = FiscalYear(periodName: "2026年度")
    private static let memo = """
        種別: 補助金
        開始：2026-06-01
        発注の締切:  2026.12.18
        中間報告: 2026-10-30

        担当は事務の窓口
        終了: ここは文章
        """

    private static func draft(_ text: String? = memo) throws -> ScheduleDraft {
        try #require(ScheduleDraft(memo: text.map { .text($0) }))
    }

    private static func problem(
        _ draft: ScheduleDraft, fiscalYear: FiscalYear? = year
    ) -> BudgetProblem? {
        do throws(BudgetProblem) {
            _ = try draft.newText(fiscalYear: fiscalYear)
            return nil
        } catch { return error }
    }

    @Test("期間と、値が日付の項目だけを欄に入れる。何も変えなければ書かない")
    func read() throws {
        let draft = try Self.draft()
        #expect(draft.start == "2026-06-01")
        #expect(draft.end == "")
        #expect(
            draft.rows.map { [$0.label, $0.date] } == [["発注の締切", "2026.12.18"], ["中間報告", "2026-10-30"]])
        #expect(draft.changes.isEmpty)
        #expect(try draft.newText(fiscalYear: Self.year) == nil)
        #expect(try ScheduleDraft().newText(fiscalYear: Self.year) == nil)
    }

    @Test("書き換えると読めなかった分を失うメモは、入力させない")
    func unreadable() {
        #expect(ScheduleDraft(memo: .unread) == nil)
        #expect(ScheduleDraft(memo: .unsupported) == nil)
        #expect(ScheduleDraft(memo: nil) != nil)
    }

    @Test("直した行だけを変え、ほかの行・区切り・空白・文章は元の文字のまま残す")
    func edit() throws {
        var draft = try Self.draft()
        draft.start = "20260701"
        draft.end = " 2027.1.31 "
        draft.rows[0].label = " 注文の締切 "
        draft.rows.remove(at: 1)
        draft.rows.append(.init(label: "納品の締切", date: "2027-01-20"))
        draft.rows.append(.init(label: " ", date: ""))
        let text = try draft.newText(fiscalYear: Self.year)
        #expect(
            text == """
                種別: 補助金
                開始：2026-07-01
                注文の締切:  2026-12-18
                終了: 2027-01-31
                納品の締切: 2027-01-20

                担当は事務の窓口
                終了: ここは文章
                """)
        #expect(
            draft.changes.map { [$0.label, $0.old, $0.new] } == [
                ["開始", "2026-06-01", "2026-07-01"], ["終了", nil, "2027-01-31"],
                ["注文の締切", "発注の締切 2026.12.18", "注文の締切 2026-12-18"],
                ["納品の締切", nil, "納品の締切 2027-01-20"], ["中間報告", "中間報告 2026-10-30", nil],
            ])
        // 書いたものを読み直しても、同じ日付になる
        let schedule = BudgetSchedule(memo: text.map { .text($0) }, fiscalYear: Self.year)
        #expect(schedule.problem == nil)
        #expect(
            schedule.entries.map(\.date.text) == ["2026-07-01", "2026-12-18", "2027-01-20", "2027-01-31"])
    }

    @Test("改行の種類と、触っていない読めない値もそのまま残す")
    func keep() throws {
        var draft = try Self.draft("終了: 1月末\r\n報告: 2027-02-30\r\n")
        #expect(draft.end == "1月末")
        draft.rows.append(.init(label: "納品", date: "2027-01-20"))
        #expect(
            try draft.newText(fiscalYear: Self.year)
                == "終了: 1月末\r\n報告: 2027-02-30\r\n納品: 2027-01-20\r\n")
    }

    @Test("無いメモにも、項目の無いメモにも書ける。消せば項目ごと無くなる")
    func addAndClear() throws {
        for (text, expected) in [(nil, "終了: 2027-01-31\n"), ("覚え書き", "終了: 2027-01-31\n\n覚え書き")] {
            var draft = try Self.draft(text)
            draft.end = "2027-01-31"
            let written = try #require(try draft.newText(fiscalYear: Self.year))
            #expect(written == expected)
            var cleared = try Self.draft(written)
            cleared.end = ""
            #expect(try cleared.newText(fiscalYear: Self.year) == (text ?? ""))
        }
    }

    @Test("同じ期間の項目が 2 つあれば、直したときに 1 つにする")
    func repeatedBound() throws {
        var draft = try Self.draft("終了: 2027-01-31\n種別: 補助金\n終了: 2027-02-28\n")
        draft.end = "2027-03-10"
        #expect(try draft.newText(fiscalYear: Self.year) == "終了: 2027-03-10\n種別: 補助金\n")
    }

    @Test("消した後に、文章が日付の項目と読まれるなら書かない")
    func misread() throws {
        var draft = try Self.draft("終了: 2027-01-31\n\n控え: 2026-05-01\n")
        draft.end = ""
        #expect(Self.problem(draft) == .unwritableDates)
    }

    @Test(
        "書けないラベルと日付は、理由を付けて断る",
        arguments: [
            ("締切", "12-18", .unreadableDate("締切")), ("締切", "2027-02-30", .unreadableDate("締切")),
            ("締切", " ", .missingDate("締切")), (" ", "2026-12-18", .missingDateLabel),
            ("発注:締切", "2026-12-18", .unusableDateLabel("発注:締切")),
            ("2026", "2026-12-18", .unusableDateLabel("2026")),
            ("終了", "2026-12-18", .unusableDateLabel("終了")),
            (" 中間報告", "2026-12-18", .repeatedDateLabel("中間報告")),
            ("種別", "2026-12-18", .repeatedDateLabel("種別")),
        ] as [(String, String, BudgetProblem)])
    func refused(label: String, date: String, expected: BudgetProblem) throws {
        var draft = try Self.draft()
        draft.rows.append(.init(label: label, date: date))
        #expect(Self.problem(draft) == expected)
    }

    @Test("元から同じラベルが 2 つあっても、日付は直せる")
    func repeatedLabels() throws {
        var draft = try Self.draft("報告: 2026-10-30\n報告: 2027-02-10\n")
        draft.rows[1].date = "2027-02-20"
        #expect(try draft.newText(fiscalYear: Self.year) == "報告: 2026-10-30\n報告: 2027-02-20\n")
        draft.rows[1].label = "最終報告"
        #expect(try draft.newText(fiscalYear: Self.year) == "報告: 2026-10-30\n最終報告: 2027-02-20\n")
    }

    @Test("終了が開始より前なら断る。空の側は年度で補って比べ、同じ日は許す")
    func reversed() throws {
        var draft = ScheduleDraft()
        draft.end = "2026-03-31"
        #expect(Self.problem(draft) == .reversedDates)
        #expect(Self.problem(draft, fiscalYear: nil) == nil)
        draft.end = "2026-04-01"
        #expect(Self.problem(draft) == nil)
        draft.start = "2026-04-02"
        #expect(Self.problem(draft) == .reversedDates)
        draft.end = "年度末"
        #expect(Self.problem(draft) == .unreadableDate("終了"))
    }
}
