import BudgetBridgeCore
import Foundation

/// 中身の決まったフォルダを、まとめて作る・取り消す
extension FolderWriter {
    /// 中に入れるフォルダごと作る。同じ名前があれば、何も変えずに失敗する
    ///
    /// 別の場所で組み立て、改名 1 回で置く。途中で失敗しても、一部だけができて残ることはない。
    public static func create(_ folder: URL, containing children: [FolderNode]) throws(FolderWriteError) {
        try coordinate(folder, options: []) { folder in
            do {
                try withTemporaryFolder(near: folder.deletingLastPathComponent()) { temporary in
                    let new = temporary.appending(component: "新規", directoryHint: .isDirectory)
                    try build(children, in: new)
                    guard renamex_np(new.path, folder.path, UInt32(RENAME_EXCL)) != 0 else { return }
                    throw error(for: errno, source: new)
                }
                return nil
            } catch { return reason(for: error) }
        }
    }

    /// 作ったフォルダを、中身が作ったときのままなら、ゴミ箱へ移す。
    ///
    /// 確かめてから移すまでに何かが入れられても、ゴミ箱から戻せる。完全には消さない。
    public static func discard(
        _ folder: URL, containing children: [FolderNode],
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        try coordinate(folder, options: .forDeleting) { folder in
            var found = stat()
            guard lstat(folder.path, &found) == 0 else { return error(for: errno, source: folder) }
            do {
                guard try holds(folder, exactly: children) else { return .notEmpty }
                try trash(folder)
                return nil
            } catch { return reason(for: error) }
        }
    }

    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    private static func build(_ children: [FolderNode], in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for node in children { try build(node.folders, in: child(of: folder, named: node.name)) }
    }

    /// 決まったフォルダだけがあり、ほかに何も無いか
    private static func holds(_ folder: URL, exactly children: [FolderNode]) throws -> Bool {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            // Finder で開いただけで作られる。ゴミ箱へ移すだけなので、失うものは無い
            .filter { $0 != ".DS_Store" }
        let expected = children.map { (url: child(of: folder, named: $0.name), node: $0) }
        guard names.count == expected.count else { return false }
        return try expected.allSatisfy { url, node in
            var found = stat()
            guard lstat(url.path, &found) == 0, found.st_mode & S_IFMT == S_IFDIR else { return false }
            return try holds(url, exactly: node.folders)
        }
    }
}
