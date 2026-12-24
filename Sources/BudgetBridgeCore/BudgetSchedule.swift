import Foundation

/// 予算のフォルダにある `メモ.txt` の、読み取りの結果
public enum BudgetMemo: Hashable, Sendable {
    case text(String)
    /// UTF-8 で読めない
    case unsupported
    /// あるが、まだ中を読めていない
    case unread
}

/// 予算の期間と、ラベル付きの日付 (docs/decisions/0123)。
///
/// 予算の `メモ.txt` に書いた `開始` と `終了` を使い、書いていない側は年度で補う。
/// ほかの項目は、値が日付なら、項目の名前をラベルにする。残額には使わない。
public struct BudgetSchedule: Hashable, Sendable {
    public static let startName = "開始"
    public static let endName = "終了"

    /// メモに書いてある日付
    public struct Entry: Hashable, Sendable {
        public enum Kind: Hashable, Sendable { case start, mark, end }

        public let kind: Kind
        public let label: String
        public let date: CalendarDate
    }

    /// 期間を決められない理由
    public enum Problem: Hashable, Sendable {
        /// メモをまだ読めていない
        case unread
        /// メモが UTF-8 ではない
        case unsupported
        /// `開始` か `終了` が日付として読めないか、違う日付が 2 つ以上ある
        case undecided(item: String)
        /// 終了が開始より前にある
        case reversed
    }

    /// 書いてある日付を、早い順に並べたもの
    public let entries: [Entry]
    /// 日付の形をしているのに、暦に無い項目の名前
    public let impossible: [String]
    public let problem: Problem?
    /// 期間。始まりか終わりが分からないか、決められなければ `nil`
    public let span: DateSpan?
    /// 終わりの日。始まりが分からなくても、終わりだけは分かることがある
    private let end: CalendarDate?
    private let fiscalYear: FiscalYear?

    /// - Parameter memo: メモを置いていなければ `nil`
    public init(memo: BudgetMemo?, fiscalYear: FiscalYear?) {
        self.fiscalYear = fiscalYear
        var reader = Reader()
        switch memo {
        case nil: break
        case .text(let text): reader.read(Memo(text: text))
        case .unsupported: reader.problem = .unsupported
        case .unread: reader.problem = .unread
        }
        let start = reader.start ?? fiscalYear?.span.start
        let end = reader.end ?? fiscalYear?.span.end
        if reader.problem == nil, let start, let end, end < start { reader.problem = .reversed }
        problem = reader.problem
        impossible = reader.impossible
        entries = reader.entries
        self.end = problem == nil ? end : nil
        if problem == nil, let start, let end {
            span = DateSpan(start: start, end: end)
        } else {
            span = nil
        }
    }

    /// 期間のうち過ぎた割合。始まる前か、分からなければ `nil`。
    /// 書いてある終了を過ぎたら 1 にする。終わった年度の予算すべてには出さない
    public func elapsedRatio(on today: CalendarDate) -> Double? {
        guard let span else { return nil }
        return today > span.end && hasOwnEnd ? 1 : span.elapsedRatio(on: today)
    }

    /// ラベル付きの日付の、期間の中での位置。`elapsedRatio` と同じ測り方なので、その日には「今日」と重なる
    public var markRatios: [Double] {
        entries.filter { $0.kind == .mark }.compactMap { span?.elapsedRatio(on: $0.date) }
    }

    /// 今日か、この後に来る、いちばん早い日付。同じ日に 2 つ以上あれば、すべて返す
    public func next(on today: CalendarDate) -> [Entry] {
        guard let date = entries.first(where: { $0.date >= today })?.date else { return [] }
        return entries.filter { $0.date == date }
    }

    /// 書いてある終了を過ぎた日数。過ぎていなければ `nil`
    public func daysOverdue(on today: CalendarDate) -> Int? {
        guard hasOwnEnd, let end, end < today else { return nil }
        return today.days(since: end)
    }

    /// 終わったか。書いてある終了を決められなければ、年度で決める
    public func isOver(on today: CalendarDate) -> Bool {
        (end ?? fiscalYear?.span.end).map { $0 < today } ?? false
    }

    private var hasOwnEnd: Bool { entries.contains { $0.kind == .end } }
}

extension BudgetSchedule {
    /// メモの項目から日付を集める
    private struct Reader {
        var start: CalendarDate?
        var end: CalendarDate?
        var marks: [Entry] = []
        var impossible: [String] = []
        var problem: Problem?

        /// 同じ日なら、開始・ラベル付きの日付・終了の順にする
        var entries: [Entry] {
            let own =
                [start.map { Entry(kind: .start, label: startName, date: $0) }].compactMap(\.self) + marks
                + [end.map { Entry(kind: .end, label: endName, date: $0) }].compactMap(\.self)
            return own.enumerated()
                .sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
        }

        mutating func read(_ memo: Memo) {
            start = bound(startName, in: memo)
            end = bound(endName, in: memo)
            for line in memo.lines {
                guard let label = line.name, ![startName, endName].contains(NameText.canonical(label))
                else { continue }
                switch CalendarDate.read(line.value) {
                case .date(let date): marks.append(Entry(kind: .mark, label: label, date: date))
                case .impossible: impossible.append(label)
                case .notDate: break
                }
            }
        }

        /// 値が空なら、書いていないのと同じにする
        private mutating func bound(_ name: String, in memo: Memo) -> CalendarDate? {
            let values = memo.lines.filter { $0.name.map(NameText.canonical) == name }.map(\.value)
                .filter { !$0.allSatisfy(\.isWhitespace) }
            guard !values.isEmpty else { return nil }
            let dates = Set(
                values.map { value in
                    if case .date(let date) = CalendarDate.read(value) { date } else { CalendarDate?.none }
                })
            guard dates.count == 1, let date = dates.first ?? nil else {
                problem = problem ?? .undecided(item: name)
                return nil
            }
            return date
        }
    }
}

extension Budget {
    /// まとまりの名前から分かる年度
    public var fiscalYear: FiscalYear? { period.flatMap(FiscalYear.init(periodName:)) }
}

extension Ledger {
    /// 予算の期間と日付。まとまりの名前から年度が分かれば、書いていない側を補う
    public func schedule(of budget: Budget) -> BudgetSchedule {
        BudgetSchedule(
            memo: budgetMemos[budget.path], fiscalYear: budget.fiscalYear)
    }

    /// 読めなくなったメモを、前に読めた中身で補う
    ///
    /// - Parameter renames: `old` を読んだ後に変えた名前
    public mutating func keepMemos(from old: Ledger?, renames: [FolderRename]) {
        for (path, memo) in old?.budgetMemos ?? [:] where memo != .unread {
            let path = path.relocated(by: renames)
            if budgetMemos[path] == .unread { budgetMemos[path] = memo }
        }
    }
}
