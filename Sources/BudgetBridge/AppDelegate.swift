import AppKit
import BudgetBridgeCore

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

    /// 取引の名前に入った金額を隠すか
    var amounts: @MainActor () -> AmountDisplay = { .hidden }

    /// 変更が終わるのを待たずに終了してよいか
    var confirmInterruption: @MainActor () -> Bool = { InterruptionAlert.run() }
    var quit: @MainActor () -> Void = { NSApplication.shared.terminate(nil) }
    /// 変更が終わったら終了するために待っているもの
    private(set) var waiting: Task<Void, Never>?

    /// フォルダの変更の途中なら、終わってから終了する。途中で終わると、書類が 2 つの取引に分かれて残ることがある。
    ///
    /// 取得を待って長く止まることがあるので、待っている間にもう一度頼まれたら、待たずに終了するかを聞く。
    /// `.terminateLater` は使わない。更新の仕組みから頼まれたときに、待っている変更まで止まるおそれがある
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let store = store(), store.isChangingFolders {
            if waiting != nil, confirmInterruption() { return .terminateNow }
            if waiting == nil {
                waiting = Task {
                    await store.finishFolderChanges()
                    waiting = nil
                    quit()
                }
            }
            return .terminateCancel
        }
        return store()?.mayDiscardInput({ confirm(amounts().hiding(in: $0)) }) != false
            ? .terminateNow : .terminateCancel
    }

    /// ウィンドウが 1 つだけのアプリは閉じると終わるが、「BudgetBridge について」などを足すと終わらなくなるので、自分で決める
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { ReceivedFiles.removeAll() }
}

/// フォルダの変更が終わる前に、終了してよいか確かめる
enum InterruptionAlert {
    /// - Returns: 待たずに終了してよければ `true`
    @MainActor static func run() -> Bool {
        let alert = NSAlert()
        alert.messageText = "フォルダを変更しています"
        alert.informativeText = "終わったら、自動で終了します。今すぐ終了すると、変更が途中のまま残ることがあります。"
        alert.addButton(withTitle: "終わるまで待つ")
        alert.addButton(withTitle: "今すぐ終了").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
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
