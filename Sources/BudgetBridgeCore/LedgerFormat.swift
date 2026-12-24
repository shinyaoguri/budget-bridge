import Foundation

/// ルートの案内のファイルに書く、フォルダの形式の番号。
///
/// 版の違うアプリが同じフォルダを扱うときに、残額を違って出したり、書き込んで壊したりしないために見分ける。
public enum LedgerFormat: Hashable, Sendable {
    /// このアプリが読み書きできる
    case supported
    /// このアプリの知らない、新しい番号
    case newer(Int)
    /// 書いてあるが、番号として読み取れない
    case unreadable
    /// ファイルはあるが、まだ中を読めていない
    case unread

    /// このアプリが書く番号。前の版のアプリが残額を違って出すか、書き込んで壊すときだけ上げる
    public static let current = 1
    public static let fileName = "はじめにお読みください.txt"
    private static let itemName = "形式"

    /// 書いていなければ、番号を付ける前からあるフォルダとみなす。
    /// 番号のつもりの行が項目として読めないときは、書いていないのとは区別する
    public init(text: String) {
        let values = Set(
            Memo(text: text).lines
                .filter { $0.name?.precomposedStringWithCompatibilityMapping == Self.itemName }
                .map { NameText.canonical($0.value) })
        guard let value = values.first else {
            self =
                text.split(whereSeparator: \.isNewline).contains(where: Self.looksLikeItem)
                ? .unreadable : .supported
            return
        }
        guard values.count == 1, value.allSatisfy(\.isDigit), let number = Int(value), number > 0 else {
            self = .unreadable
            return
        }
        self = number > Self.current ? .newer(number) : .supported
    }

    /// 記号と空白を除くと、「形式」で始まって数字が続く行か。`形式 2` や、空行の後ろの `形式: 2` が当てはまる
    private static func looksLikeItem(_ line: Substring) -> Bool {
        let text = NameText.canonical(line).filter { $0.isLetter || $0.isNumber }
        return text.hasPrefix(itemName) && text.dropFirst(itemName.count).first?.isDigit == true
    }

    /// 最初の予算を作るときに、ルートに置く案内
    public static let guide = """
        \(itemName): \(current)

        このフォルダは BudgetBridge で管理しています。上の行は、アプリがフォルダの読み方を確かめるためのものなので、変えないでください。

        - 予算・段階・案件は、フォルダの名前と場所だけで表します。Finder で動かしても、名前を変えても構いません
        - 段階は「20_発注済」のように 2 桁の番号で始めます。「10_(検討中)」のようにかっこで囲むと、残額に入れません
        - 案件は「2026-12-22_電球_500円」のように、日付・件名・金額を「_」で区切ります
        - 名前が「_」で始まるものは、管理の対象にしません

        詳しい規則: https://github.com/shinyaoguri/budget-bridge/blob/main/docs/folder-format.md

        """
}
