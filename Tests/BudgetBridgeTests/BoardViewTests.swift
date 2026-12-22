import BudgetBridgeCore
import Foundation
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
    func emptyBoardFillsSpace(hasUnread: Bool) throws {
        let space = CGSize(width: 800, height: 600)
        let defaults = try #require(UserDefaults(suiteName: "BoardViewTests-\(UUID().uuidString)"))
        let view = BoardView(
            board: Board(budgets: []), hasUnread: hasUnread, selectedCase: .constant(nil), create: { _ in },
            createBudget: {}, importDocuments: { _, _ in }
        )
        .environment(LedgerStore(defaults: defaults))
        #expect(NSHostingController(rootView: view).sizeThatFits(in: space) == space)
    }
}
