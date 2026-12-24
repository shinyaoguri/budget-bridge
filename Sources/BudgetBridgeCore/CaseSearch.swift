import Foundation

/// 検索欄に打たれた条件。空白で区切った語を、すべて含む案件を探す (docs/decisions/0113)
public struct CaseQuery: Hashable, Sendable {
    let terms: [Term]

    /// 語が 1 つも無ければ `nil`
    public init?(_ text: String) {
        terms = NameText.canonical(text).split(whereSeparator: \.isWhitespace).map { Term(String($0)) }
        guard !terms.isEmpty else { return nil }
    }

    struct Term: Hashable, Sendable {
        let text: String
        /// 金額として読めるときの円
        let yen: Int?
        let foreignAmount: ForeignAmount?
        let date: PartialDate?

        init(_ word: String) {
            text = SearchText.folded(word)
            // `12800` のように、単位を省いて打つことが多い
            yen = (Amount(text: word) ?? Amount(text: word + "円"))?.yen
            foreignAmount = ForeignAmount(text: word)
            date = PartialDate(word)
        }

        /// 数は全体が同じときだけ当てる。一部でよいとすると、`120` で 12000 円まで出る
        func matches(_ name: CaseName) -> Bool {
            if let yen, let amount = name.amount, amount.yen == yen || amount.parts.contains(yen) {
                return true
            }
            if let foreignAmount, name.foreignAmount == foreignAmount { return true }
            if let date, let found = name.date { return date.matches(found) }
            return false
        }
    }

    /// `2026-12` `12/22` `2026-12-22`。区切りの無い数は、金額や件名の数と区別できないので読まない
    struct PartialDate: Hashable, Sendable {
        var year: Int?
        let month: Int
        var day: Int?

        nonisolated(unsafe) private static let withYear = /([0-9]{4})[-\/]([0-9]{1,2})(?:[-\/]([0-9]{1,2}))?/
        nonisolated(unsafe) private static let withoutYear = /([0-9]{1,2})[-\/]([0-9]{1,2})/

        init?(_ word: String) {
            if let match = word.wholeMatch(of: Self.withYear),
                let year = Int(match.1), let month = Int(match.2)
            {
                (self.year, self.month, day) = (year, month, match.3.flatMap { Int($0) })
            } else if let match = word.wholeMatch(of: Self.withoutYear),
                let month = Int(match.1), let day = Int(match.2)
            {
                (self.month, self.day) = (month, day)
            } else {
                return nil
            }
        }

        func matches(_ date: CalendarDate) -> Bool {
            (year ?? date.year) == date.year && month == date.month && (day ?? date.day) == date.day
        }
    }
}

/// 見つかった案件
public struct FoundCase: Hashable, Sendable, Identifiable {
    public let card: Board.Card
    public let budgetName: String
    /// 予算を置いているまとまり。省略されていれば `nil`
    public let period: String?
    /// 名前には無く、メモで当たった行。なぜ出ているのかが分かるように添える
    public let memoLines: [String]

    public var id: FolderPath { card.id }
    public var name: CaseName { card.item.name }
}

/// すべての予算の案件を、打つたびに探せる形にしたもの。検索している間だけ、メモリに持つ
public struct CaseSearchIndex: Sendable {
    private struct Entry {
        let card: Board.Card
        let budgetName: String
        let period: String?
        let texts: [String]
    }

    private struct Line {
        let text: String
        let folded: String
    }

    private var entries: [Entry] = []
    /// 読めたメモの行。メモの無い案件は空
    private var memos: [FolderPath: [Line]] = [:]
    /// メモを読めなかった案件
    private var failed: Set<FolderPath> = []

    public init(_ ledger: Ledger) { follow(ledger, renames: []) }

    /// 読み直した結果に合わせる。改名されただけの案件は、メモを読み直すまで前の中身で探す
    public mutating func follow(_ ledger: Ledger, renames: [FolderRename]) {
        entries = ledger.budgets.flatMap { budget in
            budget.cases.map { item in
                Entry(
                    card: Board.Card(item: item, budgetPath: budget.path), budgetName: budget.name,
                    period: budget.period, texts: Self.texts(of: item, in: budget))
            }
        }
        .sorted { Self.isOrderedBefore($0.card, $1.card) }
        let paths = Set(entries.map(\.card.id))
        memos = Dictionary(
            memos.map { ($0.key.relocated(by: renames), $0.value) }, uniquingKeysWith: { first, _ in first }
        ).filter { paths.contains($0.key) }
        failed = Set(failed.map { $0.relocated(by: renames) }).intersection(paths)
    }

    /// - Parameter text: メモの中身。メモが無ければ空にする
    public mutating func setMemo(_ text: String, of item: FolderPath) {
        failed.remove(item)
        memos[item] = text.split(whereSeparator: \.isNewline).compactMap {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line.isEmpty ? nil : Line(text: line, folded: SearchText.folded(line))
        }
    }

    /// 前に読めた中身があれば、それで探し続ける
    public mutating func failToReadMemo(of item: FolderPath) {
        if memos[item] == nil { failed.insert(item) }
    }

    /// メモを読めず、名前だけで探している案件。並びは結果と同じ
    public var unreadMemos: [FolderPath] { entries.map(\.card.id).filter(failed.contains) }

    /// 日付の新しい順。日付の無いものは後ろ
    public func results(for query: CaseQuery) -> [FoundCase] {
        entries.compactMap { entry in
            var found: [String] = []
            for term in query.terms {
                if entry.texts.contains(where: { $0.contains(term.text) })
                    || term.matches(entry.card.item.name)
                {
                    continue
                }
                guard let line = memos[entry.card.id]?.first(where: { $0.folded.contains(term.text) })
                else { return nil }
                if !found.contains(line.text) { found.append(line.text) }
            }
            return FoundCase(
                card: entry.card, budgetName: entry.budgetName, period: entry.period, memoLines: found)
        }
    }

    private static func texts(of item: Case, in budget: Budget) -> [String] {
        var texts = [item.name.title, item.stage.name, budget.name]
        texts += [item.flow, budget.period].compactMap(\.self)
        texts += item.name.labels.map { "#\($0)" }
        // 決めきれなかった区間は、どの項目にも入っていないことがある
        if !item.issues.isEmpty, let name = item.path.name { texts.append(name) }
        return texts.map(SearchText.folded)
    }

    private static func isOrderedBefore(_ lhs: Board.Card, _ rhs: Board.Card) -> Bool {
        if let left = lhs.item.name.date, let right = rhs.item.name.date, left != right {
            return left > right
        }
        return Board.isOrderedBefore(lhs, rhs)
    }
}

/// 探すときの文字のそろえ方
enum SearchText {
    /// 全角と半角、大文字と小文字、ひらがなとカタカナをそろえる。濁点は別の字として残す
    static func folded(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in NameText.canonical(text).lowercased().unicodeScalars {
            // ひらがなは、同じ並びのカタカナより 0x60 だけ前にある
            let isHiragana =
                (0x3041...0x3096).contains(scalar.value) || (0x309D...0x309E).contains(scalar.value)
            result.append(isHiragana ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar)
        }
        return String(result)
    }
}
