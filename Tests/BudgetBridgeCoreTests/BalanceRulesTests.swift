import Testing

@testable import BudgetBridgeCore

@Suite struct BalanceRulesTests {
    private static let path = FolderPath(["科研費A_10万円"])
    private static let file = FolderPath(["科研費A_10万円", "残額の計算.txt"])

    /// 4 つの段階に、桁の違う金額を 1 件ずつ置く
    private func ledger(_ text: String?, extra: [FolderNode] = [], unread: Set<FolderPath> = []) -> Ledger {
        let stages: [FolderNode] = [
            .folder("10_検討中", [.folder("電球_1円")]), .folder("20_発注済", [.folder("工具_10円")]),
            .folder("80_完了", [.folder("2026-12-01_机_100円")]), .folder("90_見送り", [.folder("椅子_1000円")]),
        ]
        return Ledger.read(
            root: .folder("研究費", [.folder("科研費A_10万円", stages + extra)]),
            rules: text.map { [Self.path: BalanceRules(text: $0)] } ?? [:], unreadRules: unread)
    }

    private func balance(_ ledger: Ledger) throws -> Balance {
        try #require(ledger.balance(of: ledger.budgets[0]))
    }

    /// `#expect` の中では、値を変えるメソッドを直接呼べない
    private func set(_ deducts: Bool?, for stage: String, in rules: inout BalanceRules) -> Bool {
        rules.set(deducts, for: stage)
    }

    @Test("書かれていなければ、どの番号の段階も引く", arguments: [nil, "", "この予算の注意\n担当: 山田\n"])
    func defaults(text: String?) throws {
        let ledger = ledger(text)
        let balance = try balance(ledger)
        #expect([balance.deducted, balance.notDeducted, balance.remaining] == [1_111, 0, 98_889])
        #expect(!balance.isIncomplete)
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.budgets[0].stageRules.map(\.deducts) == [true, true, true, true])
    }

    @Test(
        "「引かない」と書かれた段階だけを、残額に入れない",
        arguments: [
            ("検討中: 引かない", 1), ("発注済: 引かない", 10), ("完了: 引かない", 100), ("見送り: 引かない", 1_000),
            ("検討中: 引かない\n見送り: 引かない", 1_001),
            // 前の版が書いた「引く」の行は、無いのと同じ
            ("検討中: 引く", 0), ("見積中: 引く", 0),
        ])
    func ignored(text: String, expected: Int) throws {
        let ledger = ledger(text)
        let balance = try balance(ledger)
        #expect([balance.deducted, balance.notDeducted] == [1_111 - expected, expected])
        #expect(balance.remaining == 100_000 - 1_111 + expected)
        #expect(!balance.isIncomplete)
        #expect(ledger.reviews.isEmpty)
    }

    @Test("番号を変えても、残額は変わらない", arguments: ["", "検討中: 引かない\n"])
    func renumbered(text: String) throws {
        func remaining(_ numbers: [Int]) throws -> Int {
            let stages = zip(numbers, ["検討中", "発注済", "完了"]).map { number, name in
                FolderNode.folder("\(number)_\(name)", [.folder("電球_\(name.count)00円")])
            }
            let ledger = Ledger.read(
                root: .folder("研究費", [.folder("科研費A_10万円", stages)]),
                rules: [Self.path: BalanceRules(text: text)])
            return try balance(ledger).remaining
        }
        let expected = try remaining([10, 20, 80])
        #expect(try remaining([90, 85, 11]) == expected)
        #expect(try remaining([30, 10, 95]) == expected)
    }

    @Test("全角のコロンと文字、前後の空白があっても読める")
    func loose() {
        let rules = BalanceRules(text: "\u{FEFF} ＡＢ確認 ： 引かない \r\n見積中:引く")
        #expect(rules["AB確認"] == false)
        #expect(rules["見積中"] == true)
        #expect(rules["発注済"] == nil)
    }

    @Test("金額の決まらない案件は、引く段階にあるときだけ残額を不完全にする")
    func missingYen() throws {
        let root = FolderNode.folder(
            "研究費",
            [
                .folder(
                    "科研費A_10万円",
                    [
                        .folder("10_検討中", [.folder("電球")]), .folder("20_発注済", [.folder("工具")]),
                        .folder("80_完了"),
                    ])
            ])
        let rules = [Self.path: BalanceRules(text: "発注済: 引かない\n")]
        let ledger = Ledger.read(root: root, rules: rules)
        #expect(try balance(ledger).uncounted == [FolderPath(["科研費A_10万円", "10_検討中", "電球"])])
    }

    @Test(
        "書かれたとおりに計算できなければ、引いて不完全にする",
        arguments: [
            ("見積中: 引かない", BalanceRules.Problem.missingStage("見積中")),
            ("発注済: いいえ", .unclear("発注済")), ("発注済: 引く\n発注済: 引かない", .unclear("発注済")),
            ("発注済: 引かない\n発注済: いいえ", .unclear("発注済")),
        ])
    func problems(text: String, expected: BalanceRules.Problem) throws {
        let ledger = ledger(text)
        #expect(ledger.reviews == [Review(path: Self.file, reason: .balanceRules([expected]))])
        let balance = try balance(ledger)
        #expect(balance.remaining == 98_889)
        #expect(balance.uncounted == [Self.file])
    }

    @Test("まだ読めていない流れがあれば、段階が無いとは言わない")
    func unreadFlow() throws {
        let ledger = ledger("申請済: 引かない", extra: [.unreadFolder("出張")])
        #expect(ledger.reviews.isEmpty)
        #expect(try balance(ledger).isIncomplete)
    }

    @Test("設定を読めていなければ、不完全にする。予算ではない場所のものは関わらない")
    func unreadRules() throws {
        let ledger = ledger(nil, unread: [Self.path, FolderPath(["写真"])])
        #expect(ledger.unread == [Self.file])
        #expect(try balance(ledger).uncounted == [Self.file])
    }

    @Test("流れが違っても、同じ名前の段階にはまとめて効く")
    func flows() throws {
        let trip = FolderNode.folder(
            "出張", [.folder("25_発注済", [.folder("宿_5円")]), .folder("80_精算済")])
        let ledger = ledger("発注済: 引かない", extra: [trip])
        #expect(try balance(ledger).notDeducted == 15)
        let rules = ledger.budgets[0].stageRules
        #expect(rules.map(\.name) == ["検討中", "発注済", "完了", "精算済", "見送り"])
        #expect(rules.filter { !$0.deducts }.map(\.name) == ["発注済"])
    }

    @Test("初めて書くと説明が付き、引くことにすると行だけが消える")
    func firstRule() {
        var rules = BalanceRules()
        #expect(set(false, for: "見積中", in: &rules))
        #expect(rules.text.hasPrefix("見積中: 引かない\n\nこの予算の残額"))
        let text = rules.text
        #expect(set(nil, for: "見積中", in: &rules))
        #expect(rules.text == String(text.dropFirst("見積中: 引かない\n\n".count)))
        // 説明を設定と読み違えず、もう一度書くと同じ形に戻る
        #expect(set(false, for: "見積中", in: &rules))
        #expect(rules.text == text)
    }

    @Test("直した行のほかは、改行の種類も含めて変えない")
    func keepsOthers() {
        var rules = BalanceRules(text: "担当： 山田\r\n発注済：  引く\r\n\r\n見積中: 引く は後で考える")
        #expect(set(false, for: "発注済", in: &rules))
        #expect(set(false, for: "完了", in: &rules))
        #expect(rules.text == "担当： 山田\r\n発注済：  引かない\r\n完了: 引かない\r\n\r\n見積中: 引く は後で考える")
        #expect(set(nil, for: "発注済", in: &rules))
        #expect(rules.text == "担当： 山田\r\n完了: 引かない\r\n\r\n見積中: 引く は後で考える")
    }

    @Test("同じ段階が 2 行以上あれば、決め直したときに 1 行にまとめる")
    func duplicates() {
        var rules = BalanceRules(text: "発注済: 引く\n完了: 引かない\n発注済: 引かない\n")
        #expect(set(false, for: "発注済", in: &rules))
        #expect(rules.text == "発注済: 引かない\n完了: 引かない\n")
    }

    @Test("読み直せない名前の段階は、書かずに断る", arguments: ["確認:済", "2026"])
    func unwritable(name: String) {
        var rules = BalanceRules()
        #expect(!set(false, for: name, in: &rules))
        #expect(rules.text.isEmpty)
    }
}
