import Testing

@testable import BudgetBridgeCore

/// すでにある案件の欄に、書類から読めた値を出すところ。書類はすべて架空のもの
@Suite struct CaseReadingTests {
    private static let invoice = "請求日 2026/12/01\nご請求金額 14,080円\n小計 12,800円"
    private static let receipt = "領収日 2026/12/22\n領収金額 14,300円"

    private func card(_ name: String) throws -> LocatedCase {
        let root = FolderNode.folder("科研費A_10万円", [.folder("20_発注済", [.folder(name)]), .folder("80_完了")])
        return try #require(Ledger.read(root: root).cards.first)
    }

    private func edit(_ name: String) throws -> CaseEdit { CaseEdit(card: try card(name)) }

    private func source(_ kind: DocumentKind?, _ text: String, title: String? = nil)
        -> DocumentProposal.Source
    {
        DocumentProposal.Source(
            kind: kind, facts: DocumentFacts(lines: text.split(separator: "\n").map(String.init)),
            title: title)
    }

    /// 書類を 1 つ、最後まで読む
    private func read(
        _ kind: DocumentKind?, _ text: String, title: String? = nil, from name: String = "a.pdf",
        in edit: inout CaseEdit
    ) {
        edit.startReading([name])
        edit.read(source(kind, text, title: title), from: name)
        edit.finishReading(name)
    }

    @Test("空の欄には入力の途中として入れ、値のある欄は変えずに並べる")
    func fillsOnlyBlank() throws {
        var edit = try edit("電球_12800円")
        read(.receipt, Self.receipt, title: "別の件名", in: &edit)
        #expect(edit.draft.date == "2026-12-22")
        #expect(edit.draft.amount == "12800円")
        #expect(edit.draft.title == "電球")
        #expect(edit.offers.amounts.map(\.text) == ["14300円"])
        #expect(edit.nameToSave == "2026-12-22_電球_12800円")
        #expect(edit.card.folderName == "電球_12800円")

        edit.choose(.amount(try #require(edit.offers.amount)))
        #expect(edit.nameToSave == "2026-12-22_電球_14300円")
    }

    @Test("件名が無いときだけ、件名の案を入れる")
    func title() throws {
        var edit = try edit("12800円")
        read(.receipt, Self.receipt, title: "電球", in: &edit)
        #expect(edit.draft.title == "電球")

        var titled = try self.edit("机_12800円")
        read(.receipt, Self.receipt, in: &titled)
        #expect(titled.documentToTitle == nil)
    }

    @Test("件名の案は、優先する書類から順に、使える案ができるまで頼む。待つ間は読み取り中とする")
    func documentToTitle() throws {
        var edit = try edit("12800円")
        #expect(edit.documentToTitle == nil)
        edit.startReading(["a.pdf", "b.pdf", "c.pdf"])
        edit.read(source(.invoice, Self.invoice), from: "a.pdf")
        edit.read(source(.receipt, Self.receipt), from: "b.pdf")
        for name in ["a.pdf", "b.pdf", "c.pdf"] { edit.finishReading(name) }
        #expect(!edit.readings.isReading)

        #expect(edit.documentToTitle == "b.pdf")
        edit.startSuggesting("b.pdf")
        #expect(edit.readings.isReading)
        edit.suggest("", for: "b.pdf")
        #expect(!edit.readings.isReading)
        #expect(edit.documentToTitle == "a.pdf")
        edit.startSuggesting("a.pdf")
        edit.suggest("机", for: "a.pdf")
        #expect(edit.draft.title == "机")
        #expect(edit.documentToTitle == nil)
    }

    @Test("件名の案を待つ間に書類が無くなるか、読み直したら、その案は使わない", arguments: [true, false])
    func suggestionTooLate(isForgotten: Bool) throws {
        var edit = try edit("12800円")
        read(.receipt, Self.receipt, in: &edit)
        let name = try #require(edit.documentToTitle)
        edit.startSuggesting(name)
        if isForgotten {
            edit.forgetReading(name)
        } else {
            edit.startReading([name], startingOver: true)
            edit.read(source(.receipt, Self.receipt), from: name)
            edit.finishReading(name)
        }
        #expect(!edit.readings.isReading)
        edit.suggest("机", for: name)
        #expect(edit.draft.title == "")
        #expect(edit.documentToTitle == (isForgotten ? nil : name))
    }

    @Test("今の値と合っていれば並べない。小計とだけ合うなら並べる")
    func offersOnlyDifferences() throws {
        var same = try edit("2026-12-01_電球_14080円")
        read(.invoice, Self.invoice, title: "照明", in: &same)
        #expect(same.offers.isEmpty)
        #expect(!same.isDirty)

        var subtotal = try edit("2026-12-01_電球_12800円")
        read(.invoice, Self.invoice, in: &subtotal)
        #expect(subtotal.offers.amounts.map(\.text) == ["14080円", "12800円"])
        #expect(subtotal.offers.dates.isEmpty)
    }

    @Test(
        "約の付いた金額は、書類の金額と同じ額でも食い違うとみなし、選べば約が外れる",
        arguments: [
            ("電球_約14080円", DocumentKind.invoice, true), ("電球_14080円", .quotation, false),
            ("電球_約14080円", .quotation, true), ("電球_14000円+80円", .invoice, false),
        ])
    func approximate(name: String, kind: DocumentKind, isOffered: Bool) throws {
        var edit = try edit(name)
        read(kind, "金額 14,080円", in: &edit)
        #expect(edit.offers.amounts.isEmpty == !isOffered)
        guard let offered = edit.offers.amounts.first else { return }
        edit.choose(.amount(offered))
        #expect(edit.nameToSave == "電球_14080円")
    }

    @Test("決めきれない日付は入れずに並べる。どれかと合っていれば並べない")
    func undecidedDate() throws {
        let text = "領収日 2026/12/22\n支払日 2026/12/20"
        var blank = try edit("電球_500円")
        read(.receipt, text, in: &blank)
        #expect(blank.draft.date.isEmpty)
        #expect(blank.offers.dates.count == 2)

        var known = try edit("2026-12-20_電球_500円")
        read(.receipt, text, in: &known)
        #expect(known.offers.dates.isEmpty)
    }

    @Test("名前にある金額を決めきれないときは、空の欄でも入れない")
    func undecidedAmount() throws {
        for name in ["電球_500円_800円", "電球_12800"] {
            var edit = try edit(name)
            read(.receipt, Self.receipt, in: &edit)
            #expect(edit.draft.amount.isEmpty, "\(name)")
            #expect(edit.offers.amounts.map(\.text) == ["14300円"], "\(name)")
        }
    }

    @Test("読んでいる間に人が触った欄は、後から読めた値で変えない")
    func touched() throws {
        var edit = try edit("電球")
        edit.startReading(["a.pdf", "b.pdf"])
        edit.read(source(.invoice, Self.invoice), from: "a.pdf")
        #expect(edit.draft.amount == "14080円")
        edit.draft.amount = "1円"
        edit.draft.date = ""
        edit.read(source(.receipt, Self.receipt), from: "b.pdf")
        #expect(edit.draft.amount == "1円")
        #expect(edit.draft.date.isEmpty)
        #expect(edit.readings.isReading)
        edit.finishReading("a.pdf")
        edit.finishReading("b.pdf")
        #expect(!edit.readings.isReading)
    }

    @Test("もう一度読むと、空の欄にだけまた入れる")
    func readAgain() throws {
        var edit = try edit("電球")
        read(.invoice, Self.invoice, in: &edit)
        edit.draft.amount = "1円"
        edit.draft.date = ""
        edit.startReading(["b.pdf"], startingOver: true)
        edit.read(source(.receipt, Self.receipt), from: "b.pdf")
        #expect(edit.draft.amount == "1円")
        #expect(edit.draft.date == "2026-12-22")
        #expect(edit.offers.amounts.map(\.text) == ["14300円"])
    }

    @Test("元に戻した後は、続きが読めても入れない。候補には出す")
    func discarded() throws {
        var edit = try edit("電球")
        edit.startReading(["a.pdf", "b.pdf"])
        edit.read(source(.invoice, Self.invoice), from: "a.pdf")
        edit.discardDraft()
        edit.read(source(.receipt, Self.receipt), from: "b.pdf")
        #expect(!edit.isDirty)
        #expect(edit.draft.amount.isEmpty)
        #expect(edit.offers.amounts.first?.text == "14300円")
    }

    @Test("保存の途中で読めた値は、終わるまで入れない")
    func readWhileSaving() throws {
        var saved = try edit("電球")
        saved.draft.title = "電球 白"
        saved.startSaving()
        saved.startReading(["a.pdf"])
        saved.read(source(.receipt, Self.receipt), from: "a.pdf")
        #expect(saved.draft.amount.isEmpty)
        var failed = saved

        saved.follow(try card("電球 白"))
        #expect(!saved.isRenamedElsewhere)
        #expect(saved.nameToSave == "2026-12-22_電球 白_14300円")
        failed.failSaving()
        #expect(failed.nameToSave == "2026-12-22_電球 白_14300円")
    }

    @Test("保存した後は、読んであった値を入れ直さない")
    func savedWithoutDate() throws {
        var edit = try edit("電球")
        read(.receipt, Self.receipt, in: &edit)
        edit.draft.date = ""
        edit.startSaving()
        edit.follow(try card("電球_14300円"))
        edit.follow(try card("電球_14300円"))
        #expect(!edit.isDirty)
        #expect(edit.offers.dates.count == 1)
        #expect(edit.offers.amounts.isEmpty)
    }

    @Test("ほかで改名されたときは、選ぶまで入れない")
    func renamedElsewhere() throws {
        var edit = try edit("電球")
        edit.draft.labels = "展示"
        edit.follow(try card("電球 白"))
        read(.receipt, Self.receipt, in: &edit)
        #expect(edit.draft.date.isEmpty)
        edit.keepDraft()
        #expect(edit.nameToSave == "2026-12-22_電球_14300円_#展示")
    }

    @Test("書類が無くなったら、そこから入れた値も消す。人が選んだ値は残す")
    func forget() throws {
        var edit = try edit("電球")
        read(.receipt, Self.receipt, in: &edit)
        edit.choose(.amount(try #require(edit.offers.amount)))
        edit.forgetReading("a.pdf")
        #expect(edit.draft.date.isEmpty)
        #expect(edit.draft.amount == "14300円")
        #expect(edit.offers.isEmpty)
        #expect(!edit.readings.isStarted)

        // 読んでいる間に無くなった書類の値は、遅れて届いても使わない
        edit.startReading(["b.pdf"])
        edit.forgetReading("b.pdf")
        edit.read(source(.receipt, Self.receipt), from: "b.pdf")
        #expect(edit.draft.date.isEmpty)
    }

    @Test("書類を読み終わった順によって、同じ種類の書類の優先が変わらない")
    func order() throws {
        for names in [["a.pdf", "b.pdf"], ["b.pdf", "a.pdf"]] {
            var edit = try edit("電球")
            edit.startReading(names)
            for name in names {
                edit.read(source(.receipt, name == "a.pdf" ? "合計 100円" : "合計 200円"), from: name)
            }
            #expect(edit.draft.amount == "100円")
        }
    }
}
