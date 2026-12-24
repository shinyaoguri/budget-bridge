import Foundation

/// 取り消しの記録。ウィンドウの記録先に、このアプリの操作だけを足し引きする
@MainActor final class UndoHistory {
    /// 1 回で取り消すもの
    final class Entry {
        /// 取り消すときに行うこと。実際に行えた分が決まったら、置き換える
        var undo: @MainActor () -> Void
        fileprivate init(_ undo: @escaping @MainActor () -> Void) { self.undo = undo }
    }

    /// ウィンドウが持つものを使う
    weak var manager: UndoManager?
    /// `UndoManager` は相手を持ち続けないので、ここで持つ
    private var entries: [Entry] = []

    /// - Parameters:
    ///   - name: 「取り消す」のメニューに出す名前
    ///   - undo: 取り消すときに行うこと。この中で足したものは「やり直す」になる
    @discardableResult
    func add(named name: String, _ undo: @escaping @MainActor () -> Void) -> Entry {
        let entry = Entry(undo)
        entries.append(entry)
        manager?.registerUndo(withTarget: entry) { entry in
            MainActor.assumeIsolated { entry.undo() }
        }
        manager?.setActionName(name)
        return entry
    }

    func remove(_ entry: Entry) {
        manager?.removeAllActions(withTarget: entry)
        entries.removeAll { $0 === entry }
    }

    func removeAll() {
        for entry in entries { manager?.removeAllActions(withTarget: entry) }
        entries = []
    }
}
