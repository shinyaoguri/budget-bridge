import BudgetBridgeCore
import CryptoKit
import Foundation

/// 案件を 1 つにまとめた記録。元の 2 つに分けるときに使う
public struct MergedCase: Hashable, Sendable {
    /// 1 つにできず、別のファイルとしてまとめる先に入れたメモの、ディスク上の名前
    public let separateMemo: String?
    fileprivate let steps: [FolderStep]
    /// まとめた直後の、まとめる先の中。確かめられなかったら `nil`
    fileprivate let contents: CaseContents?
}

/// 案件の中が変わったかを見分けるもの。書類は、読むと取得が起きるので、大きさと更新日時だけを見る
private struct CaseContents: Hashable, Sendable {
    struct Stamp: Hashable {
        let size: Int64
        /// 同期の仕組みによって細かさが違うので、秒までにする
        let modified: Int
    }

    /// フォルダなど、普通のファイルでないものは `nil`
    let files: [String: Stamp?]
    let memo: MemoFile

    init(of folder: URL) throws {
        var files: [String: Stamp?] = [:]
        for name in try FolderWriter.names(in: folder) where name != Memo.fileName {
            files.updateValue(try FolderWriter.stamp(of: FolderWriter.file(name, in: folder)), forKey: name)
        }
        self.files = files
        memo = try FolderScanner.memo(in: folder)
    }
}

/// 案件の中身を、すでにある別の案件へまとめる・取り消す (docs/decisions/0151)
extension FolderWriter {
    /// 中身をすべて `target` へ移し終えてから、元の案件をゴミ箱へ移す。途中でできなくなったら、すべて元に戻す
    ///
    /// 同じ中身の書類は移さず、名前だけが同じなら番号を付ける。
    public static func merge(
        _ source: URL, into target: URL, move: (_ source: URL, _ destination: URL) throws -> Void = move,
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) -> MergedCase {
        do {
            let (steps, separateMemo) = try mergingSteps(from: source, into: target)
            try perform(steps, move: move, trash: trash)
            return MergedCase(
                separateMemo: separateMemo, steps: steps, contents: try? CaseContents(of: target))
        } catch { throw reason(for: error) }
    }

    /// まとめた案件を、元の 2 つに分ける。まとめた後に中が変わっていれば、何も変えずに失敗する
    ///
    /// ゴミ箱の中のものは使わない。空にした後でも分けられる。
    public static func separate(
        _ merged: MergedCase, from target: URL,
        move: (_ source: URL, _ destination: URL) throws -> Void = move,
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        do {
            guard try CaseContents(of: target) == merged.contents else { throw FolderWriteError.notEmpty }
            try perform(merged.steps.reversed().map(\.reversed), move: move, trash: trash)
        } catch { throw reason(for: error) }
    }

    /// 書類、メモ、元のフォルダの順に行う
    private static func mergingSteps(
        from source: URL, into target: URL
    ) throws -> (steps: [FolderStep], separateMemo: String?) {
        // 同じフォルダだと、どの書類も「すでにある」とみなして、フォルダごとゴミ箱へ移してしまう
        guard try identity(of: source) != identity(of: target) else {
            throw FolderWriteError.other("同じ案件です")
        }
        var documents = try names(in: source).sorted()
        var memoSteps: [FolderStep] = []
        /// 1 つにしたので、元の案件に残しておくメモ
        var mergedMemo: Data?
        if let index = documents.firstIndex(of: Memo.fileName) {
            switch (try FolderScanner.memo(in: source), try FolderScanner.memo(in: target)) {
            case (_, .missing):
                memoSteps = [.rename(file(Memo.fileName, in: source), to: file(Memo.fileName, in: target))]
                documents.remove(at: index)
            case (.text(let text), .text(let old)):
                let new = Memo(text: old).appending(Memo(text: text)).text
                if !new.utf8.elementsEqual(old.utf8) {
                    memoSteps = [.writeMemo(in: target, from: old, to: new)]
                }
                mergedMemo = Data(text.utf8)
                documents.remove(at: index)
            default: break  // どちらかを読めないので、書き換えずに、書類として並べて置く
            }
        }

        let existing = try names(in: target)
        var taken = existing
        /// まとめる先に入っているか、これから入るもの。`url` は今の場所
        var inside: [(url: URL, place: URL, size: Int64)] = []
        for name in existing.sorted() where name != Memo.fileName {
            let url = file(name, in: target)
            if let size = try stamp(of: url)?.size { inside.append((url, url, size)) }
        }
        var renames: [FolderStep] = []
        var twins: [SourceDocument] = []
        var separateMemo: String?
        for name in documents {
            let url = file(name, in: source)
            let size = try stamp(of: url)?.size
            // 大きさが同じものだけを読む。比べるためだけに取得しないようにする。
            // 空のファイルは、どれも同じ中身に見えるだけで、同じ書類とは言えない
            let similar = size == 0 ? [] : inside.filter { $0.size == size }
            if !similar.isEmpty {
                let own = try digest(of: url)
                if let twin = try similar.first(where: { try digest(of: $0.url) == own }) {
                    twins.append(
                        SourceDocument(source: twin.place, digest: own, name: name, isMovable: false))
                    continue
                }
            }
            let new = freeName(for: name, besides: taken, in: target)
            let place = file(new, in: target)
            taken.append(new)
            renames.append(.rename(url, to: place))
            if let size { inside.append((url, place, size)) }
            if name == Memo.fileName { separateMemo = new }
        }
        let steps = renames + memoSteps + [.discardCase(source, memo: mergedMemo, documents: twins)]
        return (steps, separateMemo)
    }

    /// 空いている名前。大文字と小文字のように、同じとみなすかがディスクによる名前は、実際に調べる
    private static func freeName(for name: String, besides taken: [String], in folder: URL) -> String {
        var taken = taken
        while true {
            let new = DocumentName.unique([name], besides: taken)[0]
            var found = stat()
            guard lstat(file(new, in: folder).path, &found) == 0 else { return new }
            taken.append(new)
        }
    }

    fileprivate static func file(_ name: String, in folder: URL) -> URL {
        folder.appending(component: name, directoryHint: .notDirectory)
    }

    /// 中にあるものの、ディスク上の名前。Finder で開いただけで作られるものは除く
    fileprivate static func names(in folder: URL) throws -> [String] {
        _ = try identity(of: folder)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != ".DS_Store" }
    }

    /// 普通のファイルの大きさと更新日時。フォルダやリンクは `nil`
    fileprivate static func stamp(of file: URL) throws -> CaseContents.Stamp? {
        var found = stat()
        guard lstat(file.path, &found) == 0 else { throw error(for: errno, source: file) }
        guard found.st_mode & S_IFMT == S_IFREG else { return nil }
        return .init(size: Int64(found.st_size), modified: found.st_mtimespec.tv_sec)
    }

    /// リンクは、指しているフォルダとみなす。リンクとその先をまとめると、本体をゴミ箱へ移してしまう
    private static func identity(of folder: URL) throws -> [UInt64] {
        var found = stat()
        guard stat(folder.path, &found) == 0 else { throw error(for: errno, source: folder) }
        return [UInt64(truncatingIfNeeded: found.st_dev), UInt64(found.st_ino)]
    }

    private static func digest(of file: URL) throws -> SHA256Digest {
        do { return SHA256.hash(data: try Data(contentsOf: file)) } catch {
            throw FolderWriteError.document(name: file.lastPathComponent, SourceDocument.problem(for: error))
        }
    }
}
