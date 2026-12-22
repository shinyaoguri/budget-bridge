import BudgetBridgeCore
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

    @Test("列が無くても与えられた広さを埋め、上の帯の位置を動かさない", arguments: [true, false])
    func emptyBoardFillsSpace(hasUnread: Bool) {
        let space = CGSize(width: 800, height: 600)
        let view = BoardView(
            board: Board(budgets: []), hasUnread: hasUnread, selectedCase: .constant(nil))
        #expect(NSHostingController(rootView: view).sizeThatFits(in: space) == space)
    }
}
