/// フォルダの名前が変わること。中にあるものの場所も変わる
public struct FolderRename: Hashable, Sendable {
    public let from: FolderPath
    public let to: FolderPath

    public init(from: FolderPath, to: FolderPath) {
        self.from = from
        self.to = to
    }

    public var reversed: FolderRename { FolderRename(from: to, to: from) }
}

extension FolderPath {
    /// 上から順に改名した後の位置
    public func relocated(by renames: some Sequence<FolderRename>) -> FolderPath {
        renames.reduce(self) { path, rename in
            guard path.isInside(rename.from) else { return path }
            return FolderPath(rename.to.components + path.components.dropFirst(rename.from.components.count))
        }
    }

    /// 多くのディスクは、大文字と小文字だけが違う名前を同じとみなす
    var key: [String] { components.map { $0.lowercased() } }
}

extension [FolderRename] {
    /// 元に戻す改名
    public var reversedRenames: [FolderRename] { reversed().map(\.reversed) }

    /// まだ残っている名前にぶつからない順に並べる。
    ///
    /// - Returns: 互いに名前を入れ替えていて、どれからも始められなければ `nil`
    func ordered() -> [FolderRename]? {
        var rest = self
        var result: [FolderRename] = []
        while !rest.isEmpty {
            let index = rest.firstIndex { rename in
                !rest.contains { $0 != rename && $0.from.key == rename.to.key }
            }
            guard let index else { return nil }
            result.append(rest.remove(at: index))
        }
        return result
    }
}

extension Ledger {
    /// 改名した後のフォルダが、これらの予算としてそのまま読まれるか。中の案件は見ない
    ///
    /// - Parameter rootName: ルートの名前。金額が付いていると、中の予算の読まれ方が変わる
    static func reads(_ budgets: [Budget], rootName: String, excluded: [FolderPath]) -> Bool {
        let root = node(rootName, at: 0, holding: budgets.flatMap { $0.stages.map(\.path.components) })
        let reading = read(root: root, excluded: Set(excluded))
        let found = Dictionary(reading.budgets.map { ($0.path, $0) }) { first, _ in first }
        return reading.reviews.isEmpty && reading.budgets.count == budgets.count
            && budgets.allSatisfy { budget in
                guard let found = found[budget.path] else { return false }
                return found.name == budget.name && found.amount == budget.amount
                    && Set(found.stages) == Set(budget.stages)
            }
    }

    private static func node(_ name: String, at depth: Int, holding paths: [[String]]) -> FolderNode {
        let children = Dictionary(grouping: paths.filter { $0.count > depth }) { $0[depth] }
        return .folder(name, children.map { node($0.key, at: depth + 1, holding: $0.value) })
    }
}
