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
    case other(String)
}

/// 実際のフォルダを変更する、ただ 1 つの場所 (docs/decisions/0012)。
///
/// 上書きも削除もしない。終わるまで戻らないので、画面のスレッドから呼ばない。
public enum FolderWriter {
    /// 同じ場所で、画面に出る名前だけを変えたときの場所。Finder で `/` と見える文字は、ディスク上では `:` にする
    public static func renamed(_ folder: URL, to name: String) -> URL {
        folder.deletingLastPathComponent().appending(
            component: name.replacingOccurrences(of: "/", with: ":"), directoryHint: .isDirectory)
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
