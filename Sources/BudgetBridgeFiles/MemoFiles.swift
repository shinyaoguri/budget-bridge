import BudgetBridgeCore
import Foundation

/// メモを保存できなかった理由。どれも、ファイルは保存する前のまま残っている
public enum MemoWriteError: Error, Hashable, Sendable {
    /// 直し始めたときと中身が違う
    case changed(MemoFile)
    case failed(FolderWriteError)
}

extension FolderScanner {
    /// 案件のメモを読む。手元に無ければ、取得を待って長く止まることがある
    public static func memo(in folder: URL) throws -> MemoFile {
        try textFile(at: folder.appending(component: Memo.fileName, directoryHint: .notDirectory))
    }

    /// 検索のためにメモを読む
    ///
    /// - Parameter fetching: `false` なら、手元に無いメモを取得せずにすぐ失敗する
    public static func memo(in folder: URL, fetching: Bool) throws -> MemoFile {
        try withFetching(fetching) {
            let found = try memo(in: folder)
            guard found == .missing else { return found }
            // フォルダが無いか、中身をまだ取得していなければ、メモが無いとは言えない
            let isDataless = try isDataless(folder)
            guard fetching || !isDataless else { throw POSIXError(.EDEADLK) }
            return .missing
        }
    }

    private static func isDataless(_ folder: URL) throws -> Bool {
        var found = stat()
        guard lstat(folder.path, &found) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return found.st_flags & UInt32(SF_DATALESS) != 0
    }

    static func textFile(at url: URL) throws -> MemoFile {
        var found = stat()
        guard lstat(url.path, &found) == 0 else {
            if errno == ENOENT { return .missing }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        // フォルダやリンクは、置き換えると別のものになる
        guard found.st_mode & S_IFMT == S_IFREG else { return .unsupported(guess: nil) }
        let data = try Data(contentsOf: url)
        if let text = String(validating: data, as: UTF8.self) { return .text(text) }
        var guess: NSString?
        let encodings: [String.Encoding] = [.utf16, .shiftJIS, .japaneseEUC]
        _ = NSString.stringEncoding(
            for: data, encodingOptions: [.suggestedEncodingsKey: encodings.map(\.rawValue)],
            convertedString: &guess, usedLossyConversion: nil)
        return .unsupported(guess: guess as String?)
    }

    /// 新しい案件に入れるメモ。書かれたままの中身を返す。置いていないか、空なら `nil`
    public static func memoTemplate(in root: URL) throws -> Data? {
        do {
            let data = try Data(contentsOf: root.appending(component: Memo.templateFileName))
            return data.isEmpty ? nil : data
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }
}

extension FolderWriter {
    /// 案件のメモを保存する。直し始めたときと中身が違えば、何も変えずに失敗する。
    ///
    /// - Parameter expected: 直し始めたときの中身。ファイルが無ければ `nil`
    public static func saveMemo(_ text: String, in folder: URL, replacing expected: String?)
        throws(MemoWriteError)
    {
        let url = folder.appending(component: Memo.fileName, directoryHint: .notDirectory)
        var failure: MemoWriteError? = .failed(.other("ほかのアプリが使用中です"))
        var refusal: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &refusal) { url in
            do {
                try replaceText(at: url, with: Data(text.utf8), expected: expected)
                failure = nil
            } catch let error as MemoWriteError {
                failure = error
            } catch {
                failure = .failed(reason(for: error))
            }
        }
        if let refusal { failure = .failed(reason(for: refusal)) }
        if let failure { throw failure }
    }

    /// 今の中身が `expected` とバイト単位で同じときだけ置き換える
    static func replaceText(at url: URL, with data: Data, expected: String?) throws {
        let folder = url.deletingLastPathComponent()
        var found = stat()
        guard lstat(folder.path, &found) == 0 else { throw MemoWriteError.failed(.sourceMissing) }

        let current = try FolderScanner.textFile(at: url)
        switch (current, expected) {
        case (.missing, nil): break
        // `==` は、文字の表し方が違うだけの文を同じとみなすので、バイトで比べる
        case (.text(let text), let expected?) where text.utf8.elementsEqual(expected.utf8): break
        default: throw MemoWriteError.changed(current)
        }

        try withTemporaryFolder(near: folder) { temporary in
            let new = temporary.appending(component: url.lastPathComponent, directoryHint: .notDirectory)
            try data.write(to: new)
            if expected == nil {
                guard renamex_np(new.path, url.path, UInt32(RENAME_EXCL)) != 0 else { return }
                if errno == EEXIST { throw MemoWriteError.changed(try FolderScanner.textFile(at: url)) }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            // `Data` の `.atomic` で書くと、Google Drive で別のファイルとして扱われるおそれがある (#13)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: new)
        }
    }

    /// 同じディスクに一時的なフォルダを作る。組み立て終えたものを、改名 1 回で置くために使う
    static func withTemporaryFolder(near folder: URL, _ body: (URL) throws -> Void) throws {
        let temporary = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try body(temporary)
    }

    /// 仕組みごとに違う形のエラーを、伝える理由にそろえる
    static func reason(for error: any Error) -> FolderWriteError {
        if let error = error as? FolderWriteError { return error }
        var current: NSError? = error as NSError
        while let error = current {
            if error.domain == NSPOSIXErrorDomain {
                switch Int32(error.code) {
                case EACCES, EPERM, EROFS: return .notPermitted
                case ENOENT: return .sourceMissing
                case EDEADLK, ETIMEDOUT: return .notDownloaded
                default: break
                }
            }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .other(error.localizedDescription, ErrorCodes(error))
    }
}
