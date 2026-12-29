import BudgetBridgeCore
import Foundation
import UniformTypeIdentifiers

/// 実際のフォルダを読んだ結果。
public struct FolderScan: Sendable {
    /// 名前を解釈し終えたもの。形式の番号と、予算のメモも入れてある
    public let ledger: Ledger
    /// 木の中の位置から、実際の場所を引く表。名前の文字をそろえてあるので、位置から場所を組み立て直さない
    public let urls: [FolderPath: URL]
    /// ディスク上での番号。名前や場所が変わっても同じなので、ほかで改名されたフォルダを追える
    public let identifiers: [FolderPath: UInt64]

    public init(ledger: Ledger, urls: [FolderPath: URL], identifiers: [FolderPath: UInt64] = [:]) {
        self.ledger = ledger
        self.urls = urls
        self.identifiers = identifiers
    }
}

/// 案件の中の 1 つ。
public struct CaseFile: Hashable, Sendable, Identifiable {
    public let url: URL
    public let name: String
    public let isFolder: Bool

    public var id: URL { url }
    /// 印刷でまとめられる形か
    public var isPDF: Bool { !isFolder && url.pathExtension.lowercased() == "pdf" }
    /// 中の文字から値を読める形か。PDF と写真
    public var isReadable: Bool {
        isPDF || (!isFolder && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true)
    }
}

/// フォルダを読むだけで、変更はしない。終わるまで戻らないので、画面のスレッドから呼ばない。
public enum FolderScanner {
    /// ルートから予算・段階・案件の名前までと、予算のフォルダのメモを読む。
    ///
    /// 案件の中は読まない。Google Drive では、中を見るだけで取得が起きることがあるため。
    ///
    /// - Parameter fetching: `false` なら手元に無いフォルダを取得せず、`.unreadFolder` にしてすぐ戻る。
    ///   `true` なら取得を待つので、オフラインでは長く止まることがある
    /// - Throws: ルート自身を読めないとき。中のフォルダが読めないだけなら `.unreadFolder` にする
    public static func scan(_ root: URL, fetching: Bool) throws -> FolderScan {
        try withFetching(fetching) {
            var reader = TreeReader()
            let children = try reader.children(of: root, at: FolderPath())
            var ledger = Ledger.read(root: .folder(displayName(of: root), children))
            ledger.format = format(of: root)
            ledger.budgetMemos = memos(of: ledger.budgets, urls: reader.urls)
            return FolderScan(
                ledger: ledger, urls: reader.urls.merging([FolderPath(): root]) { found, _ in found },
                identifiers: reader.identifiers)
        }
    }

    private static func memos(of budgets: [Budget], urls: [FolderPath: URL]) -> [FolderPath: BudgetMemo] {
        var memos: [FolderPath: BudgetMemo] = [:]
        for budget in budgets {
            guard let file = urls[FolderPath(budget.path.components + [Memo.fileName])] else { continue }
            switch try? textFile(at: file) {
            case .missing: break
            case .text(let text): memos[budget.path] = .text(text)
            case .unsupported: memos[budget.path] = .unsupported
            case nil: memos[budget.path] = .unread
            }
        }
        return memos
    }

    private static func format(of root: URL) -> LedgerFormat {
        switch try? textFile(at: root.appending(component: LedgerFormat.fileName)) {
        case .missing: .supported
        case .text(let text): LedgerFormat(text: text)
        case .unsupported: .unreadable
        case nil: .unread
        }
    }

    /// 案件の中を 1 階層だけ読む
    public static func files(in folder: URL) throws -> [CaseFile] {
        try entries(of: folder).map { CaseFile(url: $0.url, name: $0.name, isFolder: $0.kind != .file) }
    }

    /// 案件の中の PDF をすべて、`files(in:)` と同じ順に返す。中のフォルダにあるものは、名前にフォルダ名を添える
    ///
    /// リンクの先と、対象外の印が付いたフォルダは見ない
    public static func pdfs(in folder: URL) throws -> [CaseFile] {
        try entries(of: folder).flatMap { entry -> [CaseFile] in
            switch entry.kind {
            case .file:
                let file = CaseFile(url: entry.url, name: entry.name, isFolder: false)
                return file.isPDF ? [file] : []
            case .folder where !ExclusionMark.isMarked(entry.name):
                return try pdfs(in: entry.url).map {
                    CaseFile(url: $0.url, name: "\(entry.name)/\($0.name)", isFolder: false)
                }
            case .folder, .linkedFolder: return []
            }
        }
    }

    fileprivate enum Kind { case file, folder, linkedFolder }

    fileprivate struct Entry {
        let url: URL
        let name: String
        let kind: Kind
        let identifier: UInt64?
    }

    fileprivate static func entries(of folder: URL) throws -> [Entry] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileIdentifierKey,
        ]
        return try FileManager.default
            .contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
            )
            .map { url in
                Entry(
                    url: url, name: displayName(of: url), kind: kind(of: url, keys: keys),
                    identifier: try? url.resourceValues(forKeys: keys).fileIdentifier)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func kind(of url: URL, keys: Set<URLResourceKey>) -> Kind {
        guard let values = try? url.resourceValues(forKeys: keys) else { return .file }
        if values.isSymbolicLink == true {
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            return exists && isDirectory.boolValue ? .linkedFolder : .file
        }
        return values.isDirectory == true && values.isPackage != true ? .folder : .file
    }

    /// Finder で `/` と見える文字は、ディスク上では `:` になっている
    private static func displayName(of url: URL) -> String {
        url.lastPathComponent.replacingOccurrences(of: ":", with: "/")
    }

    /// このスレッドが、手元に無いフォルダを取得しに行くかどうかを一時的に変える
    static func withFetching<Result>(_ fetching: Bool, _ body: () throws -> Result) rethrows -> Result {
        guard !fetching else { return try body() }
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        setiopolicy_np(type, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer {
            setiopolicy_np(type, IOPOL_SCOPE_THREAD, max(previous, IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT))
        }
        return try body()
    }
}

private struct TreeReader {
    var urls: [FolderPath: URL] = [:]
    var identifiers: [FolderPath: UInt64] = [:]

    /// 段階を探す範囲に加えて、番号を付け忘れた段階の中の案件が持つ書類までを見る
    private static let maxDepth = Ledger.maxDepth + 2

    mutating func children(of folder: URL, at path: FolderPath, inStage: Bool = false) throws -> [FolderNode]
    {
        var nodes: [FolderNode] = []
        for entry in try FolderScanner.entries(of: folder) {
            let child = FolderPath(path.components + [entry.name])
            urls[child] = entry.url
            identifiers[child] = entry.identifier
            nodes.append(node(for: entry, at: child, inStage: inStage))
        }
        return nodes
    }

    private mutating func node(
        for entry: FolderScanner.Entry, at path: FolderPath, inStage: Bool
    ) -> FolderNode {
        if entry.kind == .file { return .file(entry.name) }
        // 対象外のものは中を使わない。まだ手元に無いものを取得しに行かない
        if ExclusionMark.isMarked(entry.name) { return .folder(entry.name) }
        // 段階の中にあるのは案件。名前だけを使うので、中は読まない
        if inStage { return .unreadFolder(entry.name) }
        let isStage = Stage(folderName: entry.name) != nil
        if entry.kind == .linkedFolder {
            // リンクの先はたどらない。段階なら、読めていないことを残額に反映させる
            return isStage ? .unreadFolder(entry.name) : .folder(entry.name)
        }
        guard path.components.count <= Self.maxDepth,
            let children = try? children(of: entry.url, at: path, inStage: isStage)
        else { return .unreadFolder(entry.name) }
        return .folder(entry.name, children)
    }
}
