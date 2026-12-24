import Foundation

/// 予算の期間とラベル付きの日付の入力。元のメモのうち、直した行だけを変える
public struct ScheduleDraft: Hashable, Sendable {
    /// ラベル付きの日付 1 つ分の行
    public struct Row: Hashable, Sendable, Identifiable {
        public let id = UUID()
        public var label: String
        public var date: String
        /// 元のメモの中の位置。これから足す行なら `nil`
        fileprivate let line: Int?

        public init(label: String = "", date: String = "") {
            self.init(label: label, date: date, line: nil)
        }

        fileprivate init(label: String, date: String, line: Int?) {
            self.label = label
            self.date = date
            self.line = line
        }

        fileprivate var content: [String] { [label.trimmed, date.trimmed] }
        fileprivate var isBlank: Bool { content == ["", ""] }
    }

    /// 変わる日付の 1 つ
    public struct Change: Hashable, Sendable {
        public let kind: BudgetSchedule.Entry.Kind
        public let label: String
        /// 前の内容。足すものなら `nil`
        public let old: String?
        /// 後の内容。消すものなら `nil`
        public let new: String?
    }

    /// 空なら、年度の初めとみなす
    public var start: String
    /// 空なら、年度末とみなす
    public var end: String
    public var rows: [Row]
    /// 入力を始めたときのメモ。ファイルが無ければ `nil`
    public let base: String?
    private let originalStart: String
    private let originalEnd: String
    private let originalRows: [Row]

    public init() { self.init(text: nil) }

    /// 書き換えてよいメモでなければ `nil`。書き換えると、読めなかった分を失う
    public init?(memo: BudgetMemo?) {
        switch memo {
        case nil: self.init(text: nil)
        case .text(let text): self.init(text: text)
        case .unread, .unsupported: return nil
        }
    }

    private init(text: String?) {
        base = text
        let memo = Memo(text: text ?? "")
        let value = { (name: String) in
            memo.lines.first { $0.isNamed(name) && !$0.value.trimmed.isEmpty }?.value.trimmed ?? ""
        }
        start = value(BudgetSchedule.startName)
        end = value(BudgetSchedule.endName)
        rows = memo.lines.enumerated().compactMap { index, line in
            guard let name = line.name, !BudgetSchedule.isBound(name),
                CalendarDate.read(line.value) != .notDate
            else { return nil }
            return Row(label: name, date: line.value.trimmed, line: index)
        }
        originalStart = start
        originalEnd = end
        originalRows = rows
    }

    /// 書く内容のある行
    private var kept: [Row] { rows.filter { !$0.isBlank } }
    private var removed: [Row] { originalRows.filter { row in !kept.contains { $0.line == row.line } } }

    private func original(of row: Row) -> Row? {
        row.line.flatMap { line in originalRows.first { $0.line == line } }
    }

    /// 変わるもの。日付は書く形にそろえ、読めない入力はそのまま返す
    public var changes: [Change] {
        let bound = { (kind: BudgetSchedule.Entry.Kind, label: String, old: String, new: String) in
            old == new
                ? nil
                : Change(
                    kind: kind, label: label, old: old.isEmpty ? nil : old,
                    new: new.isEmpty ? nil : Self.written(new))
        }
        let text = { (row: Row) in row.content.joined(separator: " ") }
        return [
            bound(.start, BudgetSchedule.startName, originalStart, start.trimmed),
            bound(.end, BudgetSchedule.endName, originalEnd, end.trimmed),
        ].compactMap(\.self)
            + kept.compactMap { row in
                let old = original(of: row)
                guard old?.content != row.content else { return nil }
                return Change(
                    kind: .mark, label: row.label.trimmed, old: old.map(text),
                    new: "\(row.label.trimmed) \(Self.written(row.date.trimmed))")
            }
            + removed.map { Change(kind: .mark, label: $0.label, old: text($0), new: nil) }
    }

    /// 変えた後のメモ。変わるところが無ければ `nil`。
    ///
    /// 読み直して、入力したとおりの日付にならないものは書かない。
    ///
    /// - Parameter fiscalYear: `開始` と `終了` のうち、空のほうを補う年度
    public func newText(fiscalYear: FiscalYear?) throws(BudgetProblem) -> String? {
        guard !changes.isEmpty else { return nil }
        // 触っていないものは、読めない形でもそのまま残す
        let start = try newBound(BudgetSchedule.startName, self.start, original: originalStart)
        let end = try newBound(BudgetSchedule.endName, self.end, original: originalEnd)
        if let first = Self.date(start, or: fiscalYear?.span.start),
            let last = Self.date(end, or: fiscalYear?.span.end), last < first
        {
            throw .reversedDates
        }
        var memo = Memo(text: base ?? "")
        let others = memo.lines.compactMap { line in
            line.name.flatMap { CalendarDate.read(line.value) == .notDate ? NewBudget.key(of: $0) : nil }
        }
        var rows: [Row] = []
        for row in kept {
            guard original(of: row)?.content != row.content else {
                rows.append(row)
                continue
            }
            let date = try Self.checked(row)
            let label = row.label.trimmed
            // 元から重なっているものは、日付だけなら直せる
            if original(of: row)?.label != label {
                let key = NewBudget.key(of: label)
                guard kept.count(where: { NewBudget.key(of: $0.label.trimmed) == key }) == 1,
                    !others.contains(key)
                else { throw .repeatedDateLabel(label) }
            }
            rows.append(Row(label: row.label.trimmed, date: date.text, line: row.line))
        }

        // 足してから消す。項目が一度も無くならないので、後ろの文章が項目と読まれない
        for row in rows {
            if let line = row.line {
                guard original(of: row)?.content != row.content else { continue }
                memo.setName(row.label, at: line)
                memo.setValue(row.date, at: line)
            }
        }
        var unwanted = removed.compactMap(\.line)
        if start != originalStart { unwanted += memo.setBound(BudgetSchedule.startName, to: start) }
        if end != originalEnd { unwanted += memo.setBound(BudgetSchedule.endName, to: end) }
        for row in rows where row.line == nil {
            memo.addItem(named: row.label)
            memo.setValue(row.date, at: memo.lines.count - 1)
        }
        for line in unwanted.sorted(by: >) { memo.removeItem(at: line) }

        let result = ScheduleDraft(text: memo.text)
        guard result.start == start, result.end == end, result.rows.map(\.content) == rows.map(\.content)
        else { throw .unwritableDates }
        return memo.text
    }

    /// 日付を、メモに書く形にそろえる
    private static func written(_ text: String) -> String { date(text, or: nil)?.text ?? text }

    /// - Returns: 書く値。空なら消す
    private func newBound(_ name: String, _ text: String, original: String) throws(BudgetProblem) -> String {
        guard text.trimmed != original, !text.trimmed.isEmpty else { return text.trimmed }
        guard case .date(let date) = CalendarDate.read(text) else { throw .unreadableDate(name) }
        return date.text
    }

    /// 空なら `fallback`。読めなければ `nil`
    private static func date(_ text: String, or fallback: CalendarDate?) -> CalendarDate? {
        if text.isEmpty { return fallback }
        return if case .date(let date) = CalendarDate.read(text) { date } else { nil }
    }

    /// ラベルと日付が書ける形か確かめる
    private static func checked(_ row: Row) throws(BudgetProblem) -> CalendarDate {
        let label = row.label.trimmed
        guard !label.isEmpty else { throw .missingDateLabel }
        var probe = Memo()
        guard !BudgetSchedule.isBound(label), probe.addItem(named: label) else {
            throw .unusableDateLabel(label)
        }
        guard !row.date.trimmed.isEmpty else { throw .missingDate(label) }
        guard case .date(let date) = CalendarDate.read(row.date) else { throw .unreadableDate(label) }
        return date
    }
}

extension BudgetSchedule {
    /// 期間を決める項目の名前か
    static func isBound(_ name: String) -> Bool { [startName, endName].contains(NameText.canonical(name)) }
}

extension Memo.Line {
    fileprivate func isNamed(_ name: String) -> Bool { self.name.map(NameText.canonical) == name }
}

extension Memo {
    /// 期間の項目を 1 つにして、値を変える。無ければ足す
    ///
    /// - Parameter value: 空なら、項目ごと消す
    /// - Returns: 消す行
    fileprivate mutating func setBound(_ name: String, to value: String) -> [Int] {
        let found = lines.indices.filter { lines[$0].isNamed(name) }
        guard !value.isEmpty else { return found }
        if let first = found.first {
            setValue(value, at: first)
        } else {
            addItem(named: name)
            setValue(value, at: lines.count - 1)
        }
        return Array(found.dropFirst())
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
