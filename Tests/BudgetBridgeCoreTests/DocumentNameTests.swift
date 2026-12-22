import Testing

@testable import BudgetBridgeCore

@Suite struct DocumentNameTests {
    @Test("重ならない名前は変えない")
    func untouched() {
        #expect(DocumentName.unique(["請求書.pdf", "領収書.pdf"]) == ["請求書.pdf", "領収書.pdf"])
        #expect(DocumentName.unique([]) == [])
    }

    @Test("重なる名前には、拡張子の前に番号を付ける")
    func repeated() {
        #expect(
            DocumentName.unique(["請求書.pdf", "請求書.pdf", "請求書.pdf"])
                == ["請求書.pdf", "請求書 2.pdf", "請求書 3.pdf"])
        #expect(DocumentName.unique(["控え", "控え"]) == ["控え", "控え 2"])
    }

    @Test("付けた番号が、ほかの書類の名前と重ならない")
    func numberTaken() {
        #expect(
            DocumentName.unique(["a.pdf", "a 2.pdf", "a.pdf"]) == ["a.pdf", "a 2.pdf", "a 3.pdf"])
        let names = DocumentName.unique(["a.pdf", "a.pdf", "a 2.pdf"])
        #expect(Set(names).count == 3)
    }

    @Test("大文字と小文字や、文字の表し方だけの違いも、重なるとみなす")
    func sameOnDisk() {
        #expect(DocumentName.unique(["A.pdf", "a.PDF"]) == ["A.pdf", "a 2.PDF"])
        #expect(
            DocumentName.unique(["\u{30AC}.pdf", "\u{30AB}\u{3099}.pdf"]).last?.hasSuffix(" 2.pdf") == true)
    }

    @Test("メモとして読まれる名前は使わない")
    func memo() {
        #expect(DocumentName.unique(["メモ.txt"]) == ["メモ 2.txt"])
    }
}
