import Foundation

/// すでにある予算を変えるときの入力
public struct BudgetEdit: Identifiable, Sendable {
    /// 予算の中の、段階が並ぶ 1 か所
    public struct Flow: Identifiable, Sendable {
        /// 予算と段階の間に置かれた階層。省略されていれば `nil`
        public let name: String?
        public var stages: [NewStage]

        public var id: String? { name }
    }

    public let id = UUID()
    public var name: String
    /// 空なら、残額を計算しない予算にする
    public var amount: String
    public var flows: [Flow]
    /// 編集を始めたときの内容
    public let original: Budget

    /// ルート自身が予算なら `nil`。名前を変えると、管理するフォルダを見失う
    public init?(_ budget: Budget) {
        guard !budget.path.components.isEmpty else { return nil }
        original = budget
        name = budget.name
        amount = budget.amount.map(NewBudget.text(of:)) ?? ""
        var seen: Set<String?> = []
        flows = budget.stages.map(\.flow).filter { seen.insert($0).inserted }.map { flow in
            Flow(name: flow, stages: budget.stages(inFlow: flow).map(NewStage.init))
        }
    }

    /// 変えるフォルダと、一緒に直すファイルの内容
    public struct Plan: Hashable, Sendable {
        /// 変えた後の予算の位置
        public let budget: FolderPath
        /// 行う順。予算のフォルダは最後に変える
        public let renames: [FolderRename]
        /// 段階の名前の対応。名前が変わらない段階も含む。どれも変わらなければ空
        public let stageNames: [StageRename]

        public var isEmpty: Bool { renames.isEmpty }
    }

    /// 変えるフォルダを決める。読み直して、入力したとおりの予算にならないものは変えない。
    ///
    /// - Parameter rootName: ルートの名前。金額が付いていると、中の予算の読まれ方が変わる
    public func plan(
        in ledger: Ledger, rootName: String, excluded: [FolderPath] = []
    ) throws(BudgetProblem) -> Plan {
        // 開いている間にほかで変わったものを、古い内容に戻さない
        guard let current = ledger.budgets.first(where: { $0.path == original.path }),
            Set(current.stages) == Set(original.stages)
        else { throw .changedElsewhere }

        let folderName = try budgetFolderName()
        let budget = FolderPath(original.path.parent.components + [folderName])
        var stageRenames: [FolderRename] = []
        var stageNames: [StageRename] = []
        var stages: [StageFolder] = []
        for flow in flows {
            try checkRepeats(in: flow)
            for stage in flow.stages {
                guard let folder = stage.folder else { continue }
                let new = try renamed(folder, to: stage.trimmedName)
                if new.path != folder.path {
                    stageRenames.append(FolderRename(from: folder.path, to: new.path))
                }
                stageNames.append(StageRename(from: folder.stage.name, to: new.stage.name))
                stages.append(new)
            }
        }
        guard var renames = stageRenames.ordered() else { throw .tangledNames }
        if budget != original.path { renames.append(FolderRename(from: original.path, to: budget)) }

        if let taken = ledger.budgets.first(where: { $0.path != original.path && $0.path.key == budget.key })
        {
            throw .nameTaken(taken.path)
        }
        let excluded = excluded.map { $0.relocated(by: renames) }
        var expected = Budget(path: budget, name: name.normalized, amount: try readAmount())
        expected.stages = stages.map {
            StageFolder(
                path: FolderPath(budget.components + $0.path.components.dropFirst(budget.components.count)),
                stage: $0.stage, flow: $0.flow)
        }
        guard !expected.isExcluded(by: excluded) else { throw .excluded }
        if !renames.isEmpty {
            guard Ledger.reads([expected], rootName: rootName, excluded: excluded) else { throw .misread }
        }
        try checkRules(current.rules, after: stageNames)
        let isRenamingStages = stageNames.contains { $0.from != $0.to }
        return Plan(budget: budget, renames: renames, stageNames: isRenamingStages ? stageNames : [])
    }

    private func readAmount() throws(BudgetProblem) -> Amount? { try NewBudget.amount(from: amount) }

    /// 名前も金額も変わらなければ、書き方が標準と違っていてもそのまま残す
    private func budgetFolderName() throws(BudgetProblem) -> String {
        let name = name.normalized
        guard !name.isEmpty else { throw .missingName }
        let amount = try readAmount()
        guard name != original.name || amount != original.amount else { return original.path.name ?? "" }
        let folderName = NewBudget.folderName(name, amount: amount)
        try NewBudget.check(folderName)
        return folderName
    }

    /// 番号と枝を残して、名前だけを変える
    private func renamed(_ folder: StageFolder, to name: String) throws(BudgetProblem) -> StageFolder {
        guard name != folder.stage.name else { return folder }
        guard !name.isEmpty else { throw .missingStageName }
        let folderName = folder.stage.folderName(renamedTo: name)
        try NewBudget.check(folderName)
        guard let stage = Stage(folderName: folderName), stage.number == folder.stage.number,
            stage.branch == folder.stage.branch
        else { throw .misread }
        return StageFolder(
            path: FolderPath(folder.path.parent.components + [folderName]), stage: stage, flow: folder.flow)
    }

    /// 元から同じ名前だった段階は、そのままにしてよい
    private func checkRepeats(in flow: Flow) throws(BudgetProblem) {
        let byKey = Dictionary(grouping: flow.stages) { NewBudget.key(of: $0.trimmedName) }
        for stage in flow.stages {
            let same = byKey[NewBudget.key(of: stage.trimmedName)] ?? []
            guard Set(same.map { $0.folder?.stage.name }).count <= 1 else {
                throw .repeatedStage(stage.trimmedName)
            }
        }
    }

    /// 段階の決めごとは名前で書くので、違う流れの段階を同じ名前にすると、片方の決めごとが変わる
    private func checkRules(_ rules: BalanceRules, after names: [StageRename]) throws(BudgetProblem) {
        guard names.contains(where: { $0.from != $0.to }) else { return }
        for (name, sources) in Dictionary(grouping: names, by: \.to)
        where Set(sources.map { rules[$0.from] ?? true }).count > 1 {
            throw .mixedRules(name)
        }
        var rules = rules
        if let name = rules.rename(names) { throw .unwritableStage(name) }
    }
}

/// まとまりの名前を変えるときの入力
public struct PeriodRename: Identifiable, Sendable {
    public let path: FolderPath
    public var name: String

    public var id: FolderPath { path }

    /// まとまりが省略されていれば `nil`
    public init?(_ path: FolderPath) {
        guard let name = path.name else { return nil }
        self.path = path
        self.name = name
    }

    /// - Returns: 変えるフォルダ。名前が変わらなければ `nil`
    public func plan(
        in ledger: Ledger, rootName: String, excluded: [FolderPath] = []
    ) throws(BudgetProblem) -> FolderRename? {
        let budgets = ledger.budgets.filter { $0.path != path && $0.path.isInside(path) }
        guard !budgets.isEmpty else { throw .changedElsewhere }
        let name = name.normalized
        guard !name.isEmpty else { throw .missingPeriodName }
        try NewBudget.check(name)
        let new = FolderPath(path.parent.components + [name])
        guard new != path else { return nil }
        let others = ledger.budgets.filter { !$0.path.isInside(path) }
        if others.contains(where: { $0.path.key.starts(with: new.key) }) { throw .nameTaken(new) }
        let rename = FolderRename(from: path, to: new)
        let excluded = excluded.map { $0.relocated(by: [rename]) }
        let expected = budgets.map { budget in
            var moved = Budget(
                path: budget.path.relocated(by: [rename]), name: budget.name, amount: budget.amount)
            moved.stages = budget.stages.map {
                StageFolder(path: $0.path.relocated(by: [rename]), stage: $0.stage, flow: $0.flow)
            }
            return moved
        }
        guard !expected.contains(where: { $0.isExcluded(by: excluded) }) else { throw .excluded }
        guard Ledger.reads(expected, rootName: rootName, excluded: excluded) else { throw .misread }
        return rename
    }
}

extension Budget {
    fileprivate func isExcluded(by excluded: [FolderPath]) -> Bool {
        excluded.contains { path in stages.contains { $0.path.isInside(path) } }
    }
}

extension String {
    /// フォルダ名に使う形
    fileprivate var normalized: String {
        trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }
}
