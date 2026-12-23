import BudgetBridgeCore
import CryptoKit
import Foundation

/// すでにある案件に、書類の写しを足す・取り消す
extension FolderWriter {
    /// 書類の写しを 1 つ足す。名前が重なれば番号を付け、すでにあるものには触れない
    ///
    /// - Returns: 足した写し。名前は、実際に付けたもの
    public static func add(
        _ document: SourceDocument, to folder: URL
    ) throws(FolderWriteError) -> SourceDocument {
        var added = document
        try coordinate(folder, options: []) { folder in
            var found = stat()
            guard lstat(folder.path, &found) == 0 else { return error(for: errno, source: folder) }
            do {
                var taken = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                try withTemporaryFolder(near: folder) { temporary in
                    let copy = temporary.appending(component: document.name, directoryHint: .notDirectory)
                    do throws(DocumentProblem) { try document.copy(into: temporary) } catch {
                        throw FolderWriteError.document(name: document.name, error)
                    }
                    if let existing = try twin(of: copy, digest: document.digest, among: taken, in: folder) {
                        throw FolderWriteError.alreadyInside(name: document.name, existing: existing)
                    }
                    while true {
                        added.name = DocumentName.unique([document.name], besides: taken)[0]
                        let place = folder.appending(component: added.name, directoryHint: .notDirectory)
                        if renamex_np(copy.path, place.path, UInt32(RENAME_EXCL)) == 0 { return }
                        let code = errno
                        // 調べた後に、同じ名前のものが入れられた
                        guard code == EEXIST, !taken.contains(added.name) else {
                            throw error(for: code, source: copy)
                        }
                        taken.append(added.name)
                    }
                }
                return nil
            } catch { return reason(for: error) }
        }
        return added
    }

    /// 足した写しを、足したときのままなら、ゴミ箱へ移す。ほかのものには触れない
    public static func discard(
        _ document: SourceDocument, from folder: URL, trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        let copy = folder.appending(component: document.name, directoryHint: .notDirectory)
        try coordinate(copy, options: .forDeleting) { copy in
            var found = stat()
            guard lstat(copy.path, &found) == 0 else { return error(for: errno, source: copy) }
            do {
                guard found.st_mode & S_IFMT == S_IFREG,
                    try SHA256.hash(data: Data(contentsOf: copy)) == document.digest
                else { return .document(name: document.name, .changed) }
                try trash(copy)
                return nil
            } catch { return reason(for: error) }
        }
    }

    /// 同じ中身のファイルの名前
    ///
    /// 大きさが同じものだけを読む。まだ Mac に無い書類を、比べるためだけに取得しないようにする。
    private static func twin(
        of copy: URL, digest: SHA256Digest, among names: [String], in folder: URL
    ) throws -> String? {
        var new = stat()
        guard lstat(copy.path, &new) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        for name in names.sorted() {
            let file = folder.appending(component: name, directoryHint: .notDirectory)
            var found = stat()
            guard lstat(file.path, &found) == 0, found.st_mode & S_IFMT == S_IFREG,
                found.st_size == new.st_size
            else { continue }
            let data: Data
            do { data = try Data(contentsOf: file) } catch {
                throw FolderWriteError.document(name: name, SourceDocument.problem(for: error))
            }
            if SHA256.hash(data: data) == digest { return name }
        }
        return nil
    }
}
