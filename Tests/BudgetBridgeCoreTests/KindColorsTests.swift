import Testing

@testable import BudgetBridgeCore

@Suite struct KindColorsTests {
    private static let (blue, purple) = (
        BudgetColor(red: 44, green: 142, blue: 254), BudgetColor(red: 154, green: 113, blue: 245)
    )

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
    func writes() {
        let old = "旅費の色：#000000\r\n色: #FFFFFF\r\n設備の色: #000000\r\n\r\n文 \r\n"
        let new = KindColors.newMemo(
            [
                .init(kind: "旅費", color: Self.blue), .init(kind: "設備", color: nil),
                .init(kind: "謝金", color: Self.purple),
            ], in: old)
        #expect(new == "旅費の色：#2C8EFE\r\n色: #FFFFFF\r\n謝金の色: #9A71F5\r\n\r\n文 \r\n")
        // ファイルが無くても書ける。同じ色なら書かない
        let one = [KindColors.Change(kind: "旅費", color: Self.blue)]
        #expect(KindColors.newMemo(one, in: nil) == "旅費の色: #2C8EFE\n")
        #expect(KindColors.newMemo(one, in: new) == nil)
        #expect(KindColors.newMemo([], in: old) == nil)
    }

    @Test("項目の名前として書けないときは、ほかの行を壊さない")
    func refusesUnwritable() {
        #expect(BudgetColor.newMemo(Self.blue, in: "終了: 2027-01-31\n", as: "A:Bの色") == nil)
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
