import Testing

@testable import BudgetBridgeCore

/// `メモ.txt` はどのアプリでも書き換えられるので、どんな中身でも壊さないことを確かめる
@Suite struct MemoRereadTests {
    /// 同じ順で同じ値を出す。落ちたときに、もう一度同じメモで試せる
    private struct Generator: RandomNumberGenerator {
        var state: UInt64 = 128
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    private static let parts = [
        "種別", "請求書番号", "形式", "開始", "2026-06-01", "10", "a", "値", "👨‍👩‍👧", ":", ":", "：", "//", "#", "-", " ", "　",
        "\t",
        "\n", "\n", "\r\n", "\r", "\n\n", "\u{2028}", "\u{85}", "\u{0B}", "\0", "\u{FEFF}", "\u{3099}",
        "\u{200D}",
    ]

    /// でたらめなメモ。項目・区切り・改行の種類・見えない文字を混ぜる
    private static let samples: [String] = {
        var generator = Generator()
        return (0..<10_000).map { _ in
            (0..<Int.random(in: 0...10, using: &generator))
                .map { _ in parts.randomElement(using: &generator)! }.joined()
        }
    }()

    /// 書き戻した文を読み直しても、項目と文章の分かれ方が同じか。改行の種類の違いは問わない
    private func rereadsSame(_ memo: Memo) -> Bool {
        let read = Memo(text: memo.text)
        return read.lines.map(\.name) == memo.lines.map(\.name)
            && read.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                == memo.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    }

    /// 当てはまらないメモのうち、いちばん短いもの
    private func shortest(where isBroken: (String) -> Bool) -> String? {
        Self.samples.filter(isBroken).min { $0.utf8.count < $1.utf8.count }?.debugDescription
    }

    @Test("どんな中身でも、読んで書き戻すと 1 バイトも変わらない")
    func roundTrip() {
        #expect(shortest { !Memo(text: $0).text.utf8.elementsEqual($0.utf8) } == nil)
    }

    @Test("値を直しても、読み直したときに項目と文章の分かれ方が変わらない", arguments: ["新", "", "//x", "\u{3099}x", "a\nb: c"])
    func setValue(value: String) {
        let broken = shortest { text in
            Memo(text: text).lines.indices.contains { index in
                var memo = Memo(text: text)
                memo.setValue(value, at: index)
                return !rereadsSame(memo)
            }
        }
        #expect(broken == nil)
    }

    @Test("文章を直しても、項目の続きとは読まれない", arguments: ["文\n項目: ではない", "\n空行で始まる文"])
    func setBody(body: String) {
        let broken = shortest { text in
            var memo = Memo(text: text)
            guard !memo.lines.isEmpty else { return false }
            memo.body = body
            return !rereadsSame(memo)
        }
        #expect(broken == nil)
    }

    @Test("項目を足しても消しても、読み直したときに同じになる")
    func addAndRemove() {
        let broken = shortest { text in
            var added = Memo(text: text)
            added.setValue("0001", named: Memo.invoiceNumberName)
            if !rereadsSame(added) || Memo(text: added.text).invoiceNumber != "0001" { return true }
            let memo = Memo(text: text)
            return memo.lines.indices.contains { index in
                var removed = memo
                removed.removeItem(at: index)
                var names = memo.lines.map(\.name)
                guard names.remove(at: index) != nil, names.contains(where: { $0 != nil }) else {
                    return false
                }
                return removed.lines.map(\.name) != names
            }
        }
        #expect(broken == nil)
    }

    @Test("値が URL とみなされる形でも、項目のまま残る。打ち直して戻せば、元の文に戻る")
    func valueLikeURL() {
        var memo = Memo(text: "リンク:\n\n文")
        memo.setValue("//example.com/a", at: 0)
        #expect(memo.text == "リンク: //example.com/a\n\n文")
        #expect(Memo(text: memo.text).lines.first?.value == "//example.com/a")
        memo.setValue("", at: 0)
        #expect(memo.text == "リンク:\n\n文")
    }

    @Test("CR だけの改行でも、空行が消えない")
    func carriageReturn() {
        var memo = Memo(text: "種別: a\r")
        memo.body = "購入先: ではない文"
        #expect(Memo(text: memo.text).body == "購入先: ではない文")

        var mixed = Memo(text: "種別: a\r購入先: b\n\n担当: ではない文")
        mixed.removeItem(at: 1)
        #expect(mixed.lines.map(\.name) == ["種別"])
        #expect(mixed.body == "担当: ではない文")
    }

    @Test("消した後に文章を直してから戻しても、名前を直しても、読み直したときに同じになる")
    func restoresAndRenames() {
        let broken = shortest { text in
            Memo(text: text).lines.indices.contains { index in
                var edit = MemoEdit(text: text)
                guard let name = edit.draft.lines[index].name else { return false }
                edit.removeItem(at: index)
                let isRemoved = edit.removedItem != nil
                edit.draft.body += "続き"
                edit.restoreItem()
                let isBack = !isRemoved || edit.draft.lines.contains { $0.name == name }

                var renamed = MemoEdit(text: text)
                renamed.typeName("発注先", at: index)
                return !isBack || !rereadsSame(edit.draft) || !rereadsSame(renamed.draft)
            }
        }
        #expect(broken == nil)
    }
}
