import Testing

@testable import BudgetBridgeCore

/// 案件だったフォルダが、段階として読まれたことに気付くか
@Suite struct FormerCasesTests {
    private static let bulb = "電球_500円"
    private var former = FormerCases()

    /// フォルダの名前と番号から読み、前と比べて足された知らせを返す
    private mutating func reviews(_ stages: [(name: String, id: UInt64, cases: [(String, UInt64)])])
        -> [Review]
    {
        var identifiers: [FolderPath: UInt64] = [:]
        let nodes = stages.map { stage in
            let path = FolderPath(["科研費A_10万円", stage.name])
            identifiers[path] = stage.id
            for (name, id) in stage.cases { identifiers[path.appending(name)] = id }
            return FolderNode.folder(stage.name, stage.cases.map { .folder($0.0) })
        }
        var ledger = Ledger.read(root: .folder("研究費", [.folder("科研費A_10万円", nodes)]))
        former.review(&ledger, identifiers: identifiers)
        if !ledger.reviews.isEmpty { #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == true) }
        return ledger.reviews
    }

    @Test("無い段階へ移されて段階になった、空の案件を、直すまで知らせ続ける")
    mutating func caseReadAsStage() {
        let before = [("20_発注済", UInt64(1), [(Self.bulb, UInt64(9))]), ("80_完了", 2, [])]
        let after = [("20_発注済", UInt64(1), [(String, UInt64)]()), ("25_受取済", 9, []), ("80_完了", 2, [])]
        let expected = Review(
            path: FolderPath(["科研費A_10万円", "25_受取済"]), reason: .caseReadAsStage(name: Self.bulb))
        #expect(reviews(before).isEmpty)
        #expect(reviews(after) == [expected])
        #expect(reviews(after) == [expected])
        #expect(reviews(before).isEmpty)
    }

    @Test("段階を足しても、案件の名前を変えても、段階の名前を変えても、知らせない")
    mutating func otherChanges() {
        #expect(reviews([("20_発注済", 1, [(Self.bulb, 9)]), ("80_完了", 2, [])]).isEmpty)
        #expect(
            reviews([("20_注文済", 1, [("机_500円", 9)]), ("25_受取済", 3, []), ("80_完了", 2, [])]).isEmpty)
    }

    @Test("前に読んだものが無ければ、段階とみなす")
    mutating func firstRead() {
        #expect(reviews([("20_発注済", 1, []), ("25_受取済", 9, []), ("80_完了", 2, [])]).isEmpty)
    }
}
