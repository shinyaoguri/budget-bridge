import Testing

@testable import BudgetBridgeCore

/// 書類はすべて架空のもの
@Suite struct DocumentProposalTests {
    private static let invoice = "請求日 2026/12/01\nご請求金額 14,080円\n小計 12,800円"
    private static let receipt = "領収日 2026/12/22\n領収金額 14,300円"
    private static let quotation = "見積日 2026/11/20\n見積金額 15,000円"

    private func source(_ kind: DocumentKind?, _ text: String, title: String? = nil)
        -> DocumentProposal.Source
    {
        DocumentProposal.Source(
            kind: kind, facts: DocumentFacts(lines: text.split(separator: "\n").map(String.init)),
            title: title)
    }

    // MARK: 案をまとめる

    @Test("いちばん確からしい金額を選び、ほかを候補に並べる")
    func amount() {
        let proposal = DocumentProposal([source(.invoice, Self.invoice)])
        #expect(proposal.amount?.text == "14080円")
        #expect(proposal.amounts.map(\.text) == ["14080円", "12800円"])
        #expect(proposal.date?.text == "2026-12-01")
    }

    @Test("見積書の金額にだけ、約を付ける")
    func approximate() {
        #expect(DocumentProposal([source(.quotation, Self.quotation)]).amount?.text == "約15000円")
        #expect(DocumentProposal([source(nil, Self.quotation)]).amount?.text == "15000円")
    }

    @Test("領収書・請求書・納品書・見積書の順に優先し、候補もその順に並べる")
    func priority() {
        let proposal = DocumentProposal([
            source(.quotation, Self.quotation, title: "見積の件名"), source(.invoice, Self.invoice),
            source(.receipt, Self.receipt, title: "領収の件名"),
        ])
        #expect(proposal.amount?.text == "14300円")
        #expect(proposal.date?.text == "2026-12-22")
        #expect(proposal.title == "領収の件名")
        #expect(proposal.amounts.map(\.text) == ["14300円", "14080円", "12800円", "約15000円"])
        #expect(proposal.dates.map(\.date.text) == ["2026-12-22", "2026-12-01", "2026-11-20"])
        #expect(
            DocumentProposal.inPriority([nil, .quotation, .deliveryNote, .invoice, .receipt]) { $0 }
                == [.receipt, .invoice, .deliveryNote, .quotation, nil])
    }

    @Test("領収書の日付を決めきれなければ、請求書の日付で埋めずに空にする")
    func undecidedDate() {
        let receipt = source(.receipt, "領収日 2026/12/22\n支払日 2026/12/20")
        let proposal = DocumentProposal([source(.invoice, Self.invoice), receipt])
        #expect(proposal.date == nil)
        #expect(proposal.dates.map(\.label) == ["領収日", "支払日", "請求日"])
    }

    @Test("日付の無い書類は飛ばして、次の書類の日付を使う")
    func missingDate() {
        let proposal = DocumentProposal([source(.receipt, "領収金額 500円"), source(.invoice, Self.invoice)])
        #expect(proposal.amount?.text == "500円")
        #expect(proposal.date?.text == "2026-12-01")
    }

    @Test("円が見つからない書類だけ、外貨を入れる")
    func foreign() {
        let foreign = DocumentProposal([
            source(.receipt, "Amount paid $120.00"), source(.invoice, Self.invoice),
        ])
        #expect(foreign.amount == nil)
        #expect(foreign.foreignAmount?.text == "$120")
        #expect(foreign.amounts.first?.text == "14080円")

        let both = DocumentProposal([source(.receipt, "Amount paid $120.00 (¥18,000)")])
        #expect(both.amount?.text == "18000円")
        #expect(both.foreignAmount == nil)
        #expect(both.foreignAmounts.map(\.text) == ["$120"])
    }

    @Test("同じ値は 1 つにし、候補は 5 つまでにする")
    func limit() {
        let many = (1...9).map { "\($0)00円" }.joined(separator: "\n")
        #expect(DocumentProposal([source(nil, many)]).amounts.count == 5)
        #expect(DocumentProposal([source(nil, "合計 500円"), source(nil, "合計 500円")]).amounts.count == 1)
        #expect(DocumentProposal([source(nil, "ただの手紙です")]).isEmpty)
        #expect(DocumentProposal().isEmpty)
    }

    @Test(
        "件名の案を、名前に使える形に直す。直せなければ使わない",
        arguments: [
            ("Acme_PLA: 白 1kg", "Acme PLA 白 1kg"), ("机\n2 台", "机 2 台"), ("", nil), ("_ :", nil),
            (".隠れる", nil),
            ("机 500円", nil), ("2026-12-22", nil),
        ] as [(String, String?)])
    func title(suggested: String, usable: String?) {
        #expect(DocumentProposal.usable(suggested) == usable)
    }

    @Test("使えない件名の案は飛ばして、次の書類の案を使う")
    func unusableTitle() {
        let proposal = DocumentProposal([
            source(.receipt, Self.receipt, title: "500円"), source(.invoice, Self.invoice, title: "机"),
        ])
        #expect(proposal.title == "机")
    }

    // MARK: 入力欄に入れる

    private var new: NewCase { NewCase(in: Ledger()) }

    @Test("読めたものを欄に入れ、後から優先の高い書類が読めたら入れ直す")
    func fill() {
        var new = new
        new.fill(with: DocumentProposal([source(.quotation, Self.quotation, title: "机")]))
        #expect(new.draft.title == "机")
        #expect(new.draft.date == "2026-11-20")
        #expect(new.draft.amount == "15000円")
        #expect(new.draft.isApproximate)

        new.fill(
            with: DocumentProposal([
                source(.quotation, Self.quotation, title: "机"), source(.receipt, "Amount paid $120.00"),
            ]))
        #expect(new.draft.amount.isEmpty)
        #expect(!new.draft.isApproximate)
        #expect(new.draft.foreignAmount == "$120")
    }

    @Test("人が触った欄だけを残し、ほかの欄は入れる")
    func touched() {
        var new = new
        new.draft.title = "手で打った件名"
        new.fill(with: DocumentProposal([source(.invoice, Self.invoice, title: "机")]))
        #expect(new.draft.title == "手で打った件名")
        #expect(new.draft.amount == "14080円")

        // 約だけを付けても、金額に触ったことになる
        new.draft.isApproximate = true
        new.draft.date = ""
        new.fill(with: DocumentProposal([source(.receipt, Self.receipt, title: "机")]))
        #expect(new.draft.amount == "14080円")
        #expect(new.draft.isApproximate)
        #expect(new.draft.date.isEmpty)
    }

    @Test("打った後に元へ戻しても、触ったことは忘れない")
    func revertedInput() {
        var new = new
        new.fill(with: DocumentProposal([source(.invoice, Self.invoice)]))
        new.draft.amount = "1円"
        new.draft.amount = "14080円"
        new.fill(with: DocumentProposal([source(.receipt, Self.receipt)]))
        #expect(new.draft.amount == "14080円")
        #expect(new.draft.date == "2026-12-22")
    }

    @Test("候補から選んだものは、今の値と同じでも、後から読めた値で変えない")
    func chosen() throws {
        var new = new
        let invoice = DocumentProposal([source(.invoice, Self.invoice)])
        new.fill(with: invoice)
        new.choose(.amount(try #require(invoice.amount)))
        new.choose(.date(try #require(invoice.date)))
        new.fill(with: DocumentProposal([source(.receipt, Self.receipt)]))
        #expect(new.draft.amount == "14080円")
        #expect(new.draft.date == "2026-12-01")

        new.choose(.foreignAmount(try #require(ForeignAmount(text: "$120"))))
        new.choose(.amount(try #require(Amount(text: "約500円"))))
        new.fill(with: DocumentProposal())
        #expect(new.draft.foreignAmount == "$120")
        #expect(new.draft.amount == "500円")
        #expect(new.draft.isApproximate)
    }

    @Test("外貨も、入っている値と同じものを選べば、後から読めた値で変えない")
    func chosenForeign() throws {
        var new = new
        let invoice = DocumentProposal([source(.invoice, "Amount due $120.00")])
        new.fill(with: invoice)
        #expect(new.draft.foreignAmount == "$120")
        new.choose(.foreignAmount(try #require(invoice.foreignAmount)))
        new.fill(with: DocumentProposal([source(.receipt, "Amount paid $130.00")]))
        #expect(new.draft.foreignAmount == "$120")
    }
}
