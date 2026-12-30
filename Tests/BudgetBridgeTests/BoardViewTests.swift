import BudgetBridgeCore
import BudgetBridgeFiles
import SwiftUI
import Testing

@testable import BudgetBridge

@MainActor @Suite struct BoardViewTests {
    @Test("未取得のフォルダがある間は、段階のフォルダを作るよう勧めない")
    func emptyBoardWhileUnread() {
        let unread = EmptyBoardView(hasUnread: true)
        #expect(unread.title.contains("取得"))
        #expect(!unread.explanation.contains("作る"))

        let read = EmptyBoardView(hasUnread: false)
        #expect(read.title.contains("見つかりません"))
        #expect(read.explanation.contains("作る"))
    }

    @Test("予算が無いときの案内に、作ったときにできる段階のフォルダを出す")
    func emptyBoardNamesStandardStages() throws {
        var new = NewBudget(in: Ledger(), today: try #require(CalendarDate(year: 2026, month: 4, day: 1)))
        new.name = "科研費A"
        let plan = try new.plan(in: Ledger(), rootName: "研究費")
        #expect(!plan.stages.isEmpty)
        #expect(EmptyBoardView(hasUnread: false).stageFolders == plan.stages.map { "「\($0.name)」" }.joined())
        let view = EmptyBoardView(hasUnread: false)
        #expect(view.explanation.contains(view.stageFolders))
    }

    @Test("予算が無くても与えられた広さを埋め、上の帯の位置を動かさない", arguments: [true, false])
    func emptyBoardFillsSpace(hasUnread: Bool) {
        let space = CGSize(width: 800, height: 600)
        let view = EmptyBoardView(hasUnread: hasUnread)
        #expect(NSHostingController(rootView: view).sizeThatFits(in: space) == space)
    }

    @Test("列をいくつ畳んでも与えられた高さを埋め、上の残額の位置を動かさない", arguments: 0...2)
    func boardFillsHeight(foldedCount: Int) async throws {
        let root = FolderNode.folder(
            "研究費",
            [.folder("科研費A_10万円", [.folder("20_発注済", [.folder("電球_500円")]), .folder("80_完了")])])
        let defaults = try #require(UserDefaults(suiteName: "BoardViewTests-\(UUID().uuidString)"))
        let store = LedgerStore(
            root: URL(filePath: "/ダミー/研究費"), defaults: defaults,
            scan: { _, _ in FolderScan(ledger: Ledger.read(root: root), urls: [:]) })
        await store.refresh()
        let board = Board(budget: try #require(store.ledger?.budgets.first))
        #expect(board.columns.count == 2)
        for column in board.columns.prefix(foldedCount) {
            store.preferences.setFolded(true, column: column.id)
        }

        let view = BoardView(
            board: board, selectedCase: .constant(nil), create: { _ in }, importDocuments: { _, _ in },
            dropOnCard: { _, _ in false }
        ).environment(store)
        let space = CGSize(width: 800, height: 600)
        #expect(NSHostingController(rootView: view).sizeThatFits(in: space).height == space.height)
    }
}
