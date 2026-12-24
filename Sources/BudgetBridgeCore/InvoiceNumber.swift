import Foundation

/// 書類の文字から見つけた、請求書番号の候補。書かれた順に並べる
///
/// 事業者の登録番号 (`T` と数字 13 桁) は、どの請求書にも同じものが書かれるので、請求書番号とみなさない。
struct InvoiceNumbers: Hashable, Sendable {
    /// 「請求書番号」のような言葉が付いたもの
    private(set) var labeled: [String] = []
    /// 行の始めの、ただの `No. 0001`。注文番号や品番のこともある
    private(set) var unlabeled: [String] = []

    /// - Parameter lines: `NameText.canonical` でそろえた行
    init(lines: [String]) {
        for (index, line) in lines.enumerated() {
            for label in line.matches(of: Self.label) {
                let rest = line[label.range.upperBound...]
                if let number = Self.number(startingIn: rest)?.number {
                    Self.add(number, to: &labeled)
                } else if rest.isEmpty, lines.indices.contains(index + 1),
                    // 番号の無い欄の下にある、明細の行の始めの数を取らない
                    let next = Self.number(startingIn: lines[index + 1][...]), next.isWholeLine
                {
                    Self.add(next.number, to: &labeled)
                }
            }
            if let mark = line.prefixMatch(of: Self.mark),
                let number = Self.number(startingIn: line[mark.range.upperBound...])?.number
            {
                Self.add(number, to: &unlabeled)
            }
        }
    }

    /// 言葉と、値までの区切り。`請　求　書　番　号` のように、間の空いたものも読む
    nonisolated(unsafe) private static let label =
        /(?:(?:請 *求 *書?|インボイス) *(?:番 *号|(?i:number|no)(?![A-Za-z])|#)|(?i:invoice) *(?:(?i:number|num|no|id)(?![A-Za-z])|#))[ :.#)\]】]*/
    nonisolated(unsafe) private static let mark = /(?i:No)(?![A-Za-z])[ :.#]*/
    nonisolated(unsafe) private static let value =
        /第? *([A-Za-z0-9][A-Za-z0-9\-‐‑‒–—―−_\/.]*)( *号)?/
    /// 事業者の登録番号
    nonisolated(unsafe) private static let registration = /[Tt][0-9]{13}/
    nonisolated(unsafe) private static let date = /(20[0-9]{2})[\/.\-]([0-9]{1,2})[\/.\-]([0-9]{1,2})/
    nonisolated(unsafe) private static let phone = /0[0-9]{1,4}-[0-9]{1,4}-[0-9]{3,4}/

    private static func add(_ number: String, to numbers: inout [String]) {
        if !numbers.contains(number) { numbers.append(number) }
    }

    private static func number(startingIn text: Substring) -> (number: String, isWholeLine: Bool)? {
        // PDF によっては、ハイフンの代わりに似た記号が入っている
        guard let match = text.prefixMatch(of: value) else {
            return nil
        }
        let rest = text[match.range.upperBound...]
        // `2026年…` や `1,280` の始めだけを、番号と取り違えない
        if let next = rest.first, next.isLetter || [",", "@", "%"].contains(next) { return nil }
        var number = String(match.1.map { "‐‑‒–—―−".contains($0) ? "-" : $0 })
        while let last = number.last, "-_/.".contains(last) { number.removeLast() }
        guard number.contains(where: \.isDigit), !isOther(number) else { return nil }
        return (number, rest.allSatisfy(\.isWhitespace))
    }

    /// 登録番号・日付・電話番号
    private static func isOther(_ number: String) -> Bool {
        if number.filter({ $0 != "-" }).wholeMatch(of: registration) != nil { return true }
        if let match = number.wholeMatch(of: date),
            let year = Int(match.1), let month = Int(match.2), let day = Int(match.3),
            CalendarDate(year: year, month: month, day: day) != nil
        {
            return true
        }
        return number.wholeMatch(of: phone) != nil
            && [10, 11].contains(number.count(where: \.isDigit))
    }
}

/// 書類から読めた請求書番号を、入力欄に入れる。人が触った後は変えない
///
/// 欄の内容が変わるたびに `notice` を呼ぶこと。
struct InvoiceNumberFiller: Sendable {
    /// こちらで最後に入れた内容
    private var filled = ""
    private(set) var isTouched = false

    mutating func notice(_ number: String) {
        if number != filled { isTouched = true }
    }

    /// 欄に入れる内容。人が触っていれば `nil`
    mutating func fill(with number: String?) -> String? {
        guard !isTouched else { return nil }
        filled = number ?? ""
        return filled
    }

    /// これからは、`reopen` するまで何も入れない
    mutating func hold() { isTouched = true }

    /// 欄が空のときに、また入れられるようにする
    mutating func reopen() { self = InvoiceNumberFiller() }
}
