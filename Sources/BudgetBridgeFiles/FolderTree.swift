import BudgetBridgeCore
import CryptoKit
import Foundation

/// これから作るフォルダ
public struct NewFolder: Hashable, Sendable {
    /// 画面に出るもの
    let name: String
    let children: [NewFolder]
    /// `メモ.txt` の中身。`nil` なら入れない
    let memo: Data?

    public init(_ name: String, _ children: [NewFolder] = [], memo: Data? = nil) {
        self.name = name
        self.children = children
        self.memo = memo
    }
}

/// 中身の決まったフォルダを、まとめて作る・取り消す
extension FolderWriter {
    /// 中に入れるフォルダごと作る。同じ名前があれば、何も変えずに失敗する
    ///
    /// 別の場所で組み立て、改名 1 回で置く。途中で失敗しても、一部だけができて残ることはない。
    public static func create(
        _ folder: URL, containing children: [NewFolder], memo: Data? = nil
    ) throws(FolderWriteError) {
        try coordinate(folder, options: []) { folder in
            do {
                try withTemporaryFolder(near: folder.deletingLastPathComponent()) { temporary in
                    let new = temporary.appending(component: "新規", directoryHint: .isDirectory)
                    try build(children, memo: memo, in: new)
                    guard renamex_np(new.path, folder.path, UInt32(RENAME_EXCL)) != 0 else { return }
                    throw error(for: errno, source: new)
                }
                return nil
            } catch { return reason(for: error) }
        }
    }

    /// 作ったフォルダを、中身が作ったときのままなら、ゴミ箱へ移す
    public static func discard(
        _ folder: URL, containing children: [NewFolder], memo: Data? = nil,
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        try discard(folder, trash: trash) { try holds($0, exactly: children, memo: memo) }
    }

    /// 中身ごとゴミ箱へ移す。人が中身を確かめて頼んだときだけ使う (docs/decisions/0107、0267)。
    ///
    /// 移せなければ失敗する。ゴミ箱の無い場所でも、完全な削除には切り替えない
    public static func discardWithContents(
        _ folder: URL, trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        try discard(folder, trash: trash) { _ in true }
    }

    /// 作った案件を、中身が作ったときのままなら、入れた書類を元の場所へ戻してゴミ箱へ移す
    public static func discard(
        _ folder: URL, memo: Data?, documents: [SourceDocument],
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        var files = documents.map { (name: $0.name, digest: $0.digest) }
        if let memo { files.append((Memo.fileName, SHA256.hash(data: memo))) }
        let isUnchanged = { (folder: URL) in try holds(folder, exactly: files) }
        // 戻し始める前に確かめ、取り消せないときに元の場所へ手を付けない
        if let problem = problem(with: folder, ifUnchanged: isUnchanged) { throw problem }
        try putBack(documents, from: folder, trash: trash) { () throws(FolderWriteError) in
            try discard(folder, trash: trash, ifUnchanged: isUnchanged)
        }
    }

    /// 確かめてから移すまでに何かが入れられても、ゴミ箱から戻せる。完全には消さない。
    private static func discard(
        _ folder: URL, trash: (URL) throws -> Void, ifUnchanged isUnchanged: (URL) throws -> Bool
    ) throws(FolderWriteError) {
        try coordinate(folder, options: .forDeleting) { folder in
            if let problem = problem(with: folder, ifUnchanged: isUnchanged) { return problem }
            do {
                try trash(folder)
                return nil
            } catch { return reason(for: error) }
        }
    }

    /// 取り除けない理由。作ったときのままなら `nil`
    private static func problem(
        with folder: URL, ifUnchanged isUnchanged: (URL) throws -> Bool
    ) -> FolderWriteError? {
        var found = stat()
        guard lstat(folder.path, &found) == 0 else { return error(for: errno, source: folder) }
        do { return try isUnchanged(folder) ? nil : .notEmpty } catch { return reason(for: error) }
    }

    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    private static func build(_ children: [NewFolder], memo: Data?, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try memo?.write(to: folder.appending(component: Memo.fileName))
        for child in children {
            try build(child.children, memo: child.memo, in: FolderWriter.child(of: folder, named: child.name))
        }
    }

    /// 決まったフォルダとメモだけがあり、ほかに何も無いか
    private static func holds(_ folder: URL, exactly children: [NewFolder], memo: Data?) throws -> Bool {
        guard try count(in: folder) == children.count + (memo == nil ? 0 : 1) else { return false }
        if let memo {
            let file = folder.appending(component: Memo.fileName, directoryHint: .notDirectory)
            guard type(of: file) == S_IFREG, try Data(contentsOf: file) == memo else { return false }
        }
        return try children.allSatisfy { child in
            let url = FolderWriter.child(of: folder, named: child.name)
            return try type(of: url) == S_IFDIR && holds(url, exactly: child.children, memo: child.memo)
        }
    }

    /// 決まった中身のファイルだけがあり、ほかに何も無いか
    private static func holds(_ folder: URL, exactly files: [(name: String, digest: SHA256Digest)]) throws
        -> Bool
    {
        guard try count(in: folder) == files.count else { return false }
        return try files.allSatisfy { name, digest in
            let url = folder.appending(component: name, directoryHint: .notDirectory)
            return try type(of: url) == S_IFREG && SHA256.hash(data: Data(contentsOf: url)) == digest
        }
    }

    private static func count(in folder: URL) throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            // Finder で開いただけで作られる。ゴミ箱へ移すだけなので、失うものは無い
            .count { $0 != ".DS_Store" }
    }

    /// リンクはたどらない。無ければ `nil`
    private static func type(of url: URL) -> mode_t? {
        var found = stat()
        return lstat(url.path, &found) == 0 ? found.st_mode & S_IFMT : nil
    }
}
