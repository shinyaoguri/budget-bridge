import Foundation
import Testing

@testable import BudgetBridge

@MainActor @Suite struct AppUpdateTests {
    @Test("準備ができるまで、何も知らせず、更新も始めない")
    func nothingReady() {
        let update = AppUpdate()
        #expect(update.ready == nil)
        #expect(!update.canCheck)
        update.install()
        #expect(update.ready == nil)
    }

    @Test("準備ができたら版を知らせる。終了を取り消しても知らせは残り、もう一度更新できる")
    func installAgainAfterCancel() {
        let update = AppUpdate()
        var installs = 0
        update.prepare(AppUpdate.Ready(version: "0.2.0", page: nil) { installs += 1 })
        #expect(update.ready?.version == "0.2.0")
        #expect(installs == 0)

        update.install()
        // 終了を取り消すと、アプリはそのまま動き続ける
        #expect(update.ready?.version == "0.2.0")
        update.install()
        #expect(installs == 2)
    }

    @Test("リリースした版だけが更新を使う", arguments: ["0.0.1", "0.1.0", "1.0.0", "0.10.0"])
    func released(version: String) {
        #expect(AppUpdate.isEnabled(version: version))
    }

    @Test(
        "手元で組み立てたものと、版が読めないものは更新を使わない",
        arguments: [nil, "", "0.0.0", "1", "1.0", "1..0", "1.0.0-beta", "一.0.0"])
    func notReleased(version: String?) {
        #expect(!AppUpdate.isEnabled(version: version))
    }

    @Test("更新を使わないアプリでは、確認を始めない")
    func updaterStaysOff() {
        let updater = Updater()
        updater.start(version: "0.0.0")
        updater.check()
        #expect(!updater.update.canCheck)
    }
}
