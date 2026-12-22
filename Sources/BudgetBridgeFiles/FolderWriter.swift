import Foundation

/// フォルダを変更できなかった理由。どれも、変更する前の状態のまま残っている。
public enum FolderWriteError: Error, Hashable, Sendable {
    /// 移動先に同じ名前がある
    case nameTaken
    /// 変更するフォルダが見つからない
    case sourceMissing
    /// 移動先のフォルダが見つからない
    case destinationMissing
    case notPermitted
    /// 手元に無く、取得もできない
    case notDownloaded
    case nameTooLong
    /// 中に何かある
    case notEmpty
    case other(String)
}

/// 実際のフォルダを変更する、ただ 1 つの場所 (docs/decisions/0012)。
///
/// 上書きはせず、中に何かあるフォルダは消さない。終わるまで戻らないので、画面のスレッドから呼ばない。
public enum FolderWriter {
    /// 同じ場所で、画面に出る名前だけを変えたときの場所。Finder で `/` と見える文字は、ディスク上では `:` にする
    public static func renamed(_ folder: URL, to name: String) -> URL {
        child(of: folder.deletingLastPathComponent(), named: name)
    }

    /// フォルダの中の、画面に出る名前がこれになる場所
    public static func child(of folder: URL, named name: String) -> URL {
        folder.appending(
            component: name.replacingOccurrences(of: "/", with: ":"), directoryHint: .isDirectory)
    }

    /// 空のフォルダを作る。同じ名前があれば、何も変えずに失敗する
    public static func create(_ folder: URL) throws(FolderWriteError) {
        try coordinate(folder, options: []) { folder in
            // 途中の階層は作らない。段階のフォルダが無ければ失敗させる
            guard mkdir(folder.path, 0o777) != 0 else { return nil }
            return errno == ENOENT ? .destinationMissing : error(for: errno, source: folder)
        }
    }

    /// 作ったフォルダを、空のときだけ取り除く。
    ///
    /// 空かどうかは調べずに OS に任せる。調べてから消すと、その間に入れられた書類を失いうる。
    public static func removeEmpty(_ folder: URL) throws(FolderWriteError) {
        try coordinate(folder, options: .forDeleting) { folder in
            guard rmdir(folder.path) != 0 else { return nil }
            return errno == ENOTEMPTY || errno == EEXIST ? .notEmpty : error(for: errno, source: folder)
        }
    }

    /// Google Drive などの同期と順番をそろえて、1 つのフォルダを変更する
    ///
    /// - Parameter body: できなければ、その理由を返す
    private static func coordinate(
        _ folder: URL, options: NSFileCoordinator.WritingOptions, _ body: (URL) -> FolderWriteError?
    ) throws(FolderWriteError) {
        var failure: FolderWriteError? = .other("ほかのアプリが使用中です")
        var refusal: NSError?
        NSFileCoordinator().coordinate(writingItemAt: folder, options: options, error: &refusal) {
            failure = body($0)
        }
        if let refusal { failure = .other(refusal.localizedDescription) }
        if let failure { throw failure }
    }

    /// フォルダを移す・改名する。移動先に同じ名前があれば、何も変えずに失敗する。
    ///
    /// 改名 1 回で済ませるので、途中で止まって半端に残ることがない。
    public static func move(_ source: URL, to destination: URL) throws(FolderWriteError) {
        var outcome: Result<Void, FolderWriteError>?
        var refusal: NSError?
        // Google Drive などの同期と順番をそろえる
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(
            writingItemAt: source, options: .forMoving, writingItemAt: destination, options: [],
            error: &refusal
        ) { source, destination in
            // 有無を調べてから移すと、その間に作られたものを上書きしうる。調べるのも移すのも OS に任せる
            if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                coordinator.item(at: source, didMoveTo: destination)
                outcome = .success(())
            } else {
                outcome = .failure(error(for: errno, source: source))
            }
        }
        if let outcome { return try outcome.get() }
        throw .other(refusal?.localizedDescription ?? "ほかのアプリが使用中です")
    }

    private static func error(for code: Int32, source: URL) -> FolderWriteError {
        switch code {
        case EEXIST, ENOTEMPTY: return .nameTaken
        case ENOENT:
            var found = stat()
            return lstat(source.path, &found) == 0 ? .destinationMissing : .sourceMissing
        case EACCES, EPERM, EROFS: return .notPermitted
        case EDEADLK: return .notDownloaded
        case ENAMETOOLONG: return .nameTooLong
        default: return .other(String(cString: strerror(code)))
        }
    }
}
