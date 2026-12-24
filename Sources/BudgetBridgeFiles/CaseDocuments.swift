import BudgetBridgeCore
import CryptoKit
import Foundation

/// すでにある案件に、書類を足す・取り消す
extension FolderWriter {
    /// 書類を 1 つ足し、元の書類を片付ける。名前が重なれば番号を付け、すでにあるものには触れない
    ///
    /// - Returns: 足した書類。名前と、元を片付けたかは、実際に行ったとおり
    public static func add(
        _ document: SourceDocument, to folder: URL, trash: (URL) throws -> Void = moveToTrash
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
        return clearingOriginal(of: added, trash: trash)
    }

    /// 足した書類を、足したときのままなら、元の場所へ戻す。元を片付けていなければ、ゴミ箱へ移すだけにする
    public static func discard(
        _ document: SourceDocument, from folder: URL, trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        let copy = folder.appending(component: document.name, directoryHint: .notDirectory)
        if let problem = problem(with: copy, as: document) { throw problem }
        try putBack([document], from: folder, trash: trash) { () throws(FolderWriteError) in
            try discard(copy, as: document, trash: trash)
        }
    }

    /// 案件に入れ終えた書類の、元を片付ける
    ///
    /// 書類は案件に入っているので、片付けられなくても失敗にはしない。確かめた後に変わっていれば残す。
    static func clearingOriginal(
        of document: SourceDocument, trash: (URL) throws -> Void
    ) -> SourceDocument {
        var document = document
        document.isMoved =
            document.isMovable && (try? discard(document.source, as: document, trash: trash)) != nil
        return document
    }

    /// 片付けた書類を元の場所へ戻してから、案件の側を取り除く。どちらかができなければ、戻した分を片付ける
    ///
    /// ゴミ箱の中のものは使わない。空にした後でも戻せるようにする。
    ///
    /// - Parameter remove: 案件の側を取り除く
    static func putBack(
        _ documents: [SourceDocument], from folder: URL, trash: (URL) throws -> Void,
        thenRemove remove: () throws(FolderWriteError) -> Void
    ) throws(FolderWriteError) {
        let moved = documents.filter(\.isMoved)
        for document in moved {
            if let problem = problem(withPlaceOf: document) { throw problem }
        }
        var restored: [SourceDocument] = []
        do throws(FolderWriteError) {
            for document in moved {
                try putBack(document, from: folder)
                restored.append(document)
            }
            try remove()
        } catch {
            // 片付けられなくても、同じ書類が両方に残るだけで、失うものは無い
            for document in restored { try? discard(document.source, as: document, trash: trash) }
            throw error
        }
    }

    private static func putBack(_ document: SourceDocument, from folder: URL) throws(FolderWriteError) {
        let inside = folder.appending(component: document.name, directoryHint: .notDirectory)
        try coordinate(document.source, options: []) { source in
            do {
                try withTemporaryFolder(near: source.deletingLastPathComponent()) { temporary in
                    let copy = temporary.appending(
                        component: source.lastPathComponent, directoryHint: .notDirectory)
                    do throws(DocumentProblem) { try document.copy(inside, to: copy) } catch {
                        throw FolderWriteError.document(name: document.name, error)
                    }
                    guard renamex_np(copy.path, source.path, UInt32(RENAME_EXCL)) != 0 else { return }
                    let code = errno
                    throw problem(withPlaceOf: document) ?? error(for: code, source: copy)
                }
                return nil
            } catch { return reason(for: error) }
        }
    }

    /// 元の場所へ戻せない理由。戻せそうなら `nil`
    private static func problem(withPlaceOf document: SourceDocument) -> FolderWriteError? {
        var found = stat()
        let name = document.source.lastPathComponent
        if lstat(document.source.path, &found) == 0 { return .originalPlaceTaken(name: name) }
        let parent = document.source.deletingLastPathComponent().path
        return lstat(parent, &found) == 0 ? nil : .originalPlaceMissing(name: name)
    }

    /// 書類のファイルを、確かめたときのままなら、ゴミ箱へ移す
    private static func discard(
        _ file: URL, as document: SourceDocument, trash: (URL) throws -> Void
    ) throws(FolderWriteError) {
        try coordinate(file, options: .forDeleting) { file in
            if let problem = problem(with: file, as: document) { return problem }
            do {
                try trash(file)
                return nil
            } catch { return reason(for: error) }
        }
    }

    /// 確かめたときの書類とみなせない理由。同じなら `nil`
    private static func problem(with file: URL, as document: SourceDocument) -> FolderWriteError? {
        var found = stat()
        guard lstat(file.path, &found) == 0 else { return error(for: errno, source: file) }
        do {
            guard found.st_mode & S_IFMT == S_IFREG,
                try SHA256.hash(data: Data(contentsOf: file)) == document.digest
            else { return .document(name: document.name, .changed) }
            return nil
        } catch { return reason(for: error) }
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
