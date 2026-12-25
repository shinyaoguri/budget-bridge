import Foundation
import Observation

/// 開いている、管理するフォルダ。選び直したら、`LedgerStore` ごと新しいものに差し替える
///
/// 前のフォルダのために始めた読み取りや変更は、前の `LedgerStore` が受け取るので、新しいほうには混ざらない
/// (docs/decisions/0183)
@MainActor @Observable final class OpenedRoot {
    /// - Parameter root: まだ選んでいなければ `nil`
    typealias Open = @MainActor (_ root: URL?, _ queue: FolderChangeQueue) -> LedgerStore

    private(set) var store: LedgerStore
    /// 同じフォルダを選び直しても、前に頼んだ変更と重ならないように、差し替えずに引き継ぐ
    @ObservationIgnored private let queue = FolderChangeQueue()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let open: Open

    private static let key = "rootPath"

    /// 前に選んだフォルダを開く。読むのは `LedgerStore.refresh()` を呼んでから
    init(defaults: UserDefaults = .standard, open: Open? = nil) {
        let open = open ?? { LedgerStore(root: $0, defaults: defaults, queue: $1) }
        self.defaults = defaults
        self.open = open
        let root = defaults.string(forKey: Self.key).map { URL(filePath: $0, directoryHint: .isDirectory) }
        store = open(root, queue)
    }

    func choose(_ url: URL) async {
        defaults.set(url.path, forKey: Self.key)
        let next = open(url, queue)
        next.undoManager = store.undoManager
        store.forgetUndo()
        store = next
        // 前に頼んだ変更が残っていれば、途中の姿を読まないように待つ
        await queue.finishFolderChanges()
        await next.refresh()
    }
}
