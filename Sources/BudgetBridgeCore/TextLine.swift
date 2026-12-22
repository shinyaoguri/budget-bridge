/// 書かれたままの 1 行。改行の種類も残す
struct TextLine: Hashable, Sendable {
    var content: String
    /// 最後の行では空のことがある
    var ending: String

    var text: String { content + ending }
    var isBlank: Bool { content.allSatisfy(\.isWhitespace) }

    /// 先頭の 1 行を取り出す。残りが無ければ `nil`
    static func take(from text: inout Substring) -> TextLine? {
        guard !text.isEmpty else { return nil }
        let content = text.prefix { !$0.isNewline }
        let ending = text[content.endIndex...].prefix(1)
        text = text[ending.endIndex...]
        return TextLine(content: String(content), ending: String(ending))
    }

    /// 足す行に使う改行。もとの文に合わせる
    static func newline(for text: String) -> String { text.contains("\r\n") ? "\r\n" : "\n" }
}
