import Foundation
import Testing

@testable import BudgetBridgeCore

/// 書類から請求書番号を見つけ、メモの入力に入れるところ。書類はすべて架空のもの
@Suite struct InvoiceNumberTests {
    private func facts(_ text: String) -> DocumentFacts {
        DocumentFacts(lines: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    private func proposal(_ texts: String...) -> DocumentProposal {
        DocumentProposal(
            texts.map(facts).map { DocumentProposal.Source(kind: $0.kind, facts: $0) })
    }

    // MARK: 書類から見つける

    @Test(
        "番号の書き方の違いを読む",
        arguments: [
            ("請求書番号：INV-0001", "INV-0001"), ("請求番号 0001 請求日 2026/12/22", "0001"),
            ("請　求　書　Ｎｏ．０００１", "0001"), ("請求書№ 2026-0001", "2026-0001"),
            ("請求書番号 第0001号", "0001"), ("Invoice number 0000–0001", "0000-0001"),
            ("INVOICE NO. A/0001.", "A/0001"), ("Invoice # 0001", "0001"),
            ("請求書番号 (Invoice No.): 0001", "0001"), ("ご請求番号\n0001", "0001"),
            ("請求書番号 20261222", "20261222"),
        ])
    func forms(text: String, number: String) {
        #expect(facts(text).labeledInvoiceNumbers == [number])
    }

    @Test(
        "登録番号・日付・電話番号・金額・ほかの言葉は、番号とみなさない",
        arguments: [
            "登録番号 T0000000000000", "インボイス番号 T0000000000000", "請求書番号 T0-0000-0000-0000",
            "請求書番号 2026/12/22", "請求書番号 2026年12月22日", "請求書番号 03-0000-0000", "請求書番号 1,280",
            "請求書番号 未定", "請求書番号", "Invoice notes 0001", "注文番号 0001",
            // 番号が空欄で、下に明細が続く
            "請求書番号\n1 Acme フィラメント 500円",
        ])
    func notNumber(text: String) {
        #expect(facts(text).labeledInvoiceNumbers.isEmpty)
        #expect(proposal(text).invoiceNumber == nil)
    }

    @Test("ただの No. は、請求書の行の始めにあるときだけ、候補に出す")
    func unlabeled() {
        let invoice = proposal("請求書\nNo. 0001\n品名 No. 0002")
        #expect(invoice.invoiceNumber == nil)
        #expect(invoice.invoiceNumbers == ["0001"])
        #expect(!invoice.isEmpty)
        #expect(proposal("納品書\nNo. 0001").isEmpty)
    }

    @Test("書類の全体で 1 つに決まるときだけ入れる。言葉の付いたものを先に並べる")
    func decisive() {
        #expect(proposal("請求書番号 0001", "Invoice number 0001").invoiceNumber == "0001")
        #expect(proposal("請求書\nNo. 0009\n請求書番号 0001").invoiceNumbers == ["0001", "0009"])
        #expect(proposal("請求書\nNo. 0009\n請求書番号 0001").invoiceNumber == "0001")
        let two = proposal("請求書番号 0001", "請求書番号 0002")
        #expect(two.invoiceNumber == nil)
        #expect(two.invoiceNumbers == ["0001", "0002"])
    }

    // MARK: 新しい案件

    @Test("新しい案件では、触るまでは読めた番号に合わせ、触った後は変えない")
    func newCase() {
        var new = NewCase(in: Ledger())
        new.fill(with: proposal("請求書番号 0001"))
        #expect(new.invoiceNumber == "0001")
        new.fill(with: proposal("請求書番号 0001", "請求書番号 0002"))
        #expect(new.invoiceNumber.isEmpty)
        new.choose(.invoiceNumber("0002"))
        new.fill(with: proposal("請求書番号 0001"))
        #expect(new.invoiceNumber == "0002")
        #expect(new.following().invoiceNumber.isEmpty)
    }

    // MARK: すでにある案件

    private func edit(memo: String?) throws -> CaseEdit {
        var edit = try unread()
        edit.memo.follow(memo.map(MemoFile.text) ?? .missing)
        return edit
    }

    private func unread() throws -> CaseEdit {
        let root = FolderNode.folder(
            "科研費A_10万円", [.folder("20_発注済", [.folder("電球_500円")]), .folder("80_完了")])
        return CaseEdit(card: try #require(Ledger.read(root: root).cards.first))
    }

    private func read(_ text: String, from name: String = "a.pdf", in edit: inout CaseEdit) {
        edit.startReading([name])
        edit.read(DocumentProposal.Source(kind: nil, facts: facts(text)), from: name)
        edit.finishReading(name)
    }

    @Test(
        "番号が空なら、ほかの行を変えずに入れる",
        arguments: [
            (nil, "請求書番号: 0001\n"), ("種別: 消耗品", "種別: 消耗品\n請求書番号: 0001\n"),
            ("請求書番号：\r\n種別: 消耗品\r\n", "請求書番号：0001\r\n種別: 消耗品\r\n"),
            ("文章だけ", "請求書番号: 0001\n\n文章だけ"),
        ] as [(String?, String)])
    func fills(memo: String?, filled: String) throws {
        var edit = try edit(memo: memo)
        read("請求書番号 0001", in: &edit)
        #expect(edit.memo.edit?.draft.text == filled)
        #expect(edit.hasUnsavedInput)
        #expect(!edit.isDirty)

        // 書類が無くなれば、足した行ごと元に戻る
        edit.forgetReading("a.pdf")
        #expect(edit.memo.edit?.draft.text == memo ?? "")
        #expect(!edit.hasUnsavedInput)
    }

    @Test("メモが書類より後に読めても入る")
    func memoAfterDocument() throws {
        var edit = try unread()
        read("請求書番号 0001", in: &edit)
        #expect(!edit.hasUnsavedInput)
        edit.memo.follow(.missing)
        #expect(edit.memo.edit?.draft.invoiceNumber == "0001")
    }

    @Test("すでにある番号は変えずに並べる。同じ番号が書いてあれば並べない")
    func keepsExisting() throws {
        var other = try edit(memo: "請求書番号: 0009\n")
        read("請求書番号 0001", in: &other)
        #expect(!other.hasUnsavedInput)
        #expect(other.offers.invoiceNumbers == ["0001"])
        other.choose(.invoiceNumber("0001"))
        #expect(other.memo.edit?.draft.text == "請求書番号: 0001\n")

        for written in ["0001", "０００１", "0009、0001"] {
            var same = try edit(memo: "請求書番号: \(written)\n")
            read("請求書番号 0001", in: &same)
            #expect(same.offers.invoiceNumbers.isEmpty, "\(written)")
        }
    }

    @Test("人が触った後と、元に戻した後は、続きが読めても入れない。もう一度読めば入れる")
    func touched() throws {
        var typed = try edit(memo: nil)
        typed.startReading(["a.pdf"])
        typed.memo.edit?.setInvoiceNumber("0009")
        typed.read(DocumentProposal.Source(kind: nil, facts: facts("請求書番号 0001")), from: "a.pdf")
        #expect(typed.memo.edit?.draft.invoiceNumber == "0009")

        var discarded = try edit(memo: nil)
        discarded.startReading(["a.pdf", "b.pdf"])
        discarded.read(DocumentProposal.Source(kind: nil, facts: facts("請求書番号 0001")), from: "a.pdf")
        discarded.discardMemo()
        discarded.read(DocumentProposal.Source(kind: nil, facts: facts("合計 500円")), from: "b.pdf")
        #expect(!discarded.hasUnsavedInput)
        #expect(discarded.offers.invoiceNumbers == ["0001"])
        read("請求書番号 0001", in: &discarded)
        #expect(discarded.memo.edit?.draft.invoiceNumber == "0001")

        // 番号が読める前に戻しても、後から入れない
        var early = try edit(memo: nil)
        early.startReading(["a.pdf"])
        early.memo.edit?.draft.body = "文"
        early.discardMemo()
        early.read(DocumentProposal.Source(kind: nil, facts: facts("請求書番号 0001")), from: "a.pdf")
        #expect(!early.hasUnsavedInput)
    }

    @Test("保存した番号は、書類が無くなっても消さない")
    func saved() throws {
        var edit = try edit(memo: nil)
        read("請求書番号 0001", in: &edit)
        edit.memo.edit?.saved("請求書番号: 0001\n")
        edit.forgetReading("a.pdf")
        #expect(edit.memo.edit?.draft.invoiceNumber == "0001")
        #expect(!edit.hasUnsavedInput)
    }

    @Test("メモの保存中・行き違い・UTF-8 ではないメモには入れない")
    func notWritable() throws {
        var saving = try edit(memo: nil)
        saving.memo.edit?.isSaving = true
        read("請求書番号 0001", in: &saving)
        #expect(saving.memo.edit?.draft.text.isEmpty == true)
        saving.memo.edit?.isSaving = false
        #expect(saving.memo.edit?.draft.invoiceNumber == "0001")

        var conflicted = try edit(memo: "文")
        conflicted.memo.edit?.draft.body = "自分の文"
        conflicted.memo.follow(.text("ほかの文"))
        read("請求書番号 0001", in: &conflicted)
        #expect(conflicted.memo.edit?.draft.text == "自分の文")

        var unsupported = try unread()
        unsupported.memo.follow(.unsupported(guess: nil))
        read("請求書番号 0001", in: &unsupported)
        #expect(unsupported.memo.edit == nil)
    }

    @Test("無かった項目に打って消すと、元のメモに戻る")
    func typedAndCleared() {
        var memo = MemoEdit(text: "種別: 消耗品")
        memo.setInvoiceNumber("0001")
        #expect(memo.isDirty)
        memo.setInvoiceNumber("")
        #expect(!memo.isDirty)
        // すでにある項目は、空にするだけで行を残す
        memo = MemoEdit(text: "請求書番号: 0001\n")
        memo.setInvoiceNumber("")
        #expect(memo.draft.text == "請求書番号: \n")
    }
}
