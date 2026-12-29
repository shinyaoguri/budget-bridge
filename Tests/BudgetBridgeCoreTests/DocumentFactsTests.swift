import Testing

@testable import BudgetBridgeCore

/// 書類はすべて架空のもの
@Suite struct DocumentFactsTests {
    private func facts(_ text: String) -> DocumentFacts {
        DocumentFacts(lines: text.split(separator: "\n").map(String.init))
    }

    private static let invoice = """
        請　求　書
        請求日 2026年12月22日
        お支払期限：2027年1月31日
        登録番号 T0000000000000
        ご請求金額 ￥14,080 （税込）
        品名 数量 単価 金額
        Acme PLAフィラメント 1.75mm 白 1kg 4 3,200 12,800
        小計 ¥12,800
        消費税(10%) ¥1,280
        合計 ¥14,080
        """

    @Test("請求書から、税込の合計・請求日・種類を先頭に選ぶ")
    func invoice() {
        let facts = facts(Self.invoice)
        #expect(facts.amounts.first == 14080)
        #expect(facts.amounts.contains(12800))
        #expect(facts.dates.map(\.text) == ["2026-12-22", "2027-01-31"])
        #expect(facts.kind == .invoice)
    }

    @Test("英語の領収書を読む")
    func english() {
        let facts = facts(
            """
            Receipt
            Invoice number 0000-0001
            Date paid December 3, 2026
            Date due Jan 2, 2027
            Subtotal ¥2,000
            Tax ¥200
            Amount paid ¥2,200
            """)
        #expect(facts.amounts.first == 2200)
        #expect(facts.dates.first?.text == "2026-12-03")
        #expect(facts.kind == .receipt)
    }

    @Test(
        "言葉と金額が別の行に分かれていても結び付ける",
        arguments: ["合計金額\n¥5,500", "5,000円\n合計金額\n(税込)\n5,500円", "合計金額\n5,500 円\n送料\n9,900 円"])
    func separateLines(text: String) {
        #expect(facts(text).amounts.first == 5500)
    }

    @Test("離れた行の言葉は、金額に結び付けない")
    func farLabel() {
        #expect(facts("合計金額\na\nb\nc\n100円\n合計 200円").amounts.first == 200)
    }

    @Test(
        "金額の書き方の違いを読む",
        arguments: [
            ("合計 １２，８００円", 12800), ("合計 \\12,800", 12800), ("Total JPY 12,800", 12800),
            ("合計 ¥ 12, 800", 12800),
            ("金 12800円也", 12800),
        ])
    func amountForms(text: String, yen: Int) {
        #expect(facts(text).amounts.first == yen)
    }

    @Test("値引き・0 円・ただの数字は、金額とみなさない", arguments: ["値引 -¥500", "割引 ▲500円", "送料 0円", "注文番号 12800", "〒000-0000"])
    func notAmount(text: String) {
        #expect(facts(text).amounts.isEmpty)
    }

    @Test("1 行に並んでいれば、すぐ前の言葉で決める")
    func sameLine() {
        #expect(facts("合計 ¥5,500 (うち消費税 ¥9,500)").amounts == [5500, 9500])
        #expect(facts("小計 9,000円 合計 8,000円").amounts == [8000, 9000])
    }

    @Test(
        "日付の書き方の違いを読む",
        arguments: [
            "2026年12月3日", "2026/12/03", "2026-12-3", "2026.12.03", "令和8年12月3日", "R8.12.3", "Dec 3, 2026",
            "3 December 2026",
        ])
    func dateForms(text: String) {
        #expect(facts("発行日 " + text).dates.map(\.text) == ["2026-12-03"])
    }

    @Test("暦に無い日付や、番号の一部は読まない", arguments: ["2026年13月3日", "2026-12-012", "R8.12.012", "Item 3, 2026"])
    func notDate(text: String) {
        #expect(facts(text).dates.isEmpty)
    }

    @Test("決済日を、発行日や期限より先にする")
    func dateOrder() {
        let facts = facts("発行日 2026/12/20\nお届け予定日 2026/12/10\nご注文日 2026/12/01\n2026/11/30")
        #expect(facts.dates.map(\.text) == ["2026-12-01", "2026-12-20", "2026-11-30", "2026-12-10"])
    }

    @Test(
        "言葉の付いた、いちばん強い日付が 1 つのときだけ、日付を決める",
        arguments: [
            ("請求日 2026/12/22\nお支払期限 2027/01/31", "2026-12-22"),
            ("発行日 2026/12/20\nご注文日 2026/12/01", "2026-12-01"),
            ("日付: 2026/12/20", "2026-12-20"),
            // 同じ日付が 2 回書かれているだけなら、決められる
            ("請求日 2026/12/22\n発行日 2026/12/22", "2026-12-22"),
            // 同じ強さの日付が 2 つある
            ("請求日 2026/12/22\n発行日 2026/12/20", nil),
            ("2026/12/22", nil),
            ("お支払期限 2027/01/31", nil),
            ("ただの手紙です", nil),
        ] as [(String, String?)])
    func decisiveDate(text: String, date: String?) {
        #expect(facts(text).decisiveDate?.text == date)
    }

    @Test(
        "日付の前にある言葉を、意味の分かるところだけ残す",
        arguments: [
            ("請求番号 0001 請求日: 2026/12/22", "請求日"), ("Date paid December 3, 2026", "Date paid"),
            ("請　求　日 2026/12/22", "請 求 日"), ("お支払期限\n2026/12/22", "お支払期限"),
            ("株式会社ダミー 2026/12/22", nil), ("2026/12/22", nil),
        ] as [(String, String?)])
    func dateLabel(text: String, label: String?) {
        #expect(facts(text).datedLabels.map(\.label) == [label])
    }

    @Test(
        "外貨の書き方の違いを読む",
        arguments: [
            ("Total $1,234.56", "$1234.56"), ("Total US$120", "$120"), ("Total 120.50 USD", "$120.5"),
            ("Total USD 120", "$120"), ("合計 120ドル", "$120"), ("Total €99.5", "99.5EUR"),
            ("TEL 120 USD", "$120"),
        ])
    func foreignForms(text: String, amount: String) {
        #expect(facts(text).foreignAmounts.map(\.text) == [amount])
        #expect(facts(text).amounts.isEmpty)
    }

    @Test(
        "外貨と決められないものは読まない",
        arguments: [
            "Total HK$120", "Total 1.234,56 EUR", "Discount -$5", "Total $0.00", "100 PCS", "合計 12,800円",
        ])
    func notForeign(text: String) {
        #expect(facts(text).foreignAmounts.isEmpty)
    }

    @Test("外貨も、すぐ前の言葉で確からしい順にする")
    func foreignOrder() {
        #expect(
            facts("Subtotal $110.00\nTax $10.00\nAmount paid $120.00").foreignAmounts.map(\.text)
                == ["$120", "$110", "$10"])
    }

    @Test("外貨の書類や小数の付いた数では、単位の無い数を円とみなさない")
    func bareNumber() {
        #expect(facts("1,000 requests\nTotal $20.00").amounts.isEmpty)
        #expect(facts("Total 1,234.56").amounts.isEmpty)
        // 単位があれば、外貨の書類でも読む
        #expect(facts("Total $20.00 (¥3,000)").amounts == [3000])
        #expect(facts("合計 12,800").amounts == [12800])
    }

    @Test("領収書にある「適格請求書」や登録番号を、請求書と取り違えない")
    func kindOfReceipt() {
        #expect(facts("適格請求書発行事業者\n領 収 書\n請求書払い").kind == .receipt)
        #expect(facts("このたびは請求書でのお支払いをありがとうございます\n領収書").kind == .receipt)
        #expect(facts("ただの手紙です").kind == nil)
    }

    @Test("種類の言葉か、合計と日付の両方があれば、書類らしいとみなす")
    func likelyDocument() {
        #expect(facts("領収書\n¥5,000").isLikelyDocument)
        #expect(facts("2026年12月22日 12:34\n合計 ¥1,980").isLikelyDocument)
        #expect(facts("Dec 22, 2026\nTotal $20.00").isLikelyDocument)
    }

    @Test("値札や品物の箱の文字は、書類らしいとみなさない")
    func unlikelyDocument() {
        #expect(!facts("").isLikelyDocument)
        #expect(!facts("特価 ¥1,980\n税込 2,178円").isLikelyDocument)
        #expect(!facts("製造日 2026.12.22\n入数 1,000").isLikelyDocument)
        // 合計だけ、日付だけでは決めない
        #expect(!facts("合計 1,000 個").isLikelyDocument)
        #expect(!facts("小計 ¥1,980\n2026年12月22日").isLikelyDocument)
    }

    @Test("ファイル名から種類が分かる")
    func kindInFileName() {
        #expect(DocumentKind(in: "見積書_0001.pdf") == .quotation)
        #expect(DocumentKind(in: "Invoice-0001.pdf") == .invoice)
        #expect(DocumentKind(in: "0001.pdf") == nil)
    }
}
