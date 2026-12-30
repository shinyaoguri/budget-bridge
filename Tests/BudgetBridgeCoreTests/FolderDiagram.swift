@testable import BudgetBridgeCore

/// 文章の中に字下げで書いたフォルダの図を、アプリの読み方に通すための木にする
enum FolderDiagram {
    /// いちばん外側のフォルダ。`/` で終わらない行 (ファイル) は数えない
    static func folders(in text: String) -> [FolderNode] {
        let lines = text.split(separator: "\n").filter { $0.hasPrefix("    ") }.compactMap {
            line -> (depth: Int, name: String)? in
            let indent = line.prefix { $0 == " " }.count
            guard let end = line.firstIndex(of: "/") else { return nil }
            return ((indent - 4) / 2, String(line[..<end].dropFirst(indent)))
        }
        return nodes(lines[...], depth: 0)
    }

    private static func nodes(_ lines: ArraySlice<(depth: Int, name: String)>, depth: Int) -> [FolderNode] {
        let starts = lines.indices.filter { lines[$0].depth == depth }
        return zip(starts, starts.dropFirst() + [lines.endIndex]).map { start, end in
            .folder(lines[start].name, nodes(lines[(start + 1)..<end], depth: depth + 1))
        }
    }
}
