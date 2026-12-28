import Foundation
import Testing

@testable import BudgetBridgeCore

@Suite struct BudgetColorTests {
    private static let blue = BudgetColor(red: 44, green: 142, blue: 254)

    /// 明るさの差。WCAG の contrast ratio
    private static func contrast(_ one: BudgetColor, _ other: BudgetColor) -> Double {
        func luminance(_ color: BudgetColor) -> Double {
            let parts = [color.red, color.green, color.blue].map { value in
                let value = Double(value) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let (one, other) = (luminance(one), luminance(other))
        return (max(one, other) + 0.05) / (min(one, other) + 0.05)
    }

    @Test("用意した 20 色は、どれも違い、明るい画面でも暗い画面でも見える")
    func presets() {
        let presets = BudgetColor.presets
        #expect(presets.count == 20)
        #expect(Set(presets.map(\.color)).count == 20)
        #expect(Set(presets.map(\.name)).count == 20)
        for preset in presets {
            for background in [
                BudgetColor(red: 255, green: 255, blue: 255), BudgetColor(red: 30, green: 30, blue: 30),
            ] {
                #expect(Self.contrast(preset.color, background) >= 2.9, "\(preset.name)")
            }
        }
    }

    @Test("設定に残す文字にして、同じ色に戻せる")
    func code() {
        #expect(Self.blue.code == "#2C8EFE")
        #expect(BudgetColor(red: 0, green: 10, blue: 255).code == "#000AFF")
        for color in BudgetColor.presets.map(\.color) { #expect(BudgetColor(code: color.code) == color) }
        #expect(BudgetColor(code: "#2c8efe") == Self.blue)
    }

    @Test(
        "形の違う文字は、色として読まない",
        arguments: ["", "#", "2C8EFE", "#2C8EF", "#2C8EFE0", "#2C8EFG", "#+C8EFE", "#２C8EFE", "青"])
    func unreadableCode(code: String) {
        #expect(BudgetColor(code: code) == nil)
    }

    @Test(
        "予算のメモの項目から読む。文章の中と、色として読めない値は読まない",
        arguments: [
            ("色: #2C8EFE\n", true), ("種別: 補助金\r\n色：＃2c8efe \r\n\r\n文", true),
            // 2 つあれば、読める初めのもの
            ("色: 青\n色: #2C8EFE\n色: #000000\n", true),
            ("", false), ("色: 青", false), ("色:", false), ("色 #2C8EFE", false),
            ("種別: 補助金\n\n色: #2C8EFE", false), ("背景の色: #2C8EFE", false),
        ])
    func readsMemo(text: String, isBlue: Bool) {
        #expect(BudgetColor(memo: .text(text)) == (isBlue ? Self.blue : nil))
    }

    @Test("メモが無いか、読めていなければ、色は無い")
    func withoutMemo() {
        for memo in [nil, .unread, .unsupported] as [BudgetMemo?] { #expect(BudgetColor(memo: memo) == nil) }
        var ledger = Ledger()
        let path = FolderPath(["科研費A_10万円"])
        ledger.budgetMemos = [path: .text("色: #2C8EFE"), FolderPath(["B_1円"]): .unread]
        #expect(ledger.budgetColors == [path: Self.blue])
    }

    @Test(
        "色の行だけを変え、ほかは書かれたまま残す",
        arguments: [
            (nil, "色: #2C8EFE\n"), ("", "色: #2C8EFE\n"),
            ("終了: 2027-01-31\r\n謎の行\r\n\r\n文 \r\n", "終了: 2027-01-31\r\n謎の行\r\n色: #2C8EFE\r\n\r\n文 \r\n"),
            ("終了: 2027-01-31", "終了: 2027-01-31\n色: #2C8EFE\n"),
            ("文章だけ\n", "色: #2C8EFE\n\n文章だけ\n"),
            ("色：#000000\n種別: 補助金\n", "色：#2C8EFE\n種別: 補助金\n"),
            // 重なっていれば 1 つにする
            ("色: #000000\n種別: 補助金\n色: #FFFFFF\n", "色: #2C8EFE\n種別: 補助金\n"),
            // 色として読めないものは、人が書いたものなので残す
            ("色: 青\n", "色: 青\n色: #2C8EFE\n"),
            ("色: \n種別: 補助金\n", "色: #2C8EFE\n種別: 補助金\n"),
        ] as [(String?, String)])
    func writesMemo(old: String?, new: String) {
        #expect(BudgetColor.newMemo(Self.blue, in: old).map { Array($0.utf8) } == Array(new.utf8))
        #expect(BudgetColor.newMemo(Self.blue, in: new) == nil)
    }

    @Test(
        "色を外すと、色の行だけを消す",
        arguments: [
            ("終了: 2027-01-31\n色: #2C8EFE\n\n文\n", "終了: 2027-01-31\n\n文\n"),
            ("色: #2C8EFE\n色: #000000\n", ""), ("色: 青\n色: #2C8EFE\n", "色: 青\n"),
            // 後ろの文章が、期間として読まれるようにならない
            ("色: #2C8EFE\n\n終了: 2027-01-31 の予定\n", "色: \n\n終了: 2027-01-31 の予定\n"),
        ])
    func erasesFromMemo(old: String, new: String) {
        #expect(BudgetColor.newMemo(nil, in: old) == new)
        #expect(BudgetColor.newMemo(nil, in: new) == nil)
        #expect(BudgetColor.newMemo(nil, in: nil) == nil)
    }

    private static func edit(_ texts: [String], from color: BudgetColor? = nil) throws -> BudgetColorEdit {
        let ledger = Ledger.read(
            root: .folder("研究費", [.folder("科研費A_10万円", [.folder("20_発注済"), .folder("80_完了")])]))
        var edit = BudgetColorEdit(try #require(ledger.budgets.first), color: color)
        for (channel, text) in zip(BudgetColorEdit.Channel.allCases, texts) { edit[channel] = text }
        return edit
    }

    @Test(
        "0〜255 の数を、全角でも読む",
        arguments: [(["0", "0", "0"], "#000000"), (["255", " 1 ", "０１６"], "#FF0110"), (["", "", ""], nil)]
            as [([String], String?)])
    func readsInput(texts: [String], code: String?) throws {
        #expect(try Self.edit(texts).color()?.code == code)
    }

    @Test("範囲の外か、数でないか、足りなければ、理由を出す")
    func refusesInput() throws {
        for text in ["256", "-1", "+1", "1.5", "一", "a", "99999999999999999999"] {
            #expect(throws: BudgetColorEdit.Problem.outOfRange(.green)) {
                try Self.edit(["1", text, "3"]).color()
            }
        }
        #expect(throws: BudgetColorEdit.Problem.unfilled) { try Self.edit(["1", "2", " "]).color() }
        // 足りないことより、間違いを先に知らせる
        #expect(throws: BudgetColorEdit.Problem.outOfRange(.blue)) {
            try Self.edit(["", "2", "300"]).color()
        }
    }

    @Test("今の色から始め、用意した色を選ぶか、つまみを動かすと、値の欄も変わる")
    func edits() throws {
        var edit = try Self.edit([], from: Self.blue)
        #expect(BudgetColorEdit.Channel.allCases.map { edit[$0] } == ["44", "142", "254"])
        #expect(edit.level(of: .green) == 142)
        edit.setLevel(9, of: .green)
        #expect(try edit.color() == BudgetColor(red: 44, green: 9, blue: 254))
        edit.choose(nil)
        #expect(try edit.color() == nil)
        // 色の無いところから 1 つだけ動かしても、そのまま決められる
        edit.setLevel(200, of: .red)
        #expect(try edit.color() == BudgetColor(red: 200, green: 0, blue: 0))
    }
}
