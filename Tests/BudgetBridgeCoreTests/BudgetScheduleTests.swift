import Testing

@testable import BudgetBridgeCore

@Suite struct BudgetScheduleTests {
    private static func day(_ year: Int, _ month: Int, _ day: Int) throws -> CalendarDate {
        try #require(CalendarDate(year: year, month: month, day: day))
    }

    private static func schedule(_ memo: String?, period: String = "2026年度") -> BudgetSchedule {
        BudgetSchedule(memo: memo.map { .text($0) }, fiscalYear: FiscalYear(periodName: period))
    }

    private static func texts(_ schedule: BudgetSchedule) -> [String] {
        schedule.entries.map { "\($0.date.text) \($0.label)" }
    }

    @Test(
        "書いていない側は、年度の初めと終わりで補う",
        arguments: [
            (nil, "2026-04-01", "2027-03-31"), ("", "2026-04-01", "2027-03-31"),
            ("開始: 2026-06-01", "2026-06-01", "2027-03-31"),
            ("終了: 2027-01-31", "2026-04-01", "2027-01-31"),
            ("終了：２０２７．１．３１\n開始: 20260601", "2026-06-01", "2027-01-31"),
            // 年度をまたいで使える
            ("終了: 2028-03-31", "2026-04-01", "2028-03-31"),
            // 値が空なら、書いていないのと同じ
            ("開始: \n終了: ", "2026-04-01", "2027-03-31"),
            // 空行の後は、自由な文章
            ("種別: 補助金\n\n終了: 2027-01-31", "2026-04-01", "2027-03-31"),
        ] as [(String?, String, String)])
    func spans(memo: String?, start: String, end: String) {
        let schedule = Self.schedule(memo)
        #expect(schedule.problem == nil)
        #expect(schedule.span?.start.text == start)
        #expect(schedule.span?.end.text == end)
    }

    @Test("年度の分からないまとまりでは、両方あるときだけ期間が決まる。終了だけでも、過ぎたかは分かる")
    func withoutFiscalYear() throws {
        let period = "2026年度-2028年度"
        #expect(Self.schedule(nil, period: period).span == nil)
        #expect(Self.schedule("開始: 2026-06-01", period: period).span == nil)
        #expect(Self.schedule("開始: 2026-06-01\n終了: 2029-03-31", period: period).span != nil)
        let endOnly = Self.schedule("終了: 2029-03-31", period: period)
        #expect(endOnly.span == nil)
        #expect(endOnly.problem == nil)
        #expect(endOnly.daysOverdue(on: try Self.day(2029, 4, 2)) == 2)
        #expect(endOnly.isOver(on: try Self.day(2029, 4, 1)))
        #expect(!Self.schedule(nil, period: period).isOver(on: try Self.day(2090, 1, 1)))
    }

    @Test(
        "期間を決められなければ、年度とはみなさず理由を残す",
        arguments: [
            ("終了: 1月末", .undecided(item: "終了")), ("開始: 2026-02-30", .undecided(item: "開始")),
            ("終了: 2027-01-31\n終了: 2027-02-28", .undecided(item: "終了")),
            ("開始: 2027-02-01\n終了: 2027-01-31", .reversed), ("終了: 2026-03-31", .reversed),
        ] as [(String, BudgetSchedule.Problem)])
    func problems(memo: String, problem: BudgetSchedule.Problem) throws {
        let schedule = Self.schedule(memo + "\n中間報告: 2026-10-30")
        #expect(schedule.problem == problem)
        #expect(schedule.span == nil)
        #expect(schedule.markRatios.isEmpty)
        let today = try Self.day(2027, 3, 1)
        #expect(schedule.elapsedRatio(on: today) == nil)
        #expect(schedule.daysOverdue(on: today) == nil)
        // 畳むかどうかは、年度で決める
        #expect(!schedule.isOver(on: today))
        #expect(schedule.isOver(on: try Self.day(2027, 4, 1)))
        // 読めた日付は出す
        #expect(schedule.entries.contains { $0.label == "中間報告" })
    }

    @Test(
        "日付のつもりで書いてあるのに読まれない行を残す。推測では読まない",
        arguments: [
            ("終了 2027-01-31", ["終了 2027-01-31"]), ("種別: 補助金\n終了； 2027-01-31", ["終了； 2027-01-31"]),
            // 項目は、最初の空行までに書く
            ("\n終了: 2027-01-31\n", ["終了: 2027-01-31"]), ("種別: 補助金\r\n\r\n終了：2027.1.31", ["終了：2027.1.31"]),
            ("終了日: 2027-01-31", ["終了日: 2027-01-31"]), ("・終了: 2027-01-31", ["・終了: 2027-01-31"]),
            ("終 了: 2027-01-31", ["終 了: 2027-01-31"]),
            ("開始日 2026/6/1\n終了日 2027年1月31日", ["開始日 2026/6/1", "終了日 2027年1月31日"]),
            // 値の無い項目があっても、書いていないのと同じ
            ("終了:\n\n終了: 2027-02-30", ["終了: 2027-02-30"]),
            // ラベル付きの日付
            ("種別: 補助金\n発注の締切 2026-12-18", ["発注の締切 2026-12-18"]),
            ("発注の締切: 2026/12/18\n納品: １２月１８日", ["発注の締切: 2026/12/18", "納品: １２月１８日"]),
        ] as [(String, [String])])
    func overlooked(memo: String, lines: [String]) {
        let schedule = Self.schedule(memo)
        #expect(schedule.overlooked == lines)
        #expect(schedule.problem == nil)
        #expect(schedule.span?.start.text == "2026-04-01")
        #expect(schedule.span?.end.text == "2027-03-31")
    }

    @Test(
        "日付のつもりとは言えない行は知らせない",
        arguments: [
            "開始: 2026-06-01\n終了: 2027-01-31\n中間報告: 2026-10-30", "種別: 補助金\n\n終了: 2027-01-31 は、文章の中なので読まない",
            // 期間が項目として書いてあれば、文章に何があってもよい
            "終了: 2027-01-31\n\n終了 2027-02-28", "終了: 1月末\n\n終了 2027-02-28",
            // 番号や比率と区別できない
            "担当: 12-18\n比率: 1/2", "終了: 2027/1/31", "種別: 補助金\n10:30 に電話\n連絡済\n担当へ 連絡済 2026-12-18",
            "種別: 補助金\n\n発注の締切 2026-12-18", "開始\n終了",
            "終了報告 2027-01-31\n\n文",
        ])
    func notOverlooked(memo: String) { #expect(Self.schedule(memo).overlooked.isEmpty) }

    @Test("同じ日付を 2 度書いても、期間は決まる")
    func repeated() {
        #expect(Self.schedule("終了: 2027-01-31\n終了: 2027.1.31").span?.end.text == "2027-01-31")
    }

    @Test("メモを読めていなければ、期間を出さない")
    func unread() {
        let year = FiscalYear(periodName: "2026年度")
        #expect(BudgetSchedule(memo: .unread, fiscalYear: year).problem == .unread)
        #expect(BudgetSchedule(memo: .unread, fiscalYear: year).span == nil)
        #expect(BudgetSchedule(memo: .unsupported, fiscalYear: year).problem == .unsupported)
        #expect(BudgetSchedule(memo: .unsupported, fiscalYear: year).span == nil)
    }

    @Test("値が日付の項目だけを、項目の名前をラベルにして、早い順に並べる")
    func entries() {
        let schedule = Self.schedule(
            "種別: 補助金\n発注の締切: 2026-12-18\n終了: 2027-01-31\n担当: 12-18\n中間報告: 2026-10-30\n開始: 2026-06-01\n"
                + "納品の締切: 2027-01-31\n提出: 2026-11-31\n")
        #expect(
            Self.texts(schedule) == [
                "2026-06-01 開始", "2026-10-30 中間報告", "2026-12-18 発注の締切", "2027-01-31 納品の締切",
                "2027-01-31 終了",
            ])
        #expect(schedule.impossible == ["提出"])
        #expect(schedule.problem == nil)
    }

    @Test("過ぎた割合は、予算の期間で測る")
    func elapsed() throws {
        let today = try Self.day(2026, 12, 24)
        let percent = { (memo: String?) in
            Self.schedule(memo).elapsedRatio(on: today).map { Int($0 * 100) }
        }
        #expect(percent(nil) == 73)
        #expect(percent("終了: 2027-01-31") == 87)
        #expect(percent("終了: 2026-12-24") == 100)
        // 書いてある終了を過ぎたら、右の端に置く
        #expect(percent("終了: 2026-12-23") == 100)
        // 始まる前
        #expect(percent("開始: 2026-12-25") == nil)
        #expect(percent("開始: 2026-12-24\n終了: 2026-12-24") == 100)
        // 終わった年度の予算すべてに、線を出すことはしない
        #expect(Self.schedule(nil).elapsedRatio(on: try Self.day(2027, 4, 1)) == nil)
    }

    @Test("ラベル付きの日付は、その日の「今日」と同じ位置に置く。期間の外のものは置かない")
    func markRatios() throws {
        let schedule = Self.schedule("外: 2026-03-31\n中間報告: 2026-10-30\n終了: 2027-01-31\n報告: 2027-02-15")
        #expect(schedule.markRatios == [schedule.elapsedRatio(on: try Self.day(2026, 10, 30))])
    }

    @Test("次に来る日付は、今日を含めていちばん早いもの。同じ日のものはすべて返す")
    func next() throws {
        let schedule = Self.schedule("中間報告: 2026-10-30\n納品: 2027-01-31\n終了: 2027-01-31")
        let labels = { (day: CalendarDate) in schedule.next(on: day).map(\.label) }
        #expect(labels(try Self.day(2026, 10, 30)) == ["中間報告"])
        #expect(labels(try Self.day(2026, 10, 31)) == ["納品", "終了"])
        #expect(labels(try Self.day(2027, 2, 1)).isEmpty)
        #expect(schedule.daysOverdue(on: try Self.day(2027, 1, 31)) == nil)
        #expect(schedule.daysOverdue(on: try Self.day(2027, 2, 1)) == 1)
        #expect(!schedule.isOver(on: try Self.day(2027, 1, 31)))
        #expect(schedule.isOver(on: try Self.day(2027, 2, 1)))
    }

    @Test("読めなくなったメモは、改名を追って前の中身で補う。無くなったメモは補わない")
    func keepsMemos() {
        let (old, new) = (FolderPath(["予算_1円"]), FolderPath(["予算_2円"]))
        var before = Ledger()
        before.budgetMemos = [old: .text("終了: 2027-01-31"), FolderPath(["別"]): .text("")]
        var after = Ledger()
        after.budgetMemos = [new: .unread]
        after.keepMemos(from: before, renames: [FolderRename(from: old, to: new)])
        #expect(after.budgetMemos == [new: .text("終了: 2027-01-31")])
        after.budgetMemos = [new: .text("新しい")]
        after.keepMemos(from: before, renames: [FolderRename(from: old, to: new)])
        #expect(after.budgetMemos == [new: .text("新しい")])
    }
}
