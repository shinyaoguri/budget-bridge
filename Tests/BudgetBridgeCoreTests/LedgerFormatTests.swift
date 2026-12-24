import Testing

@testable import BudgetBridgeCore

@Suite struct LedgerFormatTests {
    @Test(
        "書いてある番号を読む。書いていなければ、番号を付ける前のフォルダとみなす",
        arguments: [
            ("形式: 1", .supported), ("形式： １\r\n\r\n説明", .supported), ("\u{FEFF}形式:1\n形式: 1\n", .supported),
            ("", .supported), ("このフォルダは研究費の管理に使っています。\n形式は自由です", .supported), ("対象外: 写真\n", .supported),
            ("担当: 山田\n形式: 2", .newer(2)), ("形式: 12", .newer(12)), ("\u{FEFF}\r\n形式: 2\r\n", .newer(2)),
            // 項目として読めていれば、後ろの文章は見ない
            ("形式: 1\n\n形式: 2 にするときは、全員の版を確かめる", .supported),
            // 番号の続かない文や、行の途中の言葉は、番号のつもりの行ではない
            ("担当: 山田\n\n形式: PDF で提出", .supported), ("ファイル形式: 2", .supported), ("この形式 2 つを使う", .supported),
        ] as [(String, LedgerFormat)])
    func read(text: String, expected: LedgerFormat) { #expect(LedgerFormat(text: text) == expected) }

    @Test(
        "番号として読み取れなければ、推測しない",
        arguments: [
            "形式:", "形式: 0", "形式: -1", "形式: 1.5", "形式: 二", "形式: v2", "形式: 1\n形式: 2",
            "形式: 99999999999999999999",
        ])
    func unreadable(text: String) { #expect(LedgerFormat(text: text) == .unreadable) }

    @Test(
        "番号のつもりの行が項目として読めなければ、番号が無いとはみなさない",
        arguments: [
            "形式 2", "形式2", "形式; 2", "・形式: 2", "- 形式： ２", "形 式: 2", "\n形式: 2", "\r\n形式: 2\r\n",
            "担当: 山田\n\n形式: 2", "担当: 山田\n形式 1",
        ])
    func mistyped(text: String) { #expect(LedgerFormat(text: text) == .unreadable) }

    @Test("アプリが置く案内には、今の番号が項目として書いてある")
    func guide() {
        #expect(Memo(text: LedgerFormat.guide).lines.map(\.value) == ["\(LedgerFormat.current)"])
        #expect(LedgerFormat(text: LedgerFormat.guide) == .supported)
    }
}
