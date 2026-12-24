import Foundation

/// 案件の `メモ.txt` の内容。最初の空行までが「項目: 値」、その後が自由な文章。
///
/// 書かれた文字のまま持ち、直したところだけを変える。知らない行・空白・改行の種類は、そのまま書き戻す。
public struct Memo: Hashable, Sendable {
    public static let fileName = "メモ.txt"
    /// ルートに置くと、新しい案件のメモになる
    public static let templateFileName = "メモのひな形.txt"

    /// 最初の空行までの 1 行
    public struct Line: Hashable, Sendable {
        /// 項目名。項目として読めない行は `nil`
        public let name: String?
        /// 値の前にある文字。項目名・区切り・空白
        fileprivate let prefix: String
        /// 項目の値。項目として読めない行では、行の全体
        public fileprivate(set) var value: String
        fileprivate var ending: String

        fileprivate var text: String { prefix + value + ending }
    }

    public private(set) var lines: [Line] = []
    /// 項目と文章を分ける空行
    private var gap = ""
    private var rest = ""

    /// 項目が 1 つも無ければ、全体を自由な文章とみなす
    public init(text: String = "") {
        var remaining = text[...]
        while let next = TextLine.take(from: &remaining) {
            if next.isBlank {
                gap = next.text
                break
            }
            lines.append(Line(next.content, ending: next.ending))
        }
        if lines.contains(where: { $0.name != nil }) {
            rest = String(remaining)
        } else {
            lines = []
            gap = ""
            rest = text
        }
    }

    public var text: String { lines.map(\.text).joined() + gap + rest }

    /// 項目の後の、自由な文章
    public var body: String {
        get { rest }
        set {
            if !lines.isEmpty, !newValue.isEmpty {
                // 空行で分けないと、次に読んだときに項目の続きと読まれる
                endLastLine()
                if !Self.isEnded(gap) { gap += newline }
            }
            rest = newValue
        }
    }

    /// 改行は行を分けてしまうので、空白にする
    public mutating func setValue(_ value: String, at index: Int) {
        guard lines.indices.contains(index), lines[index].name != nil else { return }
        lines[index].value = String(value.map { $0.isNewline ? " " : $0 })
    }

    /// 項目を最後に足す。項目名として読み直せない名前なら、足さずに `false`
    @discardableResult
    public mutating func addItem(named name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = Line(name + ": ", ending: newline)
        guard line.name == name, line.value.isEmpty, !name.contains(where: \.isNewline) else { return false }
        if lines.isEmpty, !rest.isEmpty { gap = newline }
        endLastLine()
        lines.append(line)
        return true
    }

    /// 項目の名前だけを変える。項目名として読み直せない名前なら、変えずに `false`
    mutating func renameItem(at index: Int, to name: String) -> Bool {
        guard lines.indices.contains(index), let old = lines[index].name,
            let range = lines[index].prefix.range(of: old)
        else { return false }
        let line = lines[index]
        let prefix = line.prefix.replacingCharacters(in: range, with: name)
        let new = Line(prefix + line.value, ending: line.ending)
        guard new.name == name, new.value == line.value, !name.contains(where: \.isNewline) else {
            return false
        }
        lines[index] = new
        return true
    }

    public mutating func removeItem(at index: Int) {
        guard lines.indices.contains(index), lines[index].name != nil else { return }
        lines.remove(at: index)
        if lines.isEmpty { gap = "" }
        // 項目が無くなれば、残った行は文章になる
        self = Memo(text: text)
    }

    private var newline: String { TextLine.newline(for: text) }

    private mutating func endLastLine() {
        guard let last = lines.indices.last, !Self.isEnded(lines[last].ending) else { return }
        lines[last].ending = newline
    }

    private static func isEnded(_ text: String) -> Bool { text.last?.isNewline == true }
}

extension Memo.Line {
    fileprivate init(_ content: String, ending: String) {
        self.ending = ending
        guard let colon = content.firstIndex(where: { $0 == ":" || $0 == "：" }) else {
            (name, prefix, value) = (nil, "", content)
            return
        }
        let after = content[content.index(after: colon)...]
        // 先頭に付くことのある BOM は、項目名に含めない
        let name = content[..<colon].trimmingCharacters(in: .whitespaces.union(["\u{FEFF}"]))
        // `10:30 に電話` や `https://…` は項目ではない
        guard !name.isEmpty, !name.allSatisfy(\.isDigit), !after.hasPrefix("//") else {
            (self.name, prefix, value) = (nil, "", content)
            return
        }
        let value = after.drop(while: \.isWhitespace)
        (self.name, prefix, self.value) = (name, String(content[..<value.startIndex]), String(value))
    }
}
