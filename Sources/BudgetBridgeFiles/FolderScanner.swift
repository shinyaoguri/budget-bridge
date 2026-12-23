import BudgetBridgeCore
import Foundation

/// 実際のフォルダを読んだ結果。
public struct FolderScan: Sendable {
    public let root: FolderNode
    /// 木の中の位置から、実際の場所を引く表。名前の文字をそろえてあるので、位置から場所を組み立て直さない
    public let urls: [FolderPath: URL]
    /// ディスク上での番号。名前や場所が変わっても同じなので、ほかで改名されたフォルダを追える
    public let identifiers: [FolderPath: UInt64]
    /// 管理の対象にしないフォルダ。一覧のファイルがあるのに読めなければ `nil`
    public let exclusions: [FolderPath]?
    /// 段階の外にある `残額の計算.txt`。置いてあるフォルダの位置から引く
    public let rules: [FolderPath: BalanceRules]
    /// `残額の計算.txt` があるのに読めなかったフォルダ
    public let unreadRules: Set<FolderPath>

    public init(
        root: FolderNode, urls: [FolderPath: URL], identifiers: [FolderPath: UInt64] = [:],
        exclusions: [FolderPath]? = [], rules: [FolderPath: BalanceRules] = [:],
        unreadRules: Set<FolderPath> = []
    ) {
        self.root = root
        self.urls = urls
        self.identifiers = identifiers
        self.exclusions = exclusions
        self.rules = rules
        self.unreadRules = unreadRules
    }
}

/// 案件の中の 1 つ。
public struct CaseFile: Hashable, Sendable, Identifiable {
    public let url: URL
    public let name: String
    public let isFolder: Bool

    public var id: URL { url }
    /// 値を読み取れる形か
    public var isPDF: Bool { !isFolder && url.pathExtension.lowercased() == "pdf" }
}

/// フォルダを読むだけで、変更はしない。終わるまで戻らないので、画面のスレッドから呼ばない。
public enum FolderScanner {
    /// ルートから予算・段階・案件の名前までを読む。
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
            return FolderScan(
                root: .folder(displayName(of: root), children),
                urls: reader.urls.merging([FolderPath(): root]) { found, _ in found },
                identifiers: reader.identifiers,
                exclusions: exclusions(in: root),
                rules: reader.rules,
                unreadRules: reader.unreadRules)
        }
    }

    /// 案件の中を 1 階層だけ読む
    public static func files(in folder: URL) throws -> [CaseFile] {
        try entries(of: folder).map { CaseFile(url: $0.url, name: $0.name, isFolder: $0.kind != .file) }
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
    private static func withFetching<Result>(_ fetching: Bool, _ body: () throws -> Result) rethrows -> Result
    {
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
    var rules: [FolderPath: BalanceRules] = [:]
    var unreadRules: Set<FolderPath> = []

    /// 段階を探す範囲に加えて、番号を付け忘れた段階の中の案件が持つ書類までを見る
    private static let maxDepth = Ledger.maxDepth + 2

    mutating func children(of folder: URL, at path: FolderPath, inStage: Bool = false) throws -> [FolderNode]
    {
        var nodes: [FolderNode] = []
        for entry in try FolderScanner.entries(of: folder) {
            let child = FolderPath(path.components + [entry.name])
            urls[child] = entry.url
            identifiers[child] = entry.identifier
            if !inStage, entry.kind == .file, entry.name == BalanceRules.fileName {
                readRules(at: entry.url, of: path)
            }
            nodes.append(node(for: entry, at: child, inStage: inStage))
        }
        return nodes
    }

    private mutating func readRules(at file: URL, of folder: FolderPath) {
        switch try? FolderScanner.textFile(at: file) {
        case .text(let text): rules[folder] = BalanceRules(text: text)
        case .missing: break
        case .unsupported, nil: unreadRules.insert(folder)
        }
    }

    private mutating func node(
        for entry: FolderScanner.Entry, at path: FolderPath, inStage: Bool
    ) -> FolderNode {
        if entry.kind == .file { return .file(entry.name) }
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
