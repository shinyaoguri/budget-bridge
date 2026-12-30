import Testing

@testable import BudgetBridgeCore

/// AI 向けの案内に書いた例を、アプリの読み方に通す
@Suite struct RootGuideTests {
    private let text = RootGuide.agents.text

    @Test("図のとおりに置くと、案内の式と同じ残額になる")
    func example() throws {
        let ledger = Ledger.read(root: .folder("研究費", FolderDiagram.folders(in: text)))
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.others.isEmpty)
        let budget = try #require(ledger.budgets.first)
        #expect(budget.period == "2026年度")
        #expect(budget.cases.count == 1)
        let balance = try #require(ledger.balance(of: budget))
        #expect(balance.remaining == 1_200_000 - 500)
        #expect(!balance.isIncomplete)
    }

    @Test("段階とメモの書き方の例を、アプリも同じ意味に読む")
    func notation() throws {
        for name in ["10_(検討中)", "90_(見送り)"] {
            #expect(text.contains("`\(name)`"))
            #expect(try #require(Stage(folderName: name)).deducts == false)
        }
        #expect(text.contains("`30a_`"))
        #expect(Stage(folderName: "30a_カード払い")?.branch == "a")
        #expect(text.contains("`請求書番号: 0001`"))
        #expect(Memo(text: "請求書番号: 0001").invoiceNumber == "0001")
        #expect(text.contains("`\(Memo.templateFileName)`"))
    }

    @Test("人向けの案内とは別のファイルにする")
    func files() {
        #expect(RootGuide.agents.fileName == "AGENTS.md")
        #expect(RootGuide.people.fileName == LedgerFormat.fileName)
    }
}
