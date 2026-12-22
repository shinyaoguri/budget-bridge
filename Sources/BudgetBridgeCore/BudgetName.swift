import Foundation

/// 予算のフォルダ名。`科研費A_120万円` のように、最後に金額を付ける。
public struct BudgetName: Hashable, Sendable {
    public let name: String
    /// 無ければ残額を計算しない
    public let amount: Amount?

    public init(folderName: String) {
        let whole = folderName.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespaces)
        var tokens = NameText.tokens(of: whole)
        if tokens.count >= 2, let last = tokens.last, let amount = Amount(text: last) {
            tokens.removeLast()
            self.name = tokens.joined(separator: "_")
            self.amount = amount
        } else if let last = tokens.last, let split = NameText.splitLastWord(last),
            let amount = Amount(text: split.word)
        {
            tokens[tokens.count - 1] = split.rest
            self.name = tokens.joined(separator: "_")
            self.amount = amount
        } else {
            self.name = whole
            self.amount = nil
        }
    }
}
