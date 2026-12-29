import Testing

@testable import BudgetBridgeCore

@Suite struct ExpenseKindsTests {
    private static func kinds(_ memo: String) -> [String]? { ExpenseKinds(memos: [.text(memo)])?.names }

    /// - Returns: 種別ごとの額と、残額から引いた額
    private static func spending(
        ordered: [String], considering: [String] = [], memo: BudgetMemo? = nil
    ) throws -> (rows: [String], deducted: Int?)? {
        var ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "科研費A_10万円",
                        [
                            .folder("10_(検討中)", considering.map { .folder($0) }),
                            .folder("20_発注済", ordered.map { .folder($0) }),
                        ])
                ]))
        let budget = try #require(ledger.budgets.first)
        ledger.budgetMemos[budget.path] = memo
        return ledger.kindSpending(of: budget).map { spending in
            let rows = spending.rows.map { row in
                switch row.group {
                case .kind(let name): "\(name) \(row.yen)"
                case .several: "2つ以上 \(row.yen)"
                case .none: "なし \(row.yen)"
                }
            }
            return (rows, ledger.balance(of: budget)?.deducted)
        }
    }

    @Test("種別ごとに足し、一覧の順に並べる。足すと、引いた額と同じになる")
    func rows() throws {
        let found = try #require(
            try Self.spending(
                ordered: [
                    "学会_900円_#旅費 #展示", "電球_100円_#消耗品", "紙_20円_#展示 #消耗品", "机_3円",
                    "本_4000円_#展示", "出張の用品_50000円_#旅費 #消耗品",
                ]))
        #expect(found.rows == ["消耗品 120", "旅費 900", "2つ以上 50000", "なし 4003"])
        #expect(found.deducted == 120 + 900 + 50000 + 4003)
    }

    @Test("割合は、引いた額を 1 として出す。マイナスの行があるか 0 円なら出さない")
    func share() {
        func spending(_ yen: [String: Int]) -> KindSpending {
            KindSpending(
                of: yen.map { Budget.Deduction(yen: $0.value, labels: [$0.key]) }, by: .standard)
        }
        let some = spending(["旅費": 300, "設備": 100, "展示": 600])
        #expect(some.rows.map { some.share(of: $0) } == [0.1, 0.3, 0.6])
        for none in [spending(["旅費": 300, "設備": -100]), spending(["旅費": 0])] {
            #expect(none.rows.allSatisfy { none.share(of: $0) == nil })
        }
    }

    @Test("色の番号は一覧の位置で決まり、ほかの種別が無くても変わらない")
    func position() {
        let spending = KindSpending(of: [Budget.Deduction(yen: 1, labels: ["旅費"])], by: .standard)
        #expect(spending.position(of: .kind("旅費")) == 2)
        #expect(spending.position(of: .several) == nil)
        #expect(spending.position(of: .none) == nil)
    }

    @Test("残額から引いていない案件と、金額を決めきれない案件は足さない")
    func onlyDeducted() throws {
        let found = try Self.spending(
            ordered: ["電球_100円_#消耗品", "椅子_#設備", "棚_100円_200円_#設備"], considering: ["机_200円_#設備"])
        #expect(found?.rows == ["消耗品 100"])
    }

    @Test("種別の付いた案件が無ければ、行を作らない")
    func noKinds() throws {
        #expect(try Self.spending(ordered: ["電球_100円", "本_200円_#展示"])?.rows == [])
        #expect(try Self.spending(ordered: [])?.rows == [])
    }

    @Test("予算のメモに書いた一覧で分ける。一覧に無いラベルは、種別とみなさない")
    func ownKinds() throws {
        let found = try Self.spending(
            ordered: ["本_100円_#図書", "電球_20円_#消耗品", "学会_3円_#旅費"],
            memo: .text("支出の種別: 旅費、図書\n"))
        #expect(found?.rows == ["旅費 3", "図書 100", "なし 20"])
    }

    @Test("メモを読めていなければ、標準の一覧で分けずに、何も出さない", arguments: [BudgetMemo.unread, .unsupported])
    func unreadMemo(memo: BudgetMemo) throws {
        #expect(try Self.spending(ordered: ["電球_100円_#消耗品"], memo: memo) == nil)
    }

    @Test("一覧は、読点か空白で区切って読む。書いていないか空なら、標準の一覧にする")
    func reading() {
        let standard = ExpenseKinds.standard.names
        #expect(standard == ["消耗品", "設備", "旅費", "謝金", "その他"])
        #expect(ExpenseKinds(memos: [nil])?.names == standard)
        #expect(Self.kinds("終了: 2027-01-31\n") == standard)
        #expect(Self.kinds("支出の種別:\n") == standard)
        #expect(Self.kinds("支出の種別: 、\n") == standard)
        // 文章の中は読まない
        #expect(Self.kinds("色: #2C8EFE\n\n支出の種別: 図書\n") == standard)
        #expect(Self.kinds("支出の種別：物品費,旅費，人件費・謝金 #その他\r\n") == ["物品費", "旅費", "人件費・謝金", "その他"])
        // 空の行があっても、書いてある初めの行を使う
        #expect(Self.kinds("支出の種別:\n支出の種別: 図書\n支出の種別: 旅費\n") == ["図書"])
        // 同じ名前は 1 つにし、ラベルとして書けないものは除く
        #expect(Self.kinds("支出の種別: PC、ＰＣ、a_b、図書\n") == ["PC", "図書"])
    }

    @Test("予算のメモに一覧が無ければ、ルートの一覧を使う。要るメモを読めていなければ、決めない")
    func rootKinds() {
        let (own, common) = (BudgetMemo.text("支出の種別: 図書"), BudgetMemo.text("支出の種別: 旅費"))
        #expect(ExpenseKinds(memos: [own, common])?.names == ["図書"])
        #expect(ExpenseKinds(memos: [.text("色: #2C8EFE"), common])?.names == ["旅費"])
        #expect(ExpenseKinds(memos: [nil, common])?.names == ["旅費"])
        #expect(ExpenseKinds(memos: [own, .unread])?.names == ["図書"])
        #expect(ExpenseKinds(memos: [nil, .unread]) == nil)
        #expect(ExpenseKinds(memos: [.unread, common]) == nil)
    }

    @Test("全角と半角の違いだけなら、同じ種別とみなす")
    func width() {
        #expect(ExpenseKinds(memos: [.text("支出の種別: PC、図書")])?.found(in: ["ＰＣ", "展示"]) == ["PC"])
        #expect(!ExpenseKinds.standard.contains("消耗品費"))
    }

    @Test("種別を選ぶと、前の種別と入れ替え、ほかのラベルは変えない")
    func setKind() throws {
        var draft = CaseDraft(folderName: "電球_100円_#展示 #消耗品 #設備")
        draft.setKind("旅費", in: .standard)
        #expect(try draft.folderName() == "電球_100円_#旅費 #展示")
        draft.setKind(nil, in: .standard)
        #expect(try draft.folderName() == "電球_100円_#展示")
        draft.setKind(nil, in: .standard)
        #expect(draft.labels == "展示")
    }

    @Test("標準の一覧は、どれも案件の名前に書いて読み直せる")
    func standardLabels() throws {
        for name in ExpenseKinds.standard.names {
            var draft = CaseDraft(folderName: "電球_100円")
            draft.setKind(name, in: .standard)
            #expect(CaseName.read(try draft.folderName()).name.labels == [name])
        }
    }
}
