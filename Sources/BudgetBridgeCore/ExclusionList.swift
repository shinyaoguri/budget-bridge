import Foundation

/// 人が「管理の対象にしない」と決めたフォルダの一覧。
///
/// ルートの `はじめにお読みください.txt` の、見出しの次の行から空行までに、1 行に 1 つ書く。
/// アプリを使わない人への説明を兼ねるファイルなので、一覧の行のほかは 1 文字も変えない。
public struct ExclusionList: Hashable, Sendable {
    public static let fileName = "はじめにお読みください.txt"
    static let heading = "管理の対象にしないフォルダ"

    private var lines: [TextLine] = []

    public init(text: String = "") {
        var remaining = text[...]
        while let line = TextLine.take(from: &remaining) { lines.append(line) }
    }

    public var text: String { lines.map(\.text).joined() }

    /// 書かれた順。同じものは 1 つにまとめる
    public var paths: [FolderPath] {
        var seen: Set<FolderPath> = []
        return entries.compactMap { Self.path(in: lines[$0].content) }.filter { seen.insert($0).inserted }
    }

    /// 一覧の最後に足す。もう書いてあれば何もしない
    ///
    /// - Returns: 読み直すと別の場所になるので書けなければ `false`
    public mutating func add(_ path: FolderPath) -> Bool {
        guard let content = Self.line(for: path) else { return false }
        guard !paths.contains(path) else { return true }
        let newline = TextLine.newline(for: text)
        if !lines.contains(where: Self.isHeading) {
            if lines.isEmpty {
                lines.append(TextLine(content: Self.introduction, ending: newline))
            }
            endLine(at: lines.count - 1, with: newline)
            if lines.last?.isBlank == false { lines.append(TextLine(content: "", ending: newline)) }
            lines.append(TextLine(content: Self.heading, ending: newline))
        }
        guard let heading = lines.firstIndex(where: Self.isHeading) else { return false }
        let last = lines[(heading + 1)...].firstIndex(where: \.isBlank) ?? lines.endIndex
        endLine(at: last - 1, with: newline)
        lines.insert(TextLine(content: content, ending: newline), at: last)
        return true
    }

    public mutating func remove(_ path: FolderPath) {
        for index in entries.reversed() where Self.path(in: lines[index].content) == path {
            lines.remove(at: index)
        }
    }

    /// 一覧にあるフォルダか、その上のフォルダの名前が変わったのに合わせる。行の順番と飾りは変えない
    ///
    /// - Returns: 読み直すと別の場所になるので書けなければ `false`
    public mutating func rename(_ renames: [FolderRename]) -> Bool {
        for index in entries {
            guard let old = Self.path(in: lines[index].content) else { continue }
            let new = old.relocated(by: renames)
            guard new != old else { continue }
            guard let content = Self.line(for: new) else { return false }
            lines[index].content = Self.decoration(of: lines[index].content) + content
        }
        return true
    }

    private static let introduction =
        "「\(heading)」の下に書いたフォルダは、BudgetBridge の一覧と残額に出ません。"
        + "1 行に 1 つ、上のフォルダから順に「 > 」で区切って書きます。空行の後は、自由に書けます。"

    /// 一覧の行の番号
    private var entries: [Int] {
        var isInList = false
        return lines.indices.filter { index in
            if Self.isHeading(lines[index]) {
                isInList = true
                return false
            }
            if lines[index].isBlank { isInList = false }
            return isInList
        }
    }

    private mutating func endLine(at index: Int, with newline: String) {
        if lines[index].ending.isEmpty { lines[index].ending = newline }
    }

    /// `■` や `#` などの飾りが付いていてもよい
    private static func isHeading(_ line: TextLine) -> Bool { line.content.filter(\.isLetter) == heading }

    /// 行の先頭の、場所に含めない文字
    private static func decoration(of line: String) -> String {
        var rest = line.drop(while: \.isWhitespace)
        for bullet in ["- ", "・"] where rest.hasPrefix(bullet) { rest.removeFirst(bullet.count) }
        return String(line[..<rest.startIndex])
    }

    private static func path(in line: String) -> FolderPath? {
        let components = line.dropFirst(decoration(of: line).count).split { $0 == ">" || $0 == "＞" }
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return components.isEmpty ? nil : FolderPath(components)
    }

    /// 名前に `>` があるときなど、読み直して同じ場所にならなければ `nil`
    private static func line(for path: FolderPath) -> String? {
        let content = path.description
        guard !content.contains(where: \.isNewline), Self.path(in: content) == path,
            !isHeading(TextLine(content: content, ending: ""))
        else { return nil }
        return content
    }
}
