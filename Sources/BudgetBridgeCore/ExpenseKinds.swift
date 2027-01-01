import Foundation

/// 予算で使う支出の種別の一覧 (docs/decisions/0236)。ルートのメモに書いたものを、どの予算でも使う。
/// 予算のメモにも書いてあれば、その予算だけは、そちらを使う (docs/decisions/0241)。
///
/// 種別は、取引のラベルのうち、この一覧にあるもの。名前の読み方は、ほかのラベルと変わらない。
public struct ExpenseKinds: Hashable, Sendable {
    /// `メモ.txt` に一覧を書く項目
    public static let itemName = "支出の種別"
    /// メモに書いていない予算で使う一覧
    public static let standard = ExpenseKinds(names: ["消耗品", "設備", "旅費", "謝金", "その他"])

    /// 一覧に書いた順
    public let names: [String]

    init(names: [String]) { self.names = names }

    /// 前のメモから順に、書いてある初めの一覧を使う。どれにも無ければ標準の一覧。
    /// そこまでに読めていないメモがあれば `nil`。違う一覧で分けた額を、正しいものとして出さないため
    ///
    /// - Parameter memos: 置いていないメモは `nil`
    public init?(memos: [BudgetMemo?]) {
        for memo in memos {
            switch memo {
            case nil: continue
            case .unread, .unsupported: return nil
            case .text(let text):
                guard let written = Self.written(in: Memo(text: text)) else { continue }
                self = written
                return
            }
        }
        self = .standard
    }

    /// メモに書いてある一覧。無ければ `nil`
    static func written(in memo: Memo) -> ExpenseKinds? {
        memo.lines.lazy.filter { $0.name.map(NameText.canonical) == itemName }
            .map { read($0.value) }.first { !$0.isEmpty }.map(Self.init(names:))
    }

    /// 一覧だけを変えたメモ。変わらなければ `nil`。ほかの行と文章は、書かれたまま残す
    ///
    /// - Parameters:
    ///   - kinds: `nil` なら、一覧を消す
    ///   - text: 今のメモ。ファイルが無ければ `nil`
    static func newMemo(_ kinds: ExpenseKinds?, in text: String?) -> String? {
        var memo = Memo(text: text ?? "")
        guard written(in: memo) != kinds else { return nil }
        let isChanged = memo.setItem(named: itemName, to: kinds?.names.joined(separator: "、")) {
            !read($0).isEmpty
        }
        return isChanged ? memo.text : nil
    }

    /// 打った文字を、1 つの種別の名前として読む。一覧に書いて読み直せない名前なら `nil`
    static func name(_ text: String) -> String? {
        let names = text.split { $0.isWhitespace || "、,，".contains($0) }
        let found = read(text)
        return names.count == 1 && found.count == 1 ? found[0] : nil
    }

    /// 読点か空白で区切る。ラベルとして書けないものと、同じ名前の 2 つ目は除く
    private static func read(_ value: String) -> [String] {
        var seen: Set<String> = []
        return value.split { $0.isWhitespace || "、,，".contains($0) }
            .map { String($0.first == "#" || $0.first == "＃" ? $0.dropFirst() : $0) }
            .filter { CaseName(title: "件名", labels: [$0]).folderName != nil }
            .filter { seen.insert(NameText.canonical($0)).inserted }
    }

    /// 付いているラベルのうち、種別に当たるもの。一覧にある名前を、一覧の順に返す
    public func found(in labels: some Collection<String>) -> [String] {
        let labels = Set(labels.map(NameText.canonical))
        return names.filter { labels.contains(NameText.canonical($0)) }
    }

    /// このラベルが種別か
    public func contains(_ label: String) -> Bool { !found(in: [label]).isEmpty }
}

extension Ledger {
    /// この予算で使う種別。メモを読めていなければ `nil`
    public func expenseKinds(of budget: FolderPath) -> ExpenseKinds? {
        ExpenseKinds(memos: [budgetMemos[budget], rootMemo])
    }

    /// この予算から引いた額を、種別ごとに足したもの。メモを読めていなければ `nil`
    public func kindSpending(of budget: Budget) -> KindSpending? {
        expenseKinds(of: budget.path).map { KindSpending(of: budget.deductions, by: $0) }
    }
}

/// 残額から引いている額を、種別ごとに足したもの。どの取引も 1 つの行にだけ足すので、行の和は引いた額と同じになる
public struct KindSpending: Hashable, Sendable {
    public enum Group: Hashable, Sendable {
        case kind(String)
        /// 種別が 2 つ以上付いていて、どれに足すか決められない
        case several
        /// 種別が付いていない
        case none
    }

    public struct Row: Hashable, Sendable {
        public let group: Group
        public let yen: Int
    }

    /// 種別の一覧の順。決められないものと付いていないものは最後。当たる取引の無い行は作らず、
    /// 種別の付いた取引が 1 件も無ければ空
    public let rows: [Row]
    private let names: [String]

    init(of deductions: [Budget.Deduction], by kinds: ExpenseKinds) {
        var totals: [Group: Int] = [:]
        for deduction in deductions {
            let found = kinds.found(in: deduction.labels)
            let group: Group = found.count > 1 ? .several : found.first.map(Group.kind) ?? .none
            totals[group, default: 0] += deduction.yen
        }
        names = kinds.names
        let order = kinds.names.map(Group.kind) + [.several, .none]
        rows =
            totals.keys.allSatisfy { $0 == .none }
            ? [] : order.compactMap { group in totals[group].map { Row(group: group, yen: $0) } }
    }

    /// 引いた額のうち、この行の割合。返金などでマイナスの行があるか、合計が 0 円なら `nil`
    public func share(of row: Row) -> Double? {
        let total = rows.reduce(0) { $0 + $1.yen }
        guard total > 0, rows.allSatisfy({ $0.yen >= 0 }) else { return nil }
        return Double(row.yen) / Double(total)
    }

    /// 一覧の何番目の種別か。色を選ぶのに使う。額の大きさや、ほかの種別があるかでは変わらない。種別でなければ `nil`
    public func position(of group: Group) -> Int? {
        if case .kind(let name) = group { names.firstIndex(of: name) } else { nil }
    }
}

extension CaseDraft {
    /// 種別を 1 つにする。`nil` なら外す。ほかのラベルは変えない
    public mutating func setKind(_ kind: String?, in kinds: ExpenseKinds) {
        let others = labelList.filter { !kinds.contains($0) }
        labels = ([kind].compactMap(\.self) + others).joined(separator: " ")
    }
}
