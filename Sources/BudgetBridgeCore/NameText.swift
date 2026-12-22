import Foundation

/// フォルダ名の文字の扱い。
///
/// 解釈には互換文字をそろえた形 (`canonical`) を使い、件名には書かれた文字をそのまま残す。
enum NameText {
    /// 解釈のための形。全角の英数字・記号を半角にし、合成済みの文字にそろえる
    static func canonical(_ text: some StringProtocol) -> String {
        String(text).precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
    }

    /// `_` (全角も) で区切る。空の区間は捨てる
    static func tokens(of name: String) -> [String] {
        name.precomposedStringWithCanonicalMapping
            .split { $0 == "_" || $0 == "＿" }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// フォルダ名に使えない文字があるか。`:` は Finder で `/` と見える文字。改行などは見えないまま名前に残る
    static func hasUnusableCharacter(_ name: String) -> Bool {
        let unusable = CharacterSet.controlCharacters.union(.newlines).union([":"])
        return name.rangeOfCharacter(from: unusable) != nil
    }

    /// 最初の空白で 2 つに分ける。空白が無ければ `nil`
    static func splitFirstWord(_ text: String) -> (word: String, rest: String)? {
        guard let space = text.firstIndex(where: \.isWhitespace) else { return nil }
        let rest = text[space...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : (String(text[..<space]), rest)
    }

    /// 最後の空白で 2 つに分ける。空白が無ければ `nil`
    static func splitLastWord(_ text: String) -> (rest: String, word: String)? {
        guard let space = text.lastIndex(where: \.isWhitespace) else { return nil }
        let rest = text[..<space].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : (rest, String(text[text.index(after: space)...]))
    }
}

extension Character {
    /// 0〜9。`isNumber` や正規表現の `\d` は「万」や「一」にも当てはまるので、名前の解釈には使わない
    var isDigit: Bool { ("0"..."9").contains(self) }
}
