import Testing

@testable import BudgetBridgeCore

/// AI 向けの案内に書いた例を、アプリの読み方に通す
@Suite struct RootGuideTests {
    private let text = RootGuide.agents.text

    /// 字下げした図を、フォルダの木として読む
    private func diagram() -> [(depth: Int, name: String)] {
        text.split(separator: "\n").filter { $0.hasPrefix("    ") }.compactMap { line in
            let indent = line.prefix { $0 == " " }.count
            guard let end = line.firstIndex(of: "/") else { return nil }
            return ((indent - 4) / 2, String(line[..<end].dropFirst(indent)))
        }
    }

    private func nodes(_ lines: ArraySlice<(depth: Int, name: String)>, depth: Int = 0) -> [FolderNode] {
        let starts = lines.indices.filter { lines[$0].depth == depth }
        return zip(starts, starts.dropFirst() + [lines.endIndex]).map { start, end in
            .folder(lines[start].name, nodes(lines[(start + 1)..<end], depth: depth + 1))
        }
    }

    @Test("図のとおりに置くと、案内の式と同じ残額になる")
    func example() throws {
        let ledger = Ledger.read(root: .folder("研究費", nodes(diagram()[...])))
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
