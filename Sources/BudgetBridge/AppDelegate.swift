import AppKit

/// ウィンドウを閉じたら終了し、その前に、保存していない入力を確かめる
///
/// macOS 27 では、終了のときも `ContentView` の `dismissalConfirmationDialog` が先に確かめ、ここでは聞かない。
/// 文書が約束しているのはウィンドウを閉じるときだけなので、そうならない場合に備えて残す。
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 今開いているもの。フォルダを選び直すと替わるので、使うたびに聞く
    var store: @MainActor () -> LedgerStore? = { nil }
    var confirm: @MainActor (_ folderName: String) -> Bool = {
        DiscardAlert.run(folderName: $0, discard: "入力を捨てて終了")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        store()?.mayDiscardInput(confirm) != false ? .terminateNow : .terminateCancel
    }

    /// ウィンドウが 1 つだけのアプリは閉じると終わるが、「BudgetBridge について」などを足すと終わらなくなるので、自分で決める
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { ReceivedFiles.removeAll() }
}

/// 保存していない入力を捨ててよいか確かめる
enum DiscardAlert {
    static let title = "保存していない入力があります"

    static func message(folderName: String) -> String {
        "「\(folderName)」に入力した内容は、まだ保存していません。"
    }

    /// - Returns: 捨ててよければ `true`
    @MainActor static func run(folderName: String, discard: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message(folderName: folderName)
        // 先に足したものが Return キーの既定になる。押し間違いで入力を失わない方を先にする
        alert.addButton(withTitle: "編集を続ける")
        alert.addButton(withTitle: discard).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
