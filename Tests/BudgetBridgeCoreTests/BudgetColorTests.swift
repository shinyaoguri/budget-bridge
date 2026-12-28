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

    @Test("予算とまとまりの改名を追い、色を外すと何も残さない")
    func relocates() {
        let (period, renamed) = (FolderPath(["2026年度"]), FolderPath(["R8"]))
        var colors = BudgetColors()
        colors[period.appending("学内_10万円")] = Self.blue
        colors.relocate(by: [
            FolderRename(from: period.appending("学内_10万円"), to: period.appending("基盤_20万円")),
            FolderRename(from: period, to: renamed),
        ])
        #expect(colors == BudgetColors([renamed.appending("基盤_20万円"): Self.blue]))
        colors[renamed.appending("基盤_20万円")] = nil
        #expect(colors == BudgetColors())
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
