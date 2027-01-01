import Foundation

/// 取引の `メモ.txt` の内容。最初の空行までが「項目: 値」、その後が自由な文章。
///
/// 書かれた文字のまま持ち、直したところだけを変える。知らない行・空白・改行の種類は、そのまま書き戻す。
public struct Memo: Hashable, Sendable {
    public static let fileName = "メモ.txt"
    /// ルートに置くと、新しい取引のメモになる
    public static let templateFileName = "メモのひな形.txt"
    /// 書類から読めた番号を入れる項目
    public static let invoiceNumberName = "請求書番号"

    /// 最初の空行までの 1 行
    public struct Line: Hashable, Sendable {
        /// 項目名。項目として読めない行は `nil`
        public fileprivate(set) var name: String?
        /// 値の前にある文字。項目名・区切り・空白
        fileprivate var prefix: String
        /// 項目の値。項目として読めない行では、行の全体
        public fileprivate(set) var value: String
        fileprivate var ending: String

        fileprivate var text: String { prefix + separator + value + ending }

        /// `項目:` のすぐ後に `//` などが続くと、読み直したときに項目でなくなるので、空白を挟む
        private var separator: String {
            name == nil || Self(prefix + value, ending: "").name == name ? "" : " "
        }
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

    public var text: String {
        (lines.map(\.text) + [gap, rest]).reduce(into: "") { text, next in
            // 別々の改行だった CR と LF が並ぶと 1 つの改行になり、空行が消える
            if text.utf8.last == 0x0D, next.utf8.first == 0x0A { text += "\r" }
            text += next
        }
    }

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

    /// 項目の名前を変える。区切りと空白は残す。項目名として読み直せない名前なら、変えずに `false`
    @discardableResult
    public mutating func setName(_ name: String, at index: Int) -> Bool {
        guard lines.indices.contains(index), let old = lines[index].name,
            let range = lines[index].prefix.range(of: old)
        else { return false }
        let prefix = lines[index].prefix.replacingCharacters(in: range, with: name)
        guard Line(prefix, ending: "").name == name, !name.contains(where: \.isNewline) else { return false }
        lines[index].name = name
        lines[index].prefix = prefix
        return true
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

    public mutating func removeItem(at index: Int) {
        guard lines.indices.contains(index), lines[index].name != nil else { return }
        lines.remove(at: index)
        if lines.isEmpty { gap = "" }
        // 項目が無くなれば、残った行は文章になる
        self = Memo(text: text)
    }

    /// 消した項目を、元の位置に書かれたまま戻す。行が減っていれば、項目の最後に入れる
    mutating func restoreItem(_ line: Line, at index: Int) {
        guard line.name != nil else { return }
        // 改行の種類は、戻す行を入れる前の文から決める
        let newline = newline
        if lines.isEmpty, !rest.isEmpty { gap = newline }
        let index = min(max(index, 0), lines.count)
        if index == lines.count { endLastLine() }
        lines.insert(line, at: index)
        let isLast = index == lines.count - 1
        if !Self.isEnded(line.ending), !isLast || !gap.isEmpty { lines[index].ending = newline }
    }

    /// 名前の同じ、最初の項目の値を変える。無ければ項目を足す
    public mutating func setValue(_ value: String, named name: String) {
        if !lines.contains(where: { $0.name == name }) { addItem(named: name) }
        guard let index = lines.firstIndex(where: { $0.name == name }) else { return }
        setValue(value, at: index)
    }

    /// 名前の同じ項目のうち、読める値のものを 1 つにして、その値を変える。ほかの行と文章は、書かれたまま残す。
    ///
    /// 読めない値の項目は、人が別の意味で書いたものとみなして触れない。空の項目があれば、そこに入れる
    ///
    /// - Parameters:
    ///   - value: `nil` なら、項目を消す
    ///   - isReadable: アプリが読める値か
    /// - Returns: `false` なら、項目名として書けない名前なので、変えていない
    mutating func setItem(named name: String, to value: String?, where isReadable: (String) -> Bool) -> Bool {
        let isNamed = { (line: Line) in line.name.map(NameText.canonical) == NameText.canonical(name) }
        var unwanted = lines.indices.filter { isNamed(lines[$0]) && isReadable(lines[$0].value) }
        if let value {
            if !unwanted.isEmpty {
                setValue(value, at: unwanted.removeFirst())
            } else if let empty = lines.firstIndex(where: { isNamed($0) && $0.value.isEmpty }) {
                setValue(value, at: empty)
            } else {
                guard addItem(named: name) else { return false }
                setValue(value, at: lines.count - 1)
            }
        }
        for index in unwanted.reversed() {
            var rest = self
            rest.removeItem(at: index)
            // 項目が 1 つも無くなると、後ろの文章が項目として読まれることがある。そのときは、項目を空にして残す
            if lines.count(where: { $0.name != nil }) == 1, !rest.lines.isEmpty {
                setValue("", at: index)
            } else {
                self = rest
            }
        }
        return true
    }

    /// 請求書番号。項目が無ければ空
    public var invoiceNumber: String {
        lines.first { $0.name == Self.invoiceNumberName }?.value ?? ""
    }

    private var newline: String { TextLine.newline(for: text) }

    private mutating func endLastLine() {
        guard let last = lines.indices.last, !Self.isEnded(lines[last].ending) else { return }
        lines[last].ending = newline
    }

    private static func isEnded(_ text: String) -> Bool { text.last?.isNewline == true }
}

extension Memo.Line {
    /// 改行を除いた、書かれたままの行
    var content: String { prefix + value }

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

extension Memo {
    /// ほかの取引のメモを足したもの。書いてあった行は変えず、どちらの内容も残す (docs/decisions/0151)
    ///
    /// 名前も値も同じ項目は 1 つにする。名前だけが同じなら、空いていればそこへ入れ、値があれば別の行に足す。
    /// 請求書番号だけは、最初の 1 行しか読まれないので、同じ行に並べる。
    public func appending(_ other: Memo) -> Memo {
        var result = self
        // 項目として読めない行は、文章の先頭に置く
        var loose: [String] = []
        for line in other.lines {
            guard let name = line.name else {
                loose.append(line.value)
                continue
            }
            let same = result.lines.indices.filter { result.lines[$0].name == name }
            if same.contains(where: { result.lines[$0].value == line.value }) { continue }
            if let empty = same.first(where: { Self.isBlank(result.lines[$0].value) }) {
                result.setValue(line.value, at: empty)
            } else if !same.isEmpty, Self.isBlank(line.value) {
                continue
            } else if name == Self.invoiceNumberName, let first = same.first {
                let numbers = Self.numbers(in: result.lines[first].value)
                let added = Self.numbers(in: line.value).filter { !numbers.contains($0) }
                result.setValue(([result.lines[first].value] + added).joined(separator: "、"), at: first)
            } else if result.addItem(named: name) {
                result.setValue(line.value, at: result.lines.count - 1)
            } else {
                loose.append(line.content)
            }
        }
        result.append((loose + [other.body]).filter { !Self.isBlank($0) }.joined(separator: newline))
        return result
    }

    /// 文章の後ろに、1 行空けて足す
    private mutating func append(_ text: String) {
        // 同じ文章がすでにあれば、2 つにしない
        guard !Self.isBlank(text), !Self.contains(text, in: body) else { return }
        guard !Self.isBlank(body) else {
            body = text
            return
        }
        let ending = body.reversed().prefix(while: \.isWhitespace).count(where: \.isNewline)
        body += String(repeating: newline, count: max(0, 2 - ending)) + text
    }

    /// 続いた行として、そのまま入っているか。`未済` の中の `済` のような、行の一部だけの一致は数えない
    private static func contains(_ text: String, in body: String) -> Bool {
        let lines = { (text: String) in
            text.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        return lines(body).contains(lines(text))
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// 空白か読点で区切った番号
    private static func numbers(in value: String) -> [String] {
        value.split { $0.isWhitespace || "、,，".contains($0) }.map(String.init)
    }
}
