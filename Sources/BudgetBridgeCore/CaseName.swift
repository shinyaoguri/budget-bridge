import Foundation

/// 案件のフォルダ名。標準の形は `日付_件名_外貨_金額_#ラベル` で、必須は件名だけ。
public struct CaseName: Hashable, Sendable {
    public var date: CalendarDate?
    public var title: String
    public var foreignAmount: ForeignAmount?
    public var amount: Amount?
    public var labels: [String]

    public init(
        date: CalendarDate? = nil, title: String, foreignAmount: ForeignAmount? = nil,
        amount: Amount? = nil, labels: [String] = []
    ) {
        self.date = date
        self.title = title
        self.foreignAmount = foreignAmount
        self.amount = amount
        self.labels = labels
    }

    /// 標準の形のフォルダ名。書けない形なら `nil`
    public var folderName: String? { try? standardFolderName() }

    /// 標準の形のフォルダ名を作る。
    ///
    /// 読み直しても同じ内容にならないとき (件名が金額で終わる、など) は作らない。
    /// 書いた名前が別の意味に読まれることを防ぐ。
    public func standardFolderName() throws(CaseNameProblem) -> String {
        guard !title.isEmpty else { throw .missingTitle }
        // 日付が付いていれば隠れないが、日付を外したときに消えて見えるので、先に断る
        guard !title.hasPrefix(".") else { throw .hiddenTitle }
        var fields: [String] = []
        if let date { fields.append(date.text) }
        fields.append(title)
        if let foreignAmount { fields.append(foreignAmount.text) }
        if let amount { fields.append(amount.text) }
        if !labels.isEmpty { fields.append(labels.map { "#\($0)" }.joined(separator: " ")) }
        let name = fields.joined(separator: "_")
        guard !NameText.hasUnusableCharacter(name) else { throw .unusableCharacter }
        let reading = Self.read(name)
        guard reading.issues.isEmpty, reading.name == self else { throw .misread(reading) }
        return name
    }

    /// 問題なく読めるのに標準の形と違う名前を、標準の形に直したもの。直すところが無ければ `nil`
    public static func tidied(_ folderName: String) -> String? {
        let reading = read(folderName)
        guard reading.issues.isEmpty, let standard = reading.name.folderName, standard != folderName
        else { return nil }
        return standard
    }
}

/// 標準の形のフォルダ名を作れない理由。
public enum CaseNameProblem: Error, Hashable, Sendable {
    case missingTitle
    /// `.` で始まる。隠しフォルダになり、一覧から消える
    case hiddenTitle
    /// `:` や改行など、フォルダ名に使えない文字がある
    case unusableCharacter
    /// 書いた名前を読み直すと、別の内容になるか、決めきれない
    case misread(CaseName.Reading)
}

/// 名前だけでは決められず、人に確かめたいこと。
public enum NameIssue: Hashable, Sendable {
    /// 件名が無い
    case missingTitle
    /// 日付の形をしているが、暦に無い
    case impossibleDate(String)
    /// 円の金額が 2 つ以上ある
    case multipleAmounts([Amount])
    /// 外貨の金額が 2 つ以上ある
    case multipleForeignAmounts([ForeignAmount])
    /// `12800` のように、金額かもしれないが `円` が無いなどで読めない
    case unclearAmount(String)
    /// `…のコピー` のように、複製されたまま残っているかもしれない
    case possibleCopy
    /// 将来の項目のために空けてある記号で始まる区間
    case reserved(String)

    /// 金額をそのまま信じてよいかに関わるか
    public var affectsAmount: Bool {
        switch self {
        case .multipleAmounts, .unclearAmount, .possibleCopy: true
        case .missingTitle, .impossibleDate, .multipleForeignAmounts, .reserved: false
        }
    }
}

extension CaseName {
    public struct Reading: Hashable, Sendable {
        public var name: CaseName
        public var issues: [NameIssue]
    }

    /// 位置ではなく形で見分けるので、項目の順番が違っても読める。迷うものは推測せず `issues` に残す。
    public static func read(_ folderName: String) -> Reading {
        var reader = CaseNameReader()
        return reader.read(folderName)
    }
}

private struct CaseNameReader {
    private var date: CalendarDate?
    private var amounts: [Amount] = []
    private var foreignAmounts: [ForeignAmount] = []
    private var labels: [String] = []
    private var issues: [NameIssue] = []

    mutating func read(_ folderName: String) -> CaseName.Reading {
        let name = removingCopyMark(folderName.precomposedStringWithCanonicalMapping)

        // 1. `_` で区切られた区間のうち、全体が日付・金額・ラベルの形をしたもの
        var titles = NameText.tokens(of: name).filter { !take($0) }

        // 2. `_` の代わりに空白で続けて書かれたもの。件名の途中は触らず、先頭の日付と末尾だけを見る
        if let first = titles.first, date == nil, let split = NameText.splitFirstWord(first),
            takeDate(split.word)
        {
            titles[0] = split.rest
        }
        if let last = titles.last {
            titles[titles.count - 1] = takingTail(of: last)
        }

        // 3. 読めずに残ったもののうち、書き間違いらしいもの
        if let first = titles.first {
            let word = NameText.splitFirstWord(first)?.word ?? first
            if CalendarDate.read(word) == .impossible { issues.append(.impossibleDate(word)) }
        }
        if titles.count >= 2, amounts.isEmpty, let last = titles.last, Self.looksLikeAmount(last) {
            issues.append(.unclearAmount(last))
        }

        issues += titles.filter(Self.isReserved).map(NameIssue.reserved)

        if titles.isEmpty { issues.append(.missingTitle) }
        if amounts.count > 1 { issues.append(.multipleAmounts(amounts)) }
        if foreignAmounts.count > 1 { issues.append(.multipleForeignAmounts(foreignAmounts)) }
        return CaseName.Reading(
            name: CaseName(
                date: date,
                title: titles.joined(separator: "_"),
                foreignAmount: foreignAmounts.count == 1 ? foreignAmounts[0] : nil,
                amount: amounts.count == 1 ? amounts[0] : nil,
                labels: labels),
            issues: issues)
    }

    /// 区間の全体が項目として読めたら、取り込んで `true`
    private mutating func take(_ token: String) -> Bool {
        if takeDate(token) || takeMoney(token) { return true }
        let words = token.split(whereSeparator: \.isWhitespace).map(Self.label)
        guard !words.isEmpty, words.allSatisfy({ $0 != nil }) else { return false }
        labels += words.compactMap(\.self)
        return true
    }

    private mutating func takeDate(_ text: String) -> Bool {
        guard date == nil, case .date(let found) = CalendarDate.read(text) else { return false }
        date = found
        return true
    }

    private mutating func takeMoney(_ text: String) -> Bool {
        if let amount = Amount(text: text) {
            amounts.append(amount)
        } else if let foreign = ForeignAmount(text: text) {
            foreignAmounts.append(foreign)
        } else {
            return false
        }
        return true
    }

    /// 件名の末尾に続けて書かれた金額とラベルを取り込み、残りを返す
    private mutating func takingTail(of text: String) -> String {
        var rest = text
        var found: [String] = []
        while let split = NameText.splitLastWord(rest) {
            // `ボックス #7` のような番号は件名の一部とみなす
            if let label = Self.label(split.word), !NameText.canonical(label).allSatisfy(\.isDigit) {
                found.insert(label, at: 0)
            } else if !takeMoney(split.word) {
                break
            }
            rest = split.rest
        }
        labels += found

        // `2個入¥1682` のように、`¥` で金額の始まりが分かるもの
        if let mark = rest.lastIndex(where: { $0 == "¥" || $0 == "￥" }), mark > rest.startIndex,
            let amount = Amount(text: rest[mark...])
        {
            amounts.append(amount)
            rest = rest[..<mark].trimmingCharacters(in: .whitespaces)
        }
        return rest
    }

    nonisolated(unsafe) private static let copyWord = /(のコピー(?: ?[0-9]+)?| copy(?: [0-9]+)?)$/
    nonisolated(unsafe) private static let copyNumber = /(?: ?\([0-9]+\)| [0-9]+)$/

    /// Finder や同期サービスが複製に付ける印を調べる。金額の後ろに付いていれば外して、金額を読めるようにする
    private mutating func removingCopyMark(_ name: String) -> String {
        if let match = name.firstMatch(of: Self.copyWord) {
            issues.append(.possibleCopy)
            return String(name[..<match.range.lowerBound])
        }
        if let match = name.firstMatch(of: Self.copyNumber) {
            let rest = String(name[..<match.range.lowerBound])
            let last = NameText.tokens(of: rest).last ?? ""
            if Amount(text: NameText.splitLastWord(last)?.word ?? last) != nil {
                issues.append(.possibleCopy)
                return rest
            }
        }
        return name
    }

    private static func label(_ word: some StringProtocol) -> String? {
        guard let first = word.first, first == "#" || first == "＃", word.count > 1 else { return nil }
        return String(word.dropFirst())
    }

    /// 後から項目を足しても、すでにある案件の意味が変わらないように、始まりの記号を空けておく
    private static func isReserved(_ token: String) -> Bool {
        NameText.canonical(token).first.map { "@!=%&+~".contains($0) } == true
    }

    nonisolated(unsafe) private static let amountLike = /約?¥?[[0-9],.+円万]+/

    private static func looksLikeAmount(_ token: String) -> Bool {
        let canonical = NameText.canonical(token)
        return canonical.wholeMatch(of: amountLike) != nil
            && canonical.filter(\.isDigit).count >= 3
    }
}
