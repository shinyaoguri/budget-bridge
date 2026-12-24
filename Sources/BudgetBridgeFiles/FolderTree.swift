import BudgetBridgeCore
import CryptoKit
import Foundation

/// これから作るフォルダか、中身の決まったファイル
public enum NewItem: Hashable, Sendable {
    /// 名前は、画面に出るもの
    case folder(String, [NewItem] = [])
    case file(String, Data)

    fileprivate func url(in folder: URL) -> URL {
        switch self {
        case .folder(let name, _): FolderWriter.child(of: folder, named: name)
        case .file(let name, _): folder.appending(component: name, directoryHint: .notDirectory)
        }
    }
}

/// 中身の決まったフォルダを、まとめて作る・取り消す
extension FolderWriter {
    /// 中に入れるフォルダとファイルごと作る。同じ名前があれば、何も変えずに失敗する
    ///
    /// 別の場所で組み立て、改名 1 回で置く。途中で失敗しても、一部だけができて残ることはない。
    public static func create(_ folder: URL, containing children: [NewItem]) throws(FolderWriteError) {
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

    /// 作ったフォルダを、中身が作ったときのままなら、ゴミ箱へ移す
    public static func discard(
        _ folder: URL, containing children: [NewItem],
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        try discard(folder, trash: trash) { try holds($0, exactly: children) }
    }

    /// 書類を入れて作った案件を、中身が作ったときのままなら、書類を元の場所へ戻してゴミ箱へ移す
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

    private static func build(_ children: [NewItem], in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for item in children {
            let url = item.url(in: folder)
            switch item {
            case .folder(_, let children): try build(children, in: url)
            case .file(_, let data): try data.write(to: url, options: .withoutOverwriting)
            }
        }
    }

    /// 決まったフォルダとファイルだけがあり、ほかに何も無いか
    private static func holds(_ folder: URL, exactly children: [NewItem]) throws -> Bool {
        guard try count(in: folder) == children.count else { return false }
        return try children.allSatisfy { item in
            let url = item.url(in: folder)
            return switch item {
            case .folder(_, let children): try type(of: url) == S_IFDIR && holds(url, exactly: children)
            case .file(_, let data): try type(of: url) == S_IFREG && Data(contentsOf: url) == data
            }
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
