import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation

/// フォルダとメモの変更を、頼まれた順に 1 つずつ行う。ディスク上のものを変えるときは、必ずここを通す
@MainActor final class FolderChangeQueue {
    /// まだ終わっていない、フォルダの変更の数。途中の姿を読まないために使う
    private(set) var pending = 0
    /// フォルダの変更を頼まれた回数。変更より前に始めた読み取りの結果を捨てるために使う
    private(set) var requested = 0
    private var last: Task<Void, Never>?

    /// 変更を、前に頼まれたものの後ろに並べる
    ///
    /// - Parameters:
    ///   - format: 今のフォルダの形式。知らない形式なら、並べずに断る
    ///   - changesFolders: 終わるまで読み直しを待たせるか。中身だけを変えるなら `false`
    ///   - body: 行うこと。取得を待って長く止まることがあるので、専用のスレッドで行う
    ///   - finish: 終わったら、読み直しやほかの変更が割り込む前に行うこと
    func add<Value: Sendable, Output: Sendable>(
        in format: LedgerFormat, changesFolders: Bool = true,
        _ body: @escaping @Sendable () throws -> Value,
        finish: @escaping @MainActor (Result<Value, any Error>) -> Output
    ) throws(ChangeRefusal) -> Task<Output, Never> {
        if let message = format.message { throw ChangeRefusal(message: message) }
        if changesFolders {
            requested += 1
            pending += 1
        }
        let previous = last
        let task = Task {
            await previous?.value
            let result = await onOwnThread(body)
            if changesFolders { pending -= 1 }
            return finish(result)
        }
        last = Task { _ = await task.value }
        return task
    }

    /// 並んでいるフォルダの変更が、すべて終わるまで待つ
    func finishFolderChanges() async {
        while pending > 0 { await last?.value }
    }
}
