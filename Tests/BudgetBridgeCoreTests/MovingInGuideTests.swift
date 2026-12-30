import Foundation
import Testing

@testable import BudgetBridgeCore

/// 引っ越しの手順書 (docs/moving-in.md) に書いた例を、アプリの読み方に通す
@Suite struct MovingInGuideTests {
    private let text: String

    init() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "../../docs/moving-in.md")
        text = try String(contentsOf: url, encoding: .utf8)
    }

    @Test("図のとおりに作ると、手順書の式と同じ残額になり、確認も出ない")
    func example() throws {
        let root = try #require(FolderDiagram.folders(in: text).first)
        let ledger = Ledger.read(root: root)
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.others.isEmpty)
        #expect(ledger.excluded.compactMap(\.name) == ["_引っ越しの記録"])
        let budget = try #require(ledger.budgets.first)
        #expect(budget.period == "2026年度")
        #expect(budget.cases.map(\.name.labels) == [["消耗品"]])
        let balance = try #require(ledger.balance(of: budget))
        #expect(balance.remaining == 1_200_000 - 500)
        #expect(!balance.isIncomplete)
    }

    @Test("おすすめの書き方を、アプリも同じ意味に読む")
    func notation() throws {
        for name in ["10_(検討中)", "90_(見送り)"] {
            #expect(text.contains("`\(name)`"))
            #expect(try #require(Stage(folderName: name)).deducts == false)
        }
        let kinds = "支出の種別: 物品費、旅費、謝金、その他"
        #expect(text.contains("`\(kinds)`"))
        #expect(ExpenseKinds(memos: [.text(kinds)])?.names == ["物品費", "旅費", "謝金", "その他"])
        #expect(text.contains("`請求書番号: 0001`"))
        #expect(Memo(text: "請求書番号: 0001").invoiceNumber == "0001")

        #expect(text.contains("`_$120_18000円`"))
        let foreign = CaseName.read("電球_$120_18000円")
        #expect(foreign.issues.isEmpty)
        #expect(foreign.name.amount?.yen == 18000)
        #expect(foreign.name.foreignAmount?.text == "$120")

        #expect(text.contains("`件名なし 文具店`"))
        #expect(CaseName(title: "件名なし 文具店", amount: Amount(parts: [500])).folderName != nil)
        #expect(text.contains("`電球 2_500円`"))
        #expect(CaseName.read("電球 2_500円").name.title == "電球 2")
    }

    @Test(
        "件名に使えないと書いたものは、アプリでも件名として読まれない",
        arguments: [
            "電球 500円", "電球 #展示", "2026-12-22 電球", ".電球", "@電球", "!電球", "=電球", "%電球", "&電球", "+電球", "~電球",
            "電球:白",
        ])
    func unusableTitles(title: String) {
        #expect(CaseName(title: title).folderName == nil)
    }
}
