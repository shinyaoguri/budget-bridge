import Testing

@testable import BudgetBridgeCore

@Suite struct CaseSearchTests {
    /// まとまりの中の「科研費A」と、まとまりの無い「寄附金」
    private func ledger(_ cases: [String], other: [String] = []) -> Ledger {
        Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "2026年度",
                        [
                            .folder(
                                "科研費A_10万円",
                                [
                                    .folder("20_発注済", cases.map { .folder($0) }), .folder("80_完了"),
                                ])
                        ]),
                    .folder(
                        "寄附金_5万円",
                        [
                            .folder("10_(見積中)", other.map { .folder($0) }),
                            .folder("80_完了"),
                        ]),
                ]))
    }

    private func path(_ name: String) -> FolderPath {
        FolderPath(["2026年度", "科研費A_10万円", "20_発注済", name])
    }

    private func titles(_ text: String, in index: CaseSearchIndex) throws -> [String] {
        index.results(for: try #require(CaseQuery(text))).map(\.name.title)
    }

    private func titles(_ text: String, _ cases: String..., other: [String] = []) throws -> [String] {
        try titles(text, in: CaseSearchIndex(ledger(cases, other: other)))
    }

    @Test("空白だけなら、探さない", arguments: ["", " ", "　 "])
    func blank(text: String) {
        #expect(CaseQuery(text) == nil)
    }

    @Test("語をすべて含む案件だけを出す。語ごとに、別の項目に当たってよい")
    func allTerms() throws {
        let cases = ["フィラメント 白_#展示", "フィラメント 黒", "電球_#展示"]
        let index = CaseSearchIndex(ledger(cases, other: ["フィラメント 青"]))
        #expect(Set(try titles("フィラメント", in: index)) == ["フィラメント 白", "フィラメント 黒", "フィラメント 青"])
        #expect(try titles("科研費　フィラメント #展示", in: index) == ["フィラメント 白"])
        #expect(Set(try titles("2026年度 発注済", in: index)) == ["フィラメント 白", "フィラメント 黒", "電球"])
        #expect(try titles("見積中", in: index) == ["フィラメント 青"])
        #expect(try titles("フィラメント 電球", in: index).isEmpty)
    }

    @Test(
        "全角と半角、大文字と小文字、ひらがなとカタカナを区別しない",
        arguments: ["acme", "ＡＣＭＥ", "ばすけっと", "ﾊﾞｽｹｯﾄ", "バスケット"])
    func folded(text: String) throws {
        #expect(try titles(text, "Acme バスケット", "工具") == ["Acme バスケット"])
    }

    @Test("濁点の違う字は、別の字とみなす")
    func voiced() throws {
        #expect(try titles("ハス", "バス").isEmpty)
    }

    @Test("金額は、数がすべて同じときだけ当てる", arguments: ["12800", "12,800円", "¥12800", "１２８００", "1.28万"])
    func amount(text: String) throws {
        #expect(try titles(text, "電球_12800円", "工具_128000円", "机_2800円") == ["電球"])
    }

    @Test("金額の一部の数や、金額の無い案件には当てない")
    func partOfAmount() throws {
        #expect(try titles("120", "電球_12000円", "工具_1200円", "机").isEmpty)
    }

    @Test("足し算の金額は、合計でも内訳でも探せる", arguments: ["15500", "500", "15000円"])
    func sum(text: String) throws {
        #expect(try titles(text, "電球_15000円+500円") == ["電球"])
    }

    @Test("外貨は、通貨まで同じときだけ当てる")
    func foreign() throws {
        #expect(try titles("$120", "電球_$120", "工具_120EUR", "机_120円") == ["電球"])
    }

    @Test("日付は、月まででも、年を省いても探せる", arguments: ["2026-12", "2026/12/5", "12/5", "2026-12-05"])
    func date(text: String) throws {
        #expect(try titles(text, "2026-12-05_電球", "2026-01-05_工具", "机") == ["電球"])
    }

    @Test("区切りの無い数は、日付に当てない")
    func numberInDate() throws {
        #expect(try titles("12", "2026-12-05_電球", "12 号の箱") == ["12 号の箱"])
    }

    @Test("名前を決めきれない案件は、フォルダ名のままでも探せる")
    func unclear() throws {
        let index = CaseSearchIndex(ledger(["@アクメ_電球_500円"]))
        #expect(index.results(for: try #require(CaseQuery("@アクメ"))).count == 1)
    }

    @Test("日付の新しい順に並べ、日付の無いものは後ろに置く")
    func order() throws {
        let found = try titles("箱", "箱 乙", "2025-12-05_箱 古", "箱 甲", other: ["2026-12-05_箱 新"])
        #expect(found.prefix(2) == ["箱 新", "箱 古"])
        #expect(Set(found.suffix(2)) == ["箱 甲", "箱 乙"])
    }

    @Test("メモの行でも探し、当たった行を添える。名前で当たった語には添えない")
    func memo() throws {
        var index = CaseSearchIndex(ledger(["電球", "工具"]))
        index.setMemo("購入先: Acme\r\n請求書番号: INV-0001\n\n宛名を確認中", of: path("電球"))
        let found = try index.results(for: #require(CaseQuery("inv-0001 電球")))
        #expect(found.map(\.name.title) == ["電球"])
        #expect(found.map(\.memoLines) == [["請求書番号: INV-0001"]])
        #expect(try index.results(for: #require(CaseQuery("電球"))).map(\.memoLines) == [[]])
        #expect(try index.results(for: #require(CaseQuery("acme 購入先"))).map(\.memoLines) == [["購入先: Acme"]])
        // 書き換えられたら、前の中身では当たらない
        index.setMemo("", of: path("電球"))
        #expect(try titles("acme", in: index).isEmpty)
    }

    @Test("読めなかったメモを数える。前に読めていれば、その中身で探し続ける")
    func unreadMemo() throws {
        var index = CaseSearchIndex(ledger(["電球", "工具"]))
        #expect(index.unreadMemos.isEmpty)
        index.setMemo("購入先: Acme", of: path("電球"))
        index.failToReadMemo(of: path("電球"))
        index.failToReadMemo(of: path("工具"))
        #expect(index.unreadMemos == [path("工具")])
        #expect(try titles("acme", in: index) == ["電球"])
        index.setMemo("", of: path("工具"))
        #expect(index.unreadMemos.isEmpty)
    }

    @Test("改名された案件のメモは引き継ぎ、無くなった案件のものは捨てる")
    func renamed() throws {
        var index = CaseSearchIndex(ledger(["電球", "工具", "机"]))
        index.setMemo("購入先: Acme", of: path("電球"))
        index.failToReadMemo(of: path("工具"))
        index.failToReadMemo(of: path("机"))
        index.follow(
            ledger(["LED 電球", "工具 2"]),
            renames: [
                FolderRename(from: path("電球"), to: path("LED 電球")),
                FolderRename(from: path("工具"), to: path("工具 2")),
            ])
        #expect(try titles("acme", in: index) == ["LED 電球"])
        #expect(index.unreadMemos == [path("工具 2")])
    }
}
