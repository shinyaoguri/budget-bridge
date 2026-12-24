/// 残額から引くかどうかを選ぶ 1 行。
///
/// 流れが違っても、同じ名前の段階は 1 つにまとめる。引くかどうかがそろっていないときだけ、フォルダごとに分ける
public struct StageRule: Hashable, Sendable, Identifiable {
    public let label: String
    public let deducts: Bool
    public let folders: [StageFolder]

    public var id: [FolderPath] { folders.map(\.path) }
    /// かっこの片方が欠けていて、名前を直すまで選べない
    public var isUnclear: Bool { folders.contains(where: \.stage.hasUnclosedMark) }

    /// 引くかどうかを変えるための改名。もうそうなっている段階は含まない
    public func renames(deducting deducts: Bool) -> [FolderRename] {
        folders.filter { $0.stage.deducts != deducts }.map { folder in
            let name = folder.stage.folderName(renamedTo: folder.stage.name, deducts: deducts)
            return FolderRename(from: folder.path, to: folder.path.parent.appending(name))
        }
    }
}

extension Budget {
    /// 段階の順
    public var stageRules: [StageRule] {
        var seen: Set<String> = []
        return StageOrder(stages.map(\.stage)).stages.map(\.name).filter { seen.insert($0).inserted }
            .flatMap { name in
                let folders = stages.filter { $0.stage.name == name }
                if Set(folders.map(\.stage.deducts)).count == 1 {
                    return [StageRule(label: name, deducts: folders[0].stage.deducts, folders: folders)]
                }
                return folders.map {
                    let label = [$0.flow, $0.path.name].compactMap(\.self).joined(separator: "/")
                    return StageRule(label: label, deducts: $0.stage.deducts, folders: [$0])
                }
            }
    }
}
