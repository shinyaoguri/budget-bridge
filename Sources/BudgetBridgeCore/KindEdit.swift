/// 支出の種別の一覧と、その色を変える途中の入力 (docs/decisions/0241)
public struct KindEdit: Hashable, SettingsEdit {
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

    /// 一覧から消したために、種別なしになる取引
    public struct Loss: Hashable, Sendable {
        public let kind: String
        public let count: Int
    }

    /// 一覧を変えると、分け方の変わる予算
    private struct Affected: Hashable {
        let kinds: ExpenseKinds
        let hasOwnKinds: Bool
        let isEdited: Bool
        /// 取引ごとのラベル
        let labels: [[String]]
    }

    public let target: SettingsTarget
    /// 予算を選んでいるとき、その予算だけの一覧を使うか
    public private(set) var isSeparate: Bool
    /// 色を変えている種別
    public var selected: String
    /// 足そうとしている種別の名前
    public var newName = ""

    private let originalCommon: ExpenseKinds
    private let originalOwn: ExpenseKinds?
    /// どの予算でも使う一覧。予算を選んでいる間は変わらない
    private var common: [String]
    /// 選んでいる予算だけの一覧
    private var own: [String]
    private let originalColors: KindColors
    private var inputs: [String: ColorInput] = [:]
    private let affected: [Affected]

    /// メモを読めていなければ `nil`。
    /// ルート自身が予算なら、メモが 1 つしか無く、一覧を分けられないので、予算としては選べない
    public init?(_ target: SettingsTarget, in ledger: Ledger) {
        guard let common = ExpenseKinds(memos: [ledger.rootMemo]) else { return nil }
        var own: ExpenseKinds?
        if case .budget(let path) = target {
            guard !path.components.isEmpty, ledger.budgets.contains(where: { $0.path == path }),
                ledger.expenseKinds(of: path) != nil
            else { return nil }
            own = ledger.ownKinds(of: path)
        }
        self.target = target
        originalCommon = common
        originalOwn = own
        isSeparate = own != nil
        self.common = common.names
        // 初めて分けるときは、どの予算でも使う一覧から始める
        self.own = (own ?? common).names
        originalColors = ledger.kindColors
        selected = (own ?? common).names[0]
        affected = ledger.budgets.compactMap { budget in
            ledger.expenseKinds(of: budget.path).map { kinds in
                Affected(
                    kinds: kinds, hasOwnKinds: ledger.ownKinds(of: budget.path) != nil,
                    isEdited: target == .budget(budget.path), labels: budget.cases.map(\.name.labels))
            }
        }
    }

    public var isChanged: Bool {
        !NameText.canonical(newName).isEmpty || isSeparate != (originalOwn != nil)
            || kinds != (originalOwn ?? originalCommon).names
            || inputs.contains { $0.value != ColorInput(originalColors[$0.key]) }
    }

    public func isCurrent(in ledger: Ledger) -> Bool {
        guard let new = KindEdit(target, in: ledger) else { return false }
        return new.originalCommon == originalCommon && new.originalOwn == originalOwn
            && new.originalColors == originalColors && new.affected == affected
    }

    public mutating func resume(_ old: KindEdit) {
        if kinds.contains(old.selected) { selected = old.selected }
    }

    /// 一覧と色を変えられるか。予算だけの一覧にするまでは、どの予算でも使う一覧を見せるだけにする。
    /// 1 つの予算を選んだまま、ほかの予算まで変えることの無いように
    public var isEditable: Bool { target == .common || isSeparate }

    /// 変えている一覧。空にはできない
    public var kinds: [String] {
        get { isSeparate ? own : common }
        set {
            guard isEditable, !newValue.isEmpty else { return }
            if isSeparate { own = newValue } else { common = newValue }
        }
    }

    /// この予算だけの一覧を使うかを切り替える。やめても、並べたものは戻すまで覚えておく
    public mutating func setSeparate(_ isOn: Bool) {
        guard target != .common else { return }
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
        guard isEditable, case .notAdded(let name) = nameProblem else { return }
        kinds.append(name)
        selected = name
        newName = ""
    }

    public var canRemove: Bool { isEditable && kinds.count > 1 }

    /// 一覧から消す。取引の名前と、選んだ色は残す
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

    /// 種別の一覧を変えると、種別なしになる取引。元の一覧の順
    public var losses: [Loss] {
        let new = ExpenseKinds(names: kinds)
        var order: [String] = []
        var counts: [String: Int] = [:]
        for budget in affected where target == .common ? !budget.hasOwnKinds : budget.isEdited {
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
        if case .budget(let path) = target { return ledger.ownKinds(of: path) != originalOwn }
        return common != originalCommon.names
            && ExpenseKinds(memos: [ledger.rootMemo]) != originalCommon
    }

    /// 変えた後の、ルートと予算のメモ。変わらないものは `nil`
    ///
    /// - Parameters:
    ///   - root: 今のルートのメモ。ファイルが無ければ `nil`
    ///   - budget: 選んでいる予算の、今のメモ
    public func newMemos(
        root: String?, budget: String?
    ) throws(Problem) -> (root: String?, budget: String?) {
        let colors = try colorChanges()
        var newRoot: String?
        if common != originalCommon.names {
            newRoot = ExpenseKinds.newMemo(ExpenseKinds(names: common), in: root)
        }
        newRoot = KindColors.newMemo(colors, in: newRoot ?? root) ?? newRoot
        guard target != .common else { return (newRoot, nil) }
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
