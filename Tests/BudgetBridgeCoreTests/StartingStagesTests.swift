import Testing

@testable import BudgetBridgeCore

@Suite struct StartingStagesTests {
    private static func ledger(_ memo: BudgetMemo?) -> Ledger {
        var ledger = Ledger.read(
            root: .folder("研究費", [.folder("A_10万円", [.folder("20_発注済"), .folder("80_受取済")])]))
        ledger.rootMemo = memo
        return ledger
    }

    private static func folders(_ memo: String) -> [String] { ledger(.text(memo)).startingStages.folderNames }

    private static let standard = ["10_(未整理)", "20_(検討中)", "30_発注済", "40_完了"]

    @Test("メモに並べた段階を、番号の順に読み、新しい予算の初めの段階にする。すでにある予算の段階は変わらない")
    func reads() throws {
        let memo = "新しい予算の段階: 30_済、10_（相談中）, 20a_カード，20b_(請求書)\n"
        #expect(Self.folders(memo) == ["10_(相談中)", "20a_カード", "20b_(請求書)", "30_済"])
        let ledger = Self.ledger(.text(memo))
        var new = NewBudget(in: ledger, today: CalendarDate(year: 2026, month: 5, day: 1)!)
        new.name = "B"
        let plan = try new.plan(in: ledger, rootName: "研究費")
        #expect(plan.stages.map(\.name) == ["10_(相談中)", "20a_カード", "20b_(請求書)", "30_済"])
        #expect(ledger.budgets[0].stages.map(\.stage.name) == ["発注済", "受取済"])
    }

    @Test(
        "書いていないか、1 つでも段階として読めなければ、標準の段階にする",
        arguments: [
            "", "新しい予算の段階:", "新しい予算の段階: 10_発注済", "新しい予算の段階: 10_発注済、完了",
            "新しい予算の段階: 10_発注済、20_発注済", "新しい予算の段階: 10_(検討中、20_完了", "文\n\n新しい予算の段階: 10_甲、20_乙",
        ])
    func fallsBack(memo: String) { #expect(Self.folders(memo) == Self.standard) }

    @Test("読めていないメモでは標準の段階から作れるが、設定は変えられない")
    func unread() {
        for memo in [BudgetMemo.unread, .unsupported] {
            let ledger = Self.ledger(memo)
            #expect(ledger.startingStages == .standard)
            #expect(StageEdit(.common, in: ledger) == nil)
        }
    }

    @Test("変えた段階だけをメモに書き、読み直すと同じ段階になる。標準に戻すと、項目を消す")
    func writes() throws {
        let memo = "旅費の色: #9A71F5\r\n\r\n文\r\n"
        var edit = try #require(StartingStagesEdit(in: Self.ledger(.text(memo))))
        #expect(!edit.isChanged)
        #expect(try edit.newMemo(in: memo) == nil)
        edit.stages.insert(NewStage(name: " 見積中 ", deducts: false), at: 2)
        edit.stages.append(NewStage())
        #expect(edit.isChanged)
        #expect(try edit.newFolderNames()?.count == 5)
        let text = try #require(try edit.newMemo(in: memo))
        #expect(
            text == "旅費の色: #9A71F5\r\n新しい予算の段階: 10_(未整理)、20_(検討中)、30_(見積中)、40_発注済、50_完了\r\n\r\n文\r\n")

        var again = try #require(StartingStagesEdit(in: Self.ledger(.text(text))))
        #expect(again.stages.map(\.name) == ["未整理", "検討中", "見積中", "発注済", "完了"])
        again.stages.append(NewStage())
        #expect(again.isChanged)
        #expect(try again.newFolderNames() == nil)
        #expect(try again.newMemo(in: text) == nil)
        again.useStandard()
        #expect(again.isStandard && again.isChanged)
        #expect(try again.newMemo(in: text) == memo)
    }

    @Test("段階として読めない行は、触らずに残す")
    func keepsUnreadable() throws {
        let memo = "新しい予算の段階: 発注済、完了\n"
        var edit = try #require(StartingStagesEdit(in: Self.ledger(.text(memo))))
        edit.stages.removeFirst()
        #expect(try edit.newMemo(in: memo) == memo + "新しい予算の段階: 10_(検討中)、20_発注済、30_完了\n")
    }

    @Test(
        "並べて書くと読み直せない段階は断る",
        arguments: [
            (["甲、乙", "丙"], BudgetProblem.separatorInStageName("甲、乙")),
            (["甲,乙", "丙"], .separatorInStageName("甲,乙")),
            (["甲"], .tooFewStages), (["甲", "甲"], .repeatedStage("甲")),
            (["(甲)", "乙"], .markedStageName("(甲)")),
            (["甲:乙", "丙"], .unusableCharacter),
        ])
    func refuses(names: [String], problem: BudgetProblem) throws {
        var edit = try #require(StartingStagesEdit(in: Self.ledger(nil)))
        edit.stages = names.map { NewStage(name: $0) }
        #expect(throws: problem) { try edit.newMemo(in: nil) }
    }

    @Test("初めの段階に足したものは、どの予算でも使っていなくても候補に出る")
    func candidates() {
        let ledger = Self.ledger(.text("新しい予算の段階: 10_(検討中)、20_(見積中)、30_発注済"))
        #expect(
            StageCandidates(in: ledger).all.map(\.name) == ["未整理", "検討中", "見積中", "発注済", "受取済", "完了"])
    }
}
