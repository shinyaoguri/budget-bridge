import Testing

@testable import BudgetBridgeCore

@Suite struct KindColorsTests {
    private static let (blue, purple) = (
        BudgetColor(red: 44, green: 142, blue: 254), BudgetColor(red: 154, green: 113, blue: 245)
    )

    private static func edit(_ memo: String = "", kinds: ExpenseKinds = .standard) throws -> KindColorEdit {
        try #require(KindColorEdit(kinds, colors: KindColors(memo: .text(memo))))
    }

    @Test("種別ごとの項目から読む。色として読めないものと、文章の中は読まない")
    func reads() {
        let colors = KindColors(
            memo: .text(
                "旅費の色: #2C8EFE\r\n設備の色：＃9a71f5\r\n旅費の色: #000000\r\n謝金の色: 青\r\n色: #000000\r\n\r\n消耗品の色: #000000"
            ))
        #expect(colors["旅費"] == Self.blue)
        #expect(colors["設備"] == Self.purple)
        #expect(colors["謝金"] == nil)
        #expect(colors["消耗品"] == nil)
        #expect(colors[""] == nil)
    }

    @Test("メモが無いか、読めていなければ、何も選んでいない")
    func withoutMemo() {
        for memo in [nil, .unread, .unsupported] as [BudgetMemo?] {
            #expect(KindColors(memo: memo) == KindColors())
        }
        var ledger = Ledger()
        ledger.rootMemo = .text("旅費の色: #2C8EFE")
        #expect(ledger.kindColors["旅費"] == Self.blue)
    }

    @Test("変えた種別の行だけを書き、ほかは書かれたまま残す")
    func writes() throws {
        let old = "旅費の色：#000000\r\n色: #FFFFFF\r\n設備の色: #000000\r\n\r\n文 \r\n"
        var edit = try Self.edit(old)
        edit.selected = "旅費"
        edit.input.choose(Self.blue)
        edit.selected = "設備"
        edit.input.choose(nil)
        edit.selected = "謝金"
        edit.input.choose(Self.purple)
        let new = KindColors.newMemo(try edit.changes(), in: old)
        #expect(new == "旅費の色：#2C8EFE\r\n色: #FFFFFF\r\n謝金の色: #9A71F5\r\n\r\n文 \r\n")
        // ファイルが無くても書ける。同じ色なら書かない
        let one = [KindColorEdit.Change(kind: "旅費", color: Self.blue)]
        #expect(KindColors.newMemo(one, in: nil) == "旅費の色: #2C8EFE\n")
        #expect(KindColors.newMemo(one, in: new) == nil)
        #expect(KindColors.newMemo([], in: old) == nil)
    }

    @Test("開いた後にほかの Mac で変えられた、触っていない種別の色を戻さない")
    func keepsOthers() throws {
        var edit = try Self.edit("設備の色: #000000\n")
        edit.selected = "旅費"
        edit.input.choose(Self.blue)
        let new = KindColors.newMemo(try edit.changes(), in: "設備の色: #9A71F5\n")
        #expect(new == "設備の色: #9A71F5\n旅費の色: #2C8EFE\n")
    }

    @Test("決まっていない種別があれば、選んでいなくても理由を出す。見え方は前の色のままにする")
    func refuses() throws {
        var edit = try Self.edit("旅費の色: #2C8EFE\n")
        #expect(edit.selected == "消耗品")
        #expect(try edit.changes().isEmpty)
        edit.selected = "旅費"
        edit.input[.green] = "256"
        edit.selected = "設備"
        #expect(throws: KindColorEdit.Problem(kind: "旅費", input: .outOfRange(.green))) {
            try edit.changes()
        }
        #expect(edit.color(of: "旅費") == Self.blue)
        #expect(edit.color(of: "設備") == nil)
    }

    @Test("予算の一覧にある種別だけを、一覧の順に並べる")
    func listsKinds() throws {
        let kinds = try #require(ExpenseKinds(memo: .text("支出の種別: 図書、人件費・謝金")))
        let edit = try Self.edit(kinds: kinds)
        #expect(edit.kinds == ["図書", "人件費・謝金"])
        #expect(edit.position(of: "人件費・謝金") == 1)
    }

    @Test("項目の名前として書けない種別は、ほかの行を壊さないように並べない")
    func skipsUnwritable() throws {
        #expect(!KindColors.canWrite("A:B"))
        #expect(BudgetColor.newMemo(Self.blue, in: "終了: 2027-01-31\n", as: "A:Bの色") == nil)
        if let kinds = ExpenseKinds(memo: .text("支出の種別: A:B、旅費")) {
            #expect(try Self.edit(kinds: kinds).kinds == ["旅費"])
        }
    }

    @Test("ルートのメモを読めなくなったら、前に読めた中身で補う")
    func keepsUnread() {
        var before = Ledger()
        before.rootMemo = .text("旅費の色: #2C8EFE")
        var after = Ledger()
        after.rootMemo = .unread
        after.keepMemos(from: before, renames: [])
        #expect(after.kindColors["旅費"] == Self.blue)
        after.rootMemo = nil
        after.keepMemos(from: before, renames: [])
        #expect(after.rootMemo == nil)
    }
}
