import BudgetBridgeCore
import CryptoKit
import Foundation

/// 書類を案件に入れられない理由
public enum DocumentProblem: Error, Hashable, Sendable {
    case isFolder
    /// Google ドキュメントなど、本体が Google Drive にあり、ファイルは本体を指すだけのもの
    case isGoogleFile
    case missing
    case notPermitted
    /// 手元に無く、取得もできない
    case notDownloaded
    /// 画面で確かめた後に、中身が変わった
    case changed
    /// 画面に出す文と、分かっていればエラーの番号
    case other(String, ErrorCodes? = nil)
}

/// 案件に入れる書類
public struct SourceDocument: Hashable, Sendable {
    /// 元の書類
    public let source: URL
    /// 確かめたときの中身。入れるときと取り消すときに、同じ中身かを見分ける
    public let digest: SHA256Digest
    /// 案件の中での、ディスク上の名前
    public var name: String
    /// 案件に入れたら、元の書類を片付けるか。`false` なら写しを入れるだけで、元に触れない
    public let isMovable: Bool
    /// 元の書類を片付けたか。取り消すときは、元の場所へ戻す
    public internal(set) var isMoved = false

    /// 移すつもりだったが、元の場所にも残っている
    public var isLeftBehind: Bool { isMovable && !isMoved }

    /// 書類を読む。手元に無ければ、取得を待って長く止まることがある
    ///
    /// - Parameter keepsOriginal: 元の書類に触れない。リンクの先と、ほかのアプリが管理しているものは、常に触れない
    public static func read(
        _ url: URL, keepsOriginal: Bool = false
    ) throws(DocumentProblem) -> (document: SourceDocument, data: Data) {
        do {
            // エイリアスやリンクのままでは、中身が入らない
            let source = try URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
            // 写しには中身が無く、元を片付けると本体がゴミ箱へ移る
            guard !isGoogleFile(source) else { throw DocumentProblem.isGoogleFile }
            let data = try contents(of: source)
            // 人が落としたのはリンクで、指している先を動かすとは思っていない
            let isLink = try url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile ?? false
            let document = SourceDocument(
                source: source, digest: SHA256.hash(data: data), name: source.lastPathComponent,
                isMovable: !keepsOriginal && !isLink && !isManagedByApp(source))
            return (document, data)
        } catch { throw problem(for: error) }
    }

    /// 本体が Google Drive にあるファイルか。中身を読めないことも、本体の番号だけが読めることもあるので、名前で見分ける
    private static func isGoogleFile(_ file: URL) -> Bool {
        googleExtensions.contains(file.pathExtension.lowercased())
    }

    private static let googleExtensions: Set<String> = [
        "gdoc", "gsheet", "gslides", "gform", "gdraw", "gmap", "gsite", "gscript", "gtable", "gjam", "gvid",
        "glink",
    ]

    /// まだ手元に無い書類を取得する。取得を待って長く止まることがある。手元にあれば、中身を読まずにすぐ戻る
    public static func fetch(_ url: URL) throws(DocumentProblem) {
        do {
            var found = stat()
            guard stat(url.path, &found) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let isMissingContents = found.st_flags & UInt32(SF_DATALESS) != 0
            // 一部だけを読むと、その分しか取得されないことがある
            if isMissingContents, found.st_mode & S_IFMT == S_IFREG { _ = try Data(contentsOf: url) }
        } catch { throw problem(for: error) }
    }

    /// ほかのアプリが自分のために置いているファイルか
    ///
    /// メッセージの添付や写真ライブラリの中身は、元の場所を渡されることがある。片付けると、そのアプリから消える。
    static func isManagedByApp(_ file: URL, library: URL = .libraryDirectory) -> Bool {
        let folders = sequence(first: file.resolvingSymlinksInPath().deletingLastPathComponent()) {
            $0.path == "/" ? nil : $0.deletingLastPathComponent()
        }
        let library = library.resolvingSymlinksInPath().path
        for folder in folders {
            // Google Drive や iCloud Drive は `ライブラリ` の中にあるが、人が置いたもの
            if folder.deletingLastPathComponent().path == library {
                return !["CloudStorage", "Mobile Documents"].contains(folder.lastPathComponent)
            }
            if folder.path == library { return true }
            if (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
        }
        return false
    }

    /// 確かめたときと同じ中身なら、フォルダの中に写す
    func copy(into folder: URL) throws(DocumentProblem) {
        try copy(source, to: folder.appending(component: name, directoryHint: .notDirectory))
    }

    /// 確かめたときと同じ中身なら写す。元の場所へ戻すときは、案件の中のものから写す
    func copy(_ file: URL, to copy: URL) throws(DocumentProblem) {
        do {
            let data = try Self.contents(of: file)
            guard SHA256.hash(data: data) == digest else { throw DocumentProblem.changed }
            try data.write(to: copy, options: .withoutOverwriting)
            Self.keepQuarantine(of: file, on: copy)
            let modified = try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]
            if let modified {
                try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: copy.path)
            }
        } catch { throw Self.problem(for: error) }
    }

    /// ダウンロードしたものだという印を引き継ぐ。落とすと、開くときの macOS の確認が出なくなる。
    ///
    /// ほかの属性は写さない。Google Drive が項目を見分ける印まで写ると、元と混同されるおそれがある
    private static func keepQuarantine(of file: URL, on copy: URL) {
        let key = "com.apple.quarantine"
        var value = [UInt8](repeating: 0, count: 1024)
        let length = getxattr(file.path, key, &value, value.count, 0, 0)
        if length > 0 { setxattr(copy.path, key, value, length, 0, 0) }
    }

    private static func contents(of url: URL) throws -> Data {
        var found = stat()
        guard stat(url.path, &found) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        switch found.st_mode & S_IFMT {
        case S_IFREG: return try Data(contentsOf: url)
        case S_IFDIR: throw DocumentProblem.isFolder
        default: throw DocumentProblem.other("普通のファイルではありません")
        }
    }

    static func problem(for error: any Error) -> DocumentProblem {
        if let error = error as? DocumentProblem { return error }
        return switch FolderWriter.reason(for: error) {
        case .sourceMissing: .missing
        case .notPermitted: .notPermitted
        case .notDownloaded: .notDownloaded
        case .other(let reason, let codes): .other(reason, codes)
        default: .other(error.localizedDescription)
        }
    }
}
