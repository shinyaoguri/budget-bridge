/// 設定で変えるもの
public enum SettingsTarget: Hashable, Sendable {
    /// どの予算でも使うもの
    case common
    /// 1 つの予算だけのもの
    case budget(FolderPath)
}

/// 設定のウィンドウで打つ内容。段階か、支出の種別
public protocol SettingsEdit: Sendable {
    /// 予算が無いか、メモを読めていなければ `nil`
    init?(_ target: SettingsTarget, in ledger: Ledger)
    /// 開いたときから変えたか。まだ書けない、途中の入力も含む
    var isChanged: Bool { get }
    /// 今のフォルダから始めても、同じ内容になるか
    func isCurrent(in ledger: Ledger) -> Bool
    /// 作り直す前の入力から、見ていた所を引き継ぐ
    mutating func resume(_ old: Self)
}

/// 設定のウィンドウの、保存していない入力 (docs/decisions/0248)。
///
/// ウィンドウはほかの操作を止めないので、開いている間にフォルダが変わる。
/// 変えていなければ新しい内容に従い、変えていれば、入力を残して保存のときに確かめる
public struct SettingsDraft<Edit: SettingsEdit>: Sendable {
    /// 変えていないときだけ、`choose` で替えられる
    public private(set) var target = SettingsTarget.common
    /// まだ読めていないか、メモを読めないなら `nil`
    public var edit: Edit?
    /// 保存したが、変わった後のフォルダをまだ読み直していないか
    public private(set) var isSaved = false

    public init() {}

    /// 保存していない入力があるか
    public var isChanged: Bool { !isSaved && edit?.isChanged == true }

    /// 変えるものを選ぶ。保存していない入力があれば、失わないように何もしない
    public mutating func choose(_ new: SettingsTarget, in ledger: Ledger) {
        guard new != target, !isChanged else { return }
        target = new
        edit = nil
        load(in: ledger)
    }

    /// 入力を捨てて、今の内容から始める
    public mutating func load(in ledger: Ledger) {
        isSaved = false
        if case .budget(let path) = target, !ledger.budgets.contains(where: { $0.path == path }) {
            target = .common
            edit = nil
        }
        let old = edit
        edit = Edit(target, in: ledger)
        if let old { edit?.resume(old) }
    }

    /// 読み直した内容に従う
    ///
    /// - Parameter renames: 前に読んだ後に、アプリが変えた名前
    public mutating func follow(_ ledger: Ledger, renames: [FolderRename] = []) {
        if case .budget(let path) = target { target = .budget(path.relocated(by: renames)) }
        guard !isChanged, isSaved || edit?.isCurrent(in: ledger) != true else { return }
        load(in: ledger)
    }

    /// 保存した。読み直すまでは、保存した内容を見せておく
    ///
    /// - Parameters:
    ///   - hasWritten: フォルダを変えたか。変えていなければ、読み直しても何も変わらない
    ///   - ledger: 今読めている内容。保存している間に、もう読み直していることがある
    public mutating func finishSaving(hasWritten: Bool, in ledger: Ledger) {
        if hasWritten, edit?.isCurrent(in: ledger) == true { isSaved = true } else { load(in: ledger) }
    }
}

/// 段階を変えるときの入力
public enum StageEdit: SettingsEdit {
    /// これから作る予算に、初めに並べる段階
    case newBudgets(StartingStagesEdit)
    /// すでにある予算の、段階のフォルダ
    case budget(BudgetEdit)

    public init?(_ target: SettingsTarget, in ledger: Ledger) {
        switch target {
        case .common:
            guard let edit = StartingStagesEdit(in: ledger) else { return nil }
            self = .newBudgets(edit)
        case .budget(let path):
            guard let budget = ledger.budgets.first(where: { $0.path == path }) else { return nil }
            self = .budget(BudgetEdit(budget, memo: ledger.budgetMemos[path]))
        }
    }

    public var isChanged: Bool {
        switch self {
        case .newBudgets(let edit): edit.isChanged
        case .budget(let edit): edit.hasChangedStages
        }
    }

    public func isCurrent(in ledger: Ledger) -> Bool {
        switch self {
        case .newBudgets(let edit): !edit.isOutdated(in: ledger) && StartingStagesEdit(in: ledger) != nil
        case .budget(let edit):
            ledger.budgets.contains {
                $0.path == edit.original.path && $0.stages == edit.original.stages
            }
        }
    }

    public mutating func resume(_ old: StageEdit) {}

    /// 行のどれかの内容。入力が変わったことに気付くために使う
    public var rows: [[NewStage]] {
        switch self {
        case .newBudgets(let edit): [edit.stages]
        case .budget(let edit): edit.flows.map(\.stages)
        }
    }
}
