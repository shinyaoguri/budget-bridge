import Testing

@testable import BudgetBridgeCore

@Suite struct MemoTests {
    private static let sample = "種別: 消耗品\n購入先: Acme\nカード明細：2026-12\n\n納品書の宛名を確認中。\n\n返事待ち\n"

    private func names(_ memo: Memo) -> [String?] { memo.lines.map(\.name) }

    @Test("最初の空行までを項目、その後を自由な文章として読む")
    func read() {
        let memo = Memo(text: Self.sample)
        #expect(names(memo) == ["種別", "購入先", "カード明細"])
        #expect(memo.lines.map(\.value) == ["消耗品", "Acme", "2026-12"])
        #expect(memo.body == "納品書の宛名を確認中。\n\n返事待ち\n")
    }

    @Test(
        "読んで書き戻すと、1 文字も変わらない",
        arguments: [
            sample, "", "\n", "\n\n種別: a", "種別: a", "種別: a\n", "種別:a\r\n  購入先 ：  b  \r\n\r\n文\r\n",
            "種別: a\n知らない行\n購入先: b\n \t \n文", "\u{FEFF}種別: a\n\n文", "文だけ\n続き", "種別: a\n   ",
            "種別: a\r購入先: b\u{2028}c", "が: か\u{3099}\n\nが か\u{3099}",
        ])
    func roundTrip(text: String) {
        #expect(Array(Memo(text: text).text.utf8) == Array(text.utf8))
    }

    @Test("項目が無ければ、全体を自由な文章とみなす", arguments: ["電話で確認\n10:30 に折り返し\n\n済", "https://example.com/a\n"])
    func onlyBody(text: String) {
        #expect(Memo(text: text).lines.isEmpty)
        #expect(Memo(text: text).body == text)
    }

    @Test("値を直しても、ほかの行と、その行の空白・改行は変わらない")
    func setValue() {
        var memo = Memo(text: "種別 ：  a\r\n知らない行\r\n購入先: b\r\n\r\n文")
        memo.setValue("消耗品\n(白)", at: 0)
        #expect(memo.text == "種別 ：  消耗品 (白)\r\n知らない行\r\n購入先: b\r\n\r\n文")
        memo.setValue("変えない", at: 1)
        #expect(memo.lines[1].name == nil)
        #expect(memo.lines[1].value == "知らない行")
    }

    @Test(
        "文章を足しても、項目の続きとは読まれない",
        arguments: ["種別: a", "種別: a\n", "種別: a\n\n", "種別: a\n  ", "種別: a\r\n"])
    func setBody(text: String) {
        var memo = Memo(text: text)
        memo.body = "購入先: ではない文"
        let read = Memo(text: memo.text)
        #expect(names(read) == ["種別"])
        #expect(read.body == "購入先: ではない文")
    }

    @Test("項目を足すと、読み直しても同じ項目になる", arguments: ["", "文だけ", "種別: a", "種別: a\n\n文", "\n文"])
    func addItem(text: String) {
        var memo = Memo(text: text)
        let before = (names(memo), memo.body)
        let isAdded = memo.addItem(named: " 購入先 ")
        #expect(isAdded)
        memo.setValue("Acme", at: memo.lines.count - 1)
        let read = Memo(text: memo.text)
        #expect(names(read) == before.0 + ["購入先"])
        #expect(read.lines.last?.value == "Acme")
        #expect(read.body == before.1)
    }

    @Test("足す行の改行は、もとの文に合わせる")
    func addedNewline() {
        var memo = Memo(text: "種別: a\r\n\r\n文")
        memo.addItem(named: "購入先")
        #expect(Array(memo.text.utf8) == Array("種別: a\r\n購入先: \r\n\r\n文".utf8))
    }

    @Test("項目名として読めない名前は足さない", arguments: ["", " ", "10", "a:b", "a：b", "a\nb"])
    func rejectsName(name: String) {
        var memo = Memo(text: "種別: a")
        let isAdded = memo.addItem(named: name)
        #expect(!isAdded)
        #expect(memo.text == "種別: a")
    }

    @Test("項目を消すと、その行だけが無くなる")
    func removeItem() {
        var memo = Memo(text: "種別: a\n知らない行\n\n文")
        memo.removeItem(at: 1)
        #expect(memo.text == "種別: a\n知らない行\n\n文")
        memo.removeItem(at: 0)
        #expect(memo.lines.isEmpty)
        #expect(memo.body == "知らない行\n\n文")

        var single = Memo(text: "種別: a\n\n文")
        single.removeItem(at: 0)
        #expect(single.text == "文")
    }
}

@Suite struct MemoEditTests {
    private func edited(_ text: String?, to body: String) -> MemoEdit {
        var edit = MemoEdit(text: text)
        edit.draft.body = body
        return edit
    }

    @Test("メモが無くても、書くまでは保存するものが無い")
    func missing() {
        #expect(MemoEdit(text: nil).textToSave == nil)
        #expect(edited(nil, to: "文").textToSave == "文")
    }

    @Test("入力していなければ、ほかでの変更をそのまま映す")
    func followsWhenClean() {
        var edit = MemoEdit(text: "前")
        edit.follow("後")
        #expect(edit.draft.text == "後")
        edit.follow(nil)
        #expect(edit.base == nil)
        #expect(edit.conflict == nil)
    }

    @Test("入力の途中でほかで変わったら、両方を残し、選ぶまで保存しない", arguments: ["ほかの文", nil])
    func conflict(other: String?) {
        var edit = edited("前", to: "自分の文")
        edit.follow(other)
        #expect(edit.conflict?.text == other)
        #expect(edit.draft.text == "自分の文")
        #expect(edit.textToSave == nil)

        var kept = edit
        kept.keepDraft()
        #expect(kept.textToSave == "自分の文")
        #expect(kept.base == other)

        edit.discardDraft()
        #expect(edit.draft.text == other ?? "")
        #expect(!edit.isDirty)
    }

    @Test("保存している間に打った続きは、保存した後も残る")
    func typedWhileSaving() {
        var edit = edited("前", to: "自分の文")
        edit.draft.body = "自分の文の続き"
        edit.saved("自分の文")
        #expect(edit.base == "自分の文")
        #expect(edit.textToSave == "自分の文の続き")
        edit.saved("自分の文の続き")
        #expect(!edit.isDirty)
    }

    @Test("ほかでの変更が元に戻るか、自分の入力と同じになれば、選ばなくてよい")
    func resolves() {
        var edit = edited("前", to: "自分の文")
        edit.follow("ほかの文")
        edit.follow("前")
        #expect(edit.conflict == nil)
        #expect(edit.draft.text == "自分の文")
        edit.follow("自分の文")
        #expect(!edit.isDirty)
    }

    @Test("文字の表し方だけが違うものも、別の中身とみなす")
    func comparesBytes() {
        var edit = edited("が", to: "自分の文")
        edit.follow("か\u{3099}")
        #expect(edit.conflict != nil)
    }

    @Test("UTF-8 で読めないメモは見せるだけにする。入力の途中なら消さない")
    func unsupported() {
        var state = MemoState.loading
        state.follow(.unsupported(guess: "推測"))
        guard case .readOnly(guess: "推測") = state else {
            Issue.record("見せるだけになっていない")
            return
        }

        state = .editing(edited("前", to: "自分の文"))
        state.follow(.unsupported(guess: nil))
        #expect(state.edit?.draft.text == "自分の文")
        state.fail("読めない")
        #expect(state.edit?.draft.text == "自分の文")
    }
}

/// 足した項目を、消す・戻す・名前を直す
@Suite struct MemoItemEditTests {
    private static let text = "購入先： Acme\r\n知らない行\r\n担当: 山田\r\n\r\n文"

    @Test("消した項目は、書かれたままの形で元の位置に戻る。後に消したものから戻る", arguments: [text, "購入先: Acme", "購入先: Acme\n担当: 山田"])
    func restore(text: String) {
        var edit = MemoEdit(text: text)
        while let index = edit.draft.lines.firstIndex(where: { $0.name != nil }) {
            edit.removeItem(at: index)
        }
        #expect(edit.isDirty)
        while edit.removedItem != nil { edit.restoreItem() }
        #expect(edit.draft.text == text)
        #expect(!edit.isDirty)
    }

    @Test("消した後にほかを直していても、その入力を残して戻す")
    func restoreAfterTyping() {
        var edit = MemoEdit(text: Self.text)
        edit.removeItem(at: 0)
        edit.draft.setValue("鈴木", at: 1)
        edit.draft.body = "続き"
        edit.restoreItem()
        #expect(edit.draft.text == "購入先： Acme\r\n知らない行\r\n担当: 鈴木\r\n\r\n続き")
    }

    @Test(
        "最後の 1 つを消した後に文章を書いても、戻した項目と混ざらない",
        arguments: ["購入先: Acme", "購入先: Acme\n", "購入先: Acme\n\n文"])
    func restoreOnlyItem(text: String) {
        var edit = MemoEdit(text: text)
        edit.removeItem(at: 0)
        edit.draft.body = "担当は未定"
        edit.restoreItem()
        let read = Memo(text: edit.draft.text)
        #expect(read.lines.map(\.name) == ["購入先"])
        #expect(read.lines.first?.value == "Acme")
        #expect(read.body == "担当は未定")
    }

    @Test("改行で終わらない最後の行を消してから、別の項目を足しても、行がつながらない")
    func restoreLastLine() {
        var edit = MemoEdit(text: "担当: 山田\n購入先: Acme")
        edit.removeItem(at: 1)
        edit.draft.addItem(named: "控え")
        edit.restoreItem()
        #expect(Memo(text: edit.draft.text).lines.map(\.name) == ["担当", "購入先", "控え"])
        edit.removeItem(at: 1)
        edit.removeItem(at: 1)
        edit.draft.setValue("鈴木", at: 0)
        edit.restoreItem()
        #expect(edit.draft.text == "担当: 鈴木\n購入先: Acme\n")
    }

    @Test("足したばかりの空の項目は、消せば元どおりになり、戻すものも残らない")
    func removesEmpty() {
        var edit = MemoEdit(text: "担当: 山田\n")
        edit.draft.addItem(named: "購入崎")
        edit.removeItem(at: 1)
        #expect(!edit.isDirty)
        #expect(edit.removedItem == nil)
    }

    @Test("保存した後も戻せる。入力を捨てるか、ほかで書き換えられたら、戻すものは残らない")
    func restoreAfterSaving() {
        var edit = MemoEdit(text: Self.text)
        edit.removeItem(at: 0)
        edit.saved(edit.draft.text)
        #expect(!edit.isDirty)
        edit.follow(edit.base)

        var saved = edit
        saved.restoreItem()
        #expect(saved.textToSave == Self.text)

        var discarded = edit
        discarded.discardDraft()
        #expect(discarded.removedItem == nil)

        edit.follow("ほかの文")
        #expect(edit.removedItem == nil)
        edit.restoreItem()
        #expect(edit.draft.text == "ほかの文")
    }

    @Test("名前を直しても、値と、ほかの行は変わらない")
    func rename() {
        var edit = MemoEdit(text: Self.text)
        edit.typeName("発注先 ", at: 0)
        #expect(edit.nameText(at: 0) == "発注先 ")
        #expect(edit.renaming?.isAccepted == true)
        edit.finishNaming()
        #expect(edit.nameText(at: 0) == "発注先")
        #expect(edit.draft.text == "発注先： Acme\r\n知らない行\r\n担当: 山田\r\n\r\n文")
        // 項目として読めない行には、名前が無い
        edit.typeName("名前", at: 1)
        #expect(edit.draft.lines[1].name == nil)
    }

    @Test("名前にできない間は元の名前のままにし、打った文字は欄に残す", arguments: ["", " ", "10", "a:b", "a：b", "a\nb"])
    func rejectsName(name: String) {
        var edit = MemoEdit(text: Self.text)
        edit.typeName("購", at: 0)
        edit.typeName(name, at: 0)
        #expect(edit.nameText(at: 0) == name)
        #expect(edit.renaming?.isAccepted == false)
        #expect(!edit.isDirty)
        edit.typeName("発注先", at: 0)
        #expect(edit.draft.lines[0].name == "発注先")

        edit.typeName(name, at: 0)
        edit.finishNaming()
        #expect(edit.nameText(at: 0) == "購入先")
    }

    @Test("欄を選んだだけでは、何も変わらない")
    func focusOnly() {
        var edit = MemoEdit(text: Self.text)
        edit.typeName("購入先", at: 0)
        #expect(edit.renaming == nil)
        #expect(!edit.isDirty)
    }

    @Test("並びの印は、行が増減したときだけ変わる。保存しても打っている欄はそのまま")
    func layout() {
        var edit = MemoEdit(text: Self.text)
        let first = edit.layout
        edit.typeName("発注先", at: 0)
        edit.draft.setValue("Beta", at: 0)
        edit.saved(edit.draft.text)
        #expect(edit.layout == first)
        #expect(edit.renaming != nil)
        edit.removeItem(at: 0)
        #expect(edit.layout != first)
        #expect(edit.renaming == nil)
        let second = edit.layout
        edit.saved(edit.draft.text)
        edit.follow("別: 1")
        #expect(edit.layout != second)
    }
}
