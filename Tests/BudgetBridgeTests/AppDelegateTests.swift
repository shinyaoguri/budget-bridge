import AppKit
import Testing

@testable import BudgetBridge

@MainActor @Suite struct AppDelegateTests {
    @Test("最後のウィンドウを閉じたら終了する")
    func closingLastWindow() {
        #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(.shared))
    }
}
