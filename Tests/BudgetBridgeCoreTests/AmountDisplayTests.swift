import Testing

@testable import BudgetBridgeCore

@Suite struct AmountDisplayTests {
    @Test("見せるときは、カンマを付け、内訳と約を残す")
    func shown() throws {
        #expect(AmountDisplay.shown.text(1_200_000) == "1,200,000円")
        #expect(AmountDisplay.shown.text(-5) == "-5円")
        #expect(AmountDisplay.shown.text(12_800, isApproximate: true) == "約12,800円")
        #expect(
            AmountDisplay.shown.text(try #require(Amount(text: "約15000円+500円"))) == "約15,000円 + 500円")
        #expect(AmountDisplay.shown.text(try #require(ForeignAmount(text: "120ドル"))) == "$120")
        #expect(AmountDisplay.shown.number(12_800) == "12,800")
        #expect(AmountDisplay.shown.field("12800円") == "12800円")
        #expect(AmountDisplay.shown.hiding(in: "電球_12800円") == "電球_12800円")
    }

    @Test("隠すときは、桁数・符号・約・足し算の項の数が違っても、同じものを出す")
    func hidden() throws {
        for yen in [0, 5, -300, 999_999_999] {
            #expect(AmountDisplay.hidden.text(yen) == "****円")
            #expect(AmountDisplay.hidden.text(yen, isApproximate: true) == "****円")
            #expect(AmountDisplay.hidden.number(yen) == "****")
        }
        for text in ["1円", "約15000円+500円+1円"] {
            #expect(AmountDisplay.hidden.text(try #require(Amount(text: text))) == "****円")
        }
        for text in ["$1", "12345.67EUR"] {
            #expect(AmountDisplay.hidden.text(try #require(ForeignAmount(text: text))) == "****")
        }
        #expect(AmountDisplay.hidden.field("いくらか") == "****")
        #expect(AmountDisplay.hidden.field("").isEmpty)
    }

    @Test(
        "文の中の金額を隠し、ほかは変えない",
        arguments: [
            ("2026-06-01_見本のPC_248000円_#設備", "2026-06-01_見本のPC_****円_#設備"),
            ("2026年度/科研費A_120万円/20_発注済", "2026年度/科研費A_****円/20_発注済"),
            ("電球 12,800円 #消耗品", "電球 ****円 #消耗品"),
            ("２個入￥１，６８２", "２個入****円"),
            ("部品_約15000円+500円", "部品_****円"),
            ("部品_1万+500円", "部品_****円"),
            ("部品_15000+500円", "部品_****円"),
            ("合計 約15,000円 + 500円です", "合計 ****円です"),
            ("本_$120_120USD_99.5 ユーロ", "本_****_****_****"),
            ("本_1.5万円", "本_****円"),
            ("科研費A_120万", "科研費A_****"),
            // 単位を忘れたもの
            ("2026-06-01_電球_12800", "2026-06-01_電球_****"),
            ("電球_12800_#設備", "電球_****_#設備"),
            ("「12800」が金額か決められません", "「****」が金額か決められません"),
            ("「電球_12800」を移しました", "「電球_****」を移しました"),
            ("単価: 12800", "単価: ****"),
            ("12800", "****"),
            ("単価: 12800\n数: 3", "単価: ****\n数: 3"),
            ("小計 -300円、1200円", "小計 -****円、****円"),
        ])
    func names(text: String, expected: String) {
        #expect(AmountDisplay.hidden.hiding(in: text) == expected)
    }

    @Test(
        "金額でない数は隠さない",
        arguments: [
            "", "2026-12-22_見本", "2026年度", "20_発注済", "30a_見積", "120 件のうち 3 件", "ボックス #700",
            "100PCS", "型番 MIHON-001", "提出: 2026-12-22", "42% を引いた", "年度末まであと 120 日",
            "「2026-02-30」は暦に無い日付です", "円の金額がありません", "IMG_1234.HEIC",
        ])
    func otherNumbers(text: String) {
        #expect(AmountDisplay.hidden.hiding(in: text) == text)
    }

    /// 読める金額が増えたのに隠す側を直し忘れると、ここで落ちる
    @Test(
        "金額として読めるものは、名前のどこに書いてあっても残らない",
        arguments: [
            "12800円", "12,800円", "¥12800", "￥12,800", "120万円", "1.5万円", "¥120万", "約12800円", "約¥12800",
            "15000円+500円", "¥15000+500円", "１２８００円", "$120", "€99.5", "£1,200", "120ドル", "120 USD", "99.5eur",
            "120ポンド",
        ])
    func readableAmounts(text: String) {
        #expect(Amount(text: text) != nil || ForeignAmount(text: text) != nil)
        for name in [text, "電球_\(text)", "電球 \(text)", "\(text)_電球", "「電球_\(text)_#設備」を移しました"] {
            let hidden = AmountDisplay.hidden.hiding(in: name)
            #expect(!hidden.contains { $0.isNumber }, "\(name) → \(hidden)")
        }
    }
}
