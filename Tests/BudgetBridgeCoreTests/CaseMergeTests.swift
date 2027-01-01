import Testing

@testable import BudgetBridgeCore

@Suite struct CaseMergeTests {
    private func ledger(_ cases: [String], other: [String] = []) -> Ledger {
        Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("寄附金_5万円", [.folder("10_発注済", other.map { .folder($0) }), .folder("80_完了")]),
                    .folder("科研費A_10万円", [.folder("10_発注済", cases.map { .folder($0) }), .folder("80_完了")]),
                ]))
    }

    private func card(_ name: String, in ledger: Ledger) throws -> LocatedCase {
        try #require(ledger.cards.first { $0.folderName == name })
    }

    @Test("まとめる先には、自分を除いて、同じ予算の取引を先に、新しい順に出す")
    func candidates() throws {
        let ledger = ledger(
            ["領収書", "2026-04-01_電球", "2026-05-01_机"], other: ["2026-06-01_電球"])
        var merge = CaseMerge(try card("領収書", in: ledger), in: ledger)
        #expect(
            merge.candidates.map(\.card.folderName) == ["2026-05-01_机", "2026-04-01_電球", "2026-06-01_電球"])
        merge.query = "電球"
        #expect(merge.candidates.map(\.card.folderName) == ["2026-04-01_電球", "2026-06-01_電球"])
    }

    @Test("選ぶまでと、自分を選んだときは、まとめられない")
    func destination() throws {
        let ledger = ledger(["領収書", "電球"])
        let source = try card("領収書", in: ledger)
        var merge = CaseMerge(source, in: ledger)
        #expect(throws: CaseMergeProblem.noTarget) { try merge.destination() }
        merge.target = source.id
        #expect(throws: CaseMergeProblem.noTarget) { try merge.destination() }
        merge.target = try card("電球", in: ledger).id
        // 選んだ後に打ち変えても、選んだまま
        merge.query = "机"
        #expect(try merge.destination().folderName == "電球")
    }

    @Test("選んでいる間に取引が無くなれば、まとめられない")
    func follow() throws {
        let before = ledger(["領収書", "電球"])
        var merge = CaseMerge(try card("領収書", in: before), in: before)
        merge.target = try card("電球", in: before).id
        merge.follow(ledger(["領収書", "机"]))
        #expect(throws: CaseMergeProblem.noTarget) { try merge.destination() }
        merge.follow(ledger(["机"]))
        #expect(throws: CaseMergeProblem.sourceMissing) { try merge.destination() }
    }

    @Test("名前に書いてある値の違いが分かる。ラベルの順番の違いは数えない")
    func differences() {
        let name = CaseName.read("2026-04-01_電球_500円_#展示 #急ぎ").name
        #expect(name.fieldsDiffering(from: CaseName.read("2026-04-01_机_500円_#急ぎ #展示").name).isEmpty)
        #expect(
            name.fieldsDiffering(from: CaseName.read("2026-04-02_電球_$5_#展示").name) == [
                .date, .foreignAmount, .amount, .labels,
            ])
    }
}

@Suite struct MemoAppendingTests {
    private func merged(_ target: String, _ source: String) -> String {
        Memo(text: target).appending(Memo(text: source)).text
    }

    @Test("項目と文章のどちらも残し、まとめる先にあったものを先に置く")
    func both() {
        #expect(
            merged("購入先: Acme\n\n納品待ち\n", "受信日: 2026-12-22\n差出人: a@example.com\n\nメールの本文\n")
                == "購入先: Acme\n受信日: 2026-12-22\n差出人: a@example.com\n\n納品待ち\n\nメールの本文\n")
    }

    @Test("同じ項目は 1 つにし、値が違えば両方の行を残す")
    func sameItems() {
        #expect(merged("購入先: Acme\n担当: 甲\n", "購入先: Acme\n担当: 乙\n") == "購入先: Acme\n担当: 甲\n担当: 乙\n")
    }

    @Test("まとめる先の値が空なら、そこへ入れる。空の値で、ある値を増やさない")
    func emptyValues() {
        #expect(merged("購入先: \n担当: 甲\n", "購入先: Acme\n担当: \n") == "購入先: Acme\n担当: 甲\n")
    }

    @Test("請求書番号は、読まれる最初の行に並べる")
    func invoiceNumbers() {
        #expect(merged("請求書番号: 0001\n", "請求書番号: 0002 0001\n") == "請求書番号: 0001、0002\n")
    }

    @Test("片方が空なら、もう片方と同じになる", arguments: ["", "\n"])
    func blank(text: String) {
        let memo = "購入先: Acme\n\n納品待ち"
        #expect(merged(memo, text) == memo)
        #expect(merged("", memo) == memo)
    }

    @Test("文章だけのメモどうしも、間を空けて両方残す。同じ文章は 1 つにする")
    func bodies() {
        #expect(merged("納品待ち", "返品した") == "納品待ち\n\n返品した")
        #expect(merged("納品待ち\n\n", "返品した") == "納品待ち\n\n返品した")
        #expect(merged("納品待ち\n", "納品待ち") == "納品待ち\n")
        #expect(merged("納品待ち", "購入先: Acme") == "購入先: Acme\n\n納品待ち")
    }

    @Test("行の一部だけが同じ文章は、同じとみなさずに残す。続いた行がすべて同じなら 1 つにする")
    func partOfLine() {
        #expect(merged("支払いは未済", "済") == "支払いは未済\n\n済")
        #expect(merged("甲\n納品待ち\r\n返品した\n乙", "納品待ち\n返品した") == "甲\n納品待ち\r\n返品した\n乙")
        #expect(merged("納品待ち\n甲\n返品した", "納品待ち\n返品した") == "納品待ち\n甲\n返品した\n\n納品待ち\n返品した")
    }

    @Test("項目として読めない行も残す")
    func looseLines() {
        #expect(
            merged("担当: 甲\n", "購入先: Acme\nhttps://example.com/1\n\n返品した")
                == "担当: 甲\n購入先: Acme\n\nhttps://example.com/1\n返品した")
    }

    @Test("改行の種類は、まとめる先に合わせる")
    func newlines() {
        #expect(merged("担当: 甲\r\n\r\n納品待ち", "購入先: Acme") == "担当: 甲\r\n購入先: Acme\r\n\r\n納品待ち")
    }
}
