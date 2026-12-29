import AppKit
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

@MainActor @Suite struct AppDelegateTests {
    @Test("最後のウィンドウを閉じたら終了する")
    func closingLastWindow() {
        #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(.shared))
    }

    @Test("変更の途中なら終わるまで待ってから終了する。待っている間にもう一度頼まれたら、人が選ぶ")
    func quittingDuringChange() async throws {
        let queue = FolderChangeQueue()
        let store = LedgerStore(root: nil, defaults: TemporaryDefaults(), queue: queue)
        let gate = DispatchSemaphore(value: 0)
        let change = try queue.add(in: .supported) {
            gate.wait()
        } finish: { _ in
        }

        let delegate = AppDelegate()
        delegate.store = { store }
        var quits = 0
        var questions = 0
        var isInterrupting = false
        delegate.quit = { quits += 1 }
        delegate.confirmInterruption = {
            questions += 1
            return isInterrupting
        }
        #expect(delegate.applicationShouldTerminate(.shared) == .terminateCancel)
        #expect(questions == 0)
        #expect(delegate.applicationShouldTerminate(.shared) == .terminateCancel)
        isInterrupting = true
        #expect(delegate.applicationShouldTerminate(.shared) == .terminateNow)
        #expect(questions == 2)
        #expect(quits == 0)

        let waiting = delegate.waiting
        gate.signal()
        await change.value
        await waiting?.value
        #expect(quits == 1)
        #expect(delegate.applicationShouldTerminate(.shared) == .terminateNow)
    }
}
