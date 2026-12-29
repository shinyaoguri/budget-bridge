/// 支出の種別の一覧と、その色を変える途中の入力 (docs/decisions/0241)
public struct KindEdit: Hashable, Sendable, Identifiable {
    public enum Problem: Error, Hashable {
        /// 打った名前を、まだ足していない
        case notAdded(String)
        case unusableName
        case duplicated(String)
        case color(kind: String, ColorInput.Problem)

        public var message: String {
            switch self {
            case .notAdded(let name): "「\(name)」をまだ足していません。＋を押すか、名前を消してください"
            case .unusableName: "種別の名前には、空白・読点・「_」「:」などを使えません"
            case .duplicated(let name): "「\(name)」は、もう一覧にあります"
            case .color(let kind, let problem): "「\(kind)」の\(problem.message)"
            }
        }
    }

    /// 一覧から消したために、種別なしになる案件
    public struct Loss: Hashable, Sendable {
        public let kind: String
        public let count: Int
    }

    /// 一覧を変えると、分け方の変わる予算
    private struct Affected: Hashable {
        let kinds: ExpenseKinds
        let hasOwnKinds: Bool
        let isEdited: Bool
        /// 案件ごとのラベル
        let labels: [[String]]
    }

    public let budget: FolderPath
    public let budgetName: String
    /// 予算だけの一覧を持てるか。ルート自身が予算なら、メモが 1 つしか無いので分けられない
    public let canSeparate: Bool
    /// この予算だけの一覧を変えているか。`false` なら、どの予算でも使う一覧を変えている
    public private(set) var isSeparate: Bool
    /// 色を変えている種別
    public var selected: String
    /// 足そうとしている種別の名前
    public var newName = ""

    private let originalCommon: ExpenseKinds
    private let originalOwn: ExpenseKinds?
    private var common: [String]
    private var own: [String]
    private let originalColors: KindColors
    private var inputs: [String: ColorInput] = [:]
    private let affected: [Affected]

    /// メモを読めていなければ `nil`
    public init?(_ budget: Budget, in ledger: Ledger) {
        guard ledger.expenseKinds(of: budget.path) != nil,
            let common = ExpenseKinds(memos: [ledger.rootMemo])
        else { return nil }
        self.budget = budget.path
        budgetName = budget.name
        canSeparate = !budget.path.components.isEmpty
        originalCommon = common
        originalOwn = canSeparate ? ledger.ownKinds(of: budget.path) : nil
        isSeparate = originalOwn != nil
        self.common = common.names
        own = originalOwn?.names ?? common.names
        originalColors = ledger.kindColors
        selected = (originalOwn ?? common).names[0]
        affected = ledger.budgets.compactMap { other in
            ledger.expenseKinds(of: other.path).map { kinds in
                Affected(
                    kinds: kinds, hasOwnKinds: ledger.ownKinds(of: other.path) != nil,
                    isEdited: other.path == budget.path, labels: other.cases.map(\.name.labels))
            }
        }
    }

    public var id: FolderPath { budget }

    /// 変えている一覧。空にはできない
    public var kinds: [String] {
        get { isSeparate ? own : common }
        set {
            guard !newValue.isEmpty else { return }
            if isSeparate { own = newValue } else { common = newValue }
        }
    }

    /// この予算だけの一覧と、どの予算でも使う一覧を切り替える
    public mutating func setSeparate(_ isOn: Bool) {
        guard canSeparate, isOn != isSeparate else { return }
        if originalOwn == nil {
            // 初めて分けるときは、いま並べているものから始める。やめたら、そのまま元へ戻す
            if isOn { (own, common) = (common, originalCommon.names) } else { common = own }
        }
        isSeparate = isOn
        if !kinds.contains(selected) { selected = kinds[0] }
    }

    /// 打った名前を足せない理由。空なら `nil`
    private var nameProblem: Problem? {
        if NameText.canonical(newName).isEmpty { return nil }
        guard let name = ExpenseKinds.name(newName) else { return .unusableName }
        return ExpenseKinds(names: kinds).contains(name) ? .duplicated(name) : .notAdded(name)
    }

    public var canAdd: Bool { if case .notAdded = nameProblem { true } else { false } }

    /// 打った名前を最後に足して選ぶ
    public mutating func add() {
        guard case .notAdded(let name) = nameProblem else { return }
        kinds.append(name)
        selected = name
        newName = ""
    }

    public var canRemove: Bool { kinds.count > 1 }

    /// 一覧から消す。案件の名前と、選んだ色は残す
    public mutating func remove(_ kind: String) {
        guard canRemove, let index = kinds.firstIndex(of: kind) else { return }
        kinds.remove(at: index)
        if selected == kind { selected = kinds[min(index, kinds.count - 1)] }
    }

    /// 選んでいる種別の色の入力
    public var input: ColorInput {
        get { input(of: selected) }
        set { inputs[selected] = newValue }
    }

    private func input(of kind: String) -> ColorInput { inputs[kind] ?? ColorInput(originalColors[kind]) }

    /// 今の入力での色。標準の色なら `nil`。入力の途中で決まっていなければ、前の色のままにする
    public func color(of kind: String) -> BudgetColor? {
        do { return try input(of: kind).color() } catch { return originalColors[kind] }
    }

    /// 種別の一覧を変えると、種別なしになる案件。元の一覧の順
    public var losses: [Loss] {
        let new = ExpenseKinds(names: kinds)
        var order: [String] = []
        var counts: [String: Int] = [:]
        for budget in affected where budget.isEdited || (!isSeparate && !budget.hasOwnKinds) {
            for kind in budget.kinds.names where !order.contains(kind) { order.append(kind) }
            for labels in budget.labels where new.found(in: labels).isEmpty {
                if let lost = budget.kinds.found(in: labels).first { counts[lost, default: 0] += 1 }
            }
        }
        return order.compactMap { kind in counts[kind].map { Loss(kind: kind, count: $0) } }
    }

    /// 書けない入力があれば、その理由
    public func check() throws(Problem) { _ = try colorChanges() }

    /// 開いたときから変えた色だけ。ほかの Mac で変えられた、ほかの種別の色を戻さないため
    private func colorChanges() throws(Problem) -> [KindColors.Change] {
        if let nameProblem { throw nameProblem }
        var changes: [KindColors.Change] = []
        for kind in kinds {
            let color: BudgetColor?
            do { color = try input(of: kind).color() } catch { throw .color(kind: kind, error) }
            if color != originalColors[kind] { changes.append(.init(kind: kind, color: color)) }
        }
        return changes
    }

    /// 開いた後に、変えようとしている一覧がほかで変えられたか。そのまま書くと、足されたものが消える
    public func isOutdated(in ledger: Ledger) -> Bool {
        if canSeparate, ledger.ownKinds(of: budget) != originalOwn { return true }
        return !isSeparate && common != originalCommon.names
            && ExpenseKinds(memos: [ledger.rootMemo]) != originalCommon
    }

    /// 変えた後の、ルートと予算のメモ。変わらないものは `nil`
    ///
    /// - Parameters:
    ///   - root: 今のルートのメモ。ファイルが無ければ `nil`
    ///   - budget: 今の予算のメモ
    public func newMemos(
        root: String?, budget: String?
    ) throws(Problem) -> (root: String?, budget: String?) {
        let colors = try colorChanges()
        var newRoot: String?
        if !isSeparate, common != originalCommon.names {
            newRoot = ExpenseKinds.newMemo(ExpenseKinds(names: common), in: root)
        }
        newRoot = KindColors.newMemo(colors, in: newRoot ?? root) ?? newRoot
        guard canSeparate else { return (newRoot, nil) }
        return (newRoot, ExpenseKinds.newMemo(isSeparate ? ExpenseKinds(names: own) : nil, in: budget))
    }
}

extension Ledger {
    /// 予算のメモに書いてある、その予算だけの種別の一覧。無いか、読めていなければ `nil`
    fileprivate func ownKinds(of budget: FolderPath) -> ExpenseKinds? {
        guard case .text(let text) = budgetMemos[budget] else { return nil }
        return ExpenseKinds.written(in: Memo(text: text))
    }
}
