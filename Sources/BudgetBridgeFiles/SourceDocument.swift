import CryptoKit
import Foundation

/// 書類を案件に入れられない理由
public enum DocumentProblem: Error, Hashable, Sendable {
    case isFolder
    case missing
    case notPermitted
    /// 手元に無く、取得もできない
    case notDownloaded
    /// 画面で確かめた後に、中身が変わった
    case changed
    case other(String)
}

/// 案件に写しを入れる書類
public struct SourceDocument: Hashable, Sendable {
    /// 元の書類。読むだけで、変えない
    public let source: URL
    /// 確かめたときの中身。写すときと取り消すときに、同じ中身かを見分ける
    public let digest: SHA256Digest
    /// 案件の中での、ディスク上の名前
    public var name: String

    /// 書類を読む。手元に無ければ、取得を待って長く止まることがある
    public static func read(_ url: URL) throws(DocumentProblem) -> (document: SourceDocument, data: Data) {
        do {
            // エイリアスやリンクを写しても、中身は入らない
            let source = try URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
            let data = try contents(of: source)
            let document = SourceDocument(
                source: source, digest: SHA256.hash(data: data), name: source.lastPathComponent)
            return (document, data)
        } catch { throw problem(for: error) }
    }

    /// 確かめたときと同じ中身なら、フォルダの中に写す
    func copy(into folder: URL) throws(DocumentProblem) {
        do {
            let data = try Self.contents(of: source)
            guard SHA256.hash(data: data) == digest else { throw DocumentProblem.changed }
            let copy = folder.appending(component: name, directoryHint: .notDirectory)
            try data.write(to: copy, options: .withoutOverwriting)
            keepQuarantine(on: copy)
            let modified = try? FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate]
            if let modified {
                try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: copy.path)
            }
        } catch { throw Self.problem(for: error) }
    }

    /// ダウンロードしたものだという印を引き継ぐ。落とすと、開くときの macOS の確認が出なくなる。
    ///
    /// ほかの属性は写さない。Google Drive が項目を見分ける印まで写ると、元と混同されるおそれがある
    private func keepQuarantine(on copy: URL) {
        let key = "com.apple.quarantine"
        var value = [UInt8](repeating: 0, count: 1024)
        let length = getxattr(source.path, key, &value, value.count, 0, 0)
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

    private static func problem(for error: any Error) -> DocumentProblem {
        if let error = error as? DocumentProblem { return error }
        return switch FolderWriter.reason(for: error) {
        case .sourceMissing: .missing
        case .notPermitted: .notPermitted
        case .notDownloaded: .notDownloaded
        default: .other(error.localizedDescription)
        }
    }
}
