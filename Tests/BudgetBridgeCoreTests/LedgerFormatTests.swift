import Testing

@testable import BudgetBridgeCore

@Suite struct LedgerFormatTests {
    @Test(
        "書いてある番号を読む。書いていなければ、番号を付ける前のフォルダとみなす",
        arguments: [
            ("形式: 1", .supported), ("形式： １\r\n\r\n説明", .supported), ("\u{FEFF}形式:1\n形式: 1\n", .supported),
            ("", .supported), ("このフォルダは研究費の管理に使っています。\n形式は自由です", .supported), ("対象外: 写真\n", .supported),
            ("担当: 山田\n形式: 2", .newer(2)), ("形式: 12", .newer(12)),
            // 最初の空行より後ろは、自由な文章
            ("担当: 山田\n\n形式: 2", .supported),
        ] as [(String, LedgerFormat)])
    func read(text: String, expected: LedgerFormat) { #expect(LedgerFormat(text: text) == expected) }

    @Test(
        "番号として読み取れなければ、推測しない",
        arguments: [
            "形式:", "形式: 0", "形式: -1", "形式: 1.5", "形式: 二", "形式: v2", "形式: 1\n形式: 2",
            "形式: 99999999999999999999",
        ])
    func unreadable(text: String) { #expect(LedgerFormat(text: text) == .unreadable) }

    @Test("アプリが置く案内には、今の番号が項目として書いてある")
    func guide() {
        #expect(Memo(text: LedgerFormat.guide).lines.map(\.value) == ["\(LedgerFormat.current)"])
        #expect(LedgerFormat(text: LedgerFormat.guide) == .supported)
    }
}
