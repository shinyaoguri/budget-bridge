import Foundation

/// すでにある予算を変えるときの入力
public struct BudgetEdit: Identifiable, Sendable {
    /// 予算の中の、段階が並ぶ 1 か所
    public struct Flow: Identifiable, Sendable {
        /// 予算と段階の間に置かれた階層。省略されていれば `nil`
        public let name: String?
        /// 段階のフォルダを置く場所
        let path: FolderPath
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
            let stages = budget.stages(inFlow: flow)
            return Flow(
                name: flow, path: stages.first?.path.parent ?? budget.path, stages: stages.map(NewStage.init))
        }
    }

    /// この段階を残額から引くか。
    ///
    /// 人が選ぶまでは、今の設定のままにする。新しい段階と、行の無い段階は、入力した名前の行に合わせる。
    /// ただし、すでにある段階は、ほかの段階のための行を引き継がない。改名しただけで残額が変わってしまう。
    public func deducts(_ stage: NewStage) -> Bool {
        if let deducts = stage.deducts ?? stage.origin.flatMap({ original.rules[$0] }) { return deducts }
        let name = stage.normalizedName
        if stage.folder != nil, original.stages.contains(where: { $0.stage.name == name }) { return true }
        return original.rules[name] ?? true
    }

    /// 残額から引くかどうかを決める。設定は名前で書くので、流れが違っても、同じ名前の段階は一緒に変わる
    public mutating func setDeducts(_ deducts: Bool, for stage: NewStage) {
        for flow in flows.indices {
            for index in flows[flow].stages.indices {
                let other = flows[flow].stages[index]
                // 名前の無い行どうしは、同じ段階ではない
                let isSame = !stage.normalizedName.isEmpty && other.normalizedName == stage.normalizedName
                if isSame || other.id == stage.id { flows[flow].stages[index].deducts = deducts }
            }
        }
    }

    /// 消してよい段階か。中に案件などがあれば消せない
    ///
    /// ここで分かるのは、読み取ったものだけ。ほかのファイルがあるかは、消す直前に確かめる。
    public func canRemove(_ stage: NewStage, in ledger: Ledger, excluded: [FolderPath] = []) -> Bool {
        guard let path = stage.folder?.path else { return true }
        let known = ledger.budgets.flatMap(\.cases).map(\.path) + ledger.reviews.map(\.path) + ledger.unread
        return !(known + excluded).contains { $0.isInside(path) }
    }

    /// 変えるフォルダと、一緒に直すファイルの内容
    public struct Plan: Hashable, Sendable {
        /// 変えた後の予算の位置
        public let budget: FolderPath
        /// 消す空の段階。改名より先に行う
        public let removed: [FolderPath]
        /// 行う順。予算のフォルダは最後に変える
        public let renames: [FolderRename]
        /// 新しく作る段階。段階の改名の後、予算の改名の前に行う
        public let created: [FolderPath]
        /// 段階の名前の対応。名前が変わらない段階も含む。どれも変わらなければ空
        public let stageNames: [StageRename]
        /// 名前を合わせた後の、残額から引くかどうかの変更
        public let rules: [RuleChange]

        public var isEmpty: Bool {
            removed.isEmpty && renames.isEmpty && created.isEmpty && rules.isEmpty
        }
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

        let budget = FolderPath(original.path.parent.components + [try budgetFolderName()])
        var stages: [(row: NewStage, new: StageFolder)] = []
        for flow in flows { stages += try folders(in: flow) }
        let stageRenames = stages.compactMap { row, new in
            row.folder.flatMap { $0.path == new.path ? nil : FolderRename(from: $0.path, to: new.path) }
        }
        guard var renames = stageRenames.ordered() else { throw .tangledNames }
        if budget != original.path { renames.append(FolderRename(from: original.path, to: budget)) }
        let kept = Set(stages.compactMap(\.row.folder))
        let removed = original.stages.filter { !kept.contains($0) }
        for stage in removed where !canRemove(NewStage(stage), in: ledger, excluded: excluded) {
            throw .stageNotEmpty(stage.stage.name)
        }

        if let taken = ledger.budgets.first(where: { $0.path != original.path && $0.path.key == budget.key })
        {
            throw .nameTaken(taken.path)
        }
        let excluded = excluded.map { $0.relocated(by: renames) }
        var expected = Budget(path: budget, name: name.normalized, amount: try readAmount())
        expected.stages = stages.map { _, new in
            StageFolder(
                path: FolderPath(budget.components + new.path.components.dropFirst(budget.components.count)),
                stage: new.stage, flow: new.flow)
        }
        guard !expected.isExcluded(by: excluded) else { throw .excluded }
        // 金額があれば 1 つでも読めるが、作るときと同じく 2 つ以上にする。元から 1 つなら、そのままでよい
        let isShort = flows.contains { flow in
            stages.count { $0.new.flow == flow.name } < min(2, original.stages(inFlow: flow.name).count)
        }
        guard !isShort else { throw .tooFewStages }
        let created = stages.filter { $0.row.folder == nil }.map(\.new.path)
        if !removed.isEmpty || !renames.isEmpty || !created.isEmpty {
            guard Ledger.reads([expected], rootName: rootName, excluded: excluded) else {
                // 段階が 1 つのままで、金額だけを消したとき
                throw stages.count < 2 ? .tooFewStages : .misread
            }
        }
        let names = stages.compactMap { row, new in
            row.folder.map { StageRename(from: $0.stage.name, to: new.stage.name) }
        }
        let stageNames = names.contains { $0.from != $0.to } ? names : []
        return Plan(
            budget: budget, removed: removed.map(\.path), renames: renames, created: created,
            stageNames: stageNames,
            rules: try ruleChanges(
                from: current.rules, renaming: stageNames, stages: stages.map { ($0.new.stage.name, $0.row) },
                removed: removed.map(\.stage.name)))
    }

    /// 並べた順の、変えた後の段階のフォルダ。予算の名前は変える前のままにする。
    ///
    /// 名前だけが変わるなら、番号を変えない。足すか、並べ替えるか、枝を変えたら、流れの中の番号を振り直す。
    private func folders(in flow: Flow) throws(BudgetProblem) -> [(row: NewStage, new: StageFolder)] {
        // 足しただけで名前の無い行は作らない
        let rows = flow.stages.filter { $0.folder != nil || !$0.trimmedName.isEmpty }
        guard rows.allSatisfy({ !$0.trimmedName.isEmpty }) else { throw .missingStageName }
        try checkRepeats(in: rows)
        let folders = rows.compactMap(\.folder)
        let order = original.stages(inFlow: flow.name).filter(folders.contains)
        var numbered: [String]?
        if folders != order
            || rows.contains(where: { $0.folder == nil || $0.branch != $0.folder?.stage.branch })
        {
            numbered = Stage.folderNames(for: rows.map { ($0.trimmedName, $0.branch) })
            if numbered == nil { throw .tooManyStages }
        }
        var result: [(row: NewStage, new: StageFolder)] = []
        for (index, row) in rows.enumerated() {
            let folderName =
                numbered?[index] ?? row.folder?.stage.folderName(renamedTo: row.trimmedName) ?? ""
            try NewBudget.check(folderName)
            guard let stage = Stage(folderName: folderName), stage.branch == row.branch,
                stage.name == row.normalizedName
            else { throw .misread }
            // 番号も名前も変わらなければ、書き方が標準と違っていてもそのまま残す
            if let folder = row.folder, folder.stage == stage {
                result.append((row, folder))
            } else {
                result.append(
                    (row, StageFolder(path: flow.path.appending(folderName), stage: stage, flow: flow.name)))
            }
        }
        return result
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

    /// 元から同じ名前だった段階は、そのままにしてよい
    private func checkRepeats(in rows: [NewStage]) throws(BudgetProblem) {
        let byKey = Dictionary(grouping: rows) { NewBudget.key(of: $0.trimmedName) }
        for row in rows {
            let same = byKey[NewBudget.key(of: row.trimmedName)] ?? []
            let isKept = same.allSatisfy { $0.folder != nil } && Set(same.map(\.origin)).count == 1
            guard same.count == 1 || isKept else { throw .repeatedStage(row.trimmedName) }
        }
    }

    /// 画面に出したとおりに、残額から引くかどうかを決める行。変わらない段階は含まない
    private func ruleChanges(
        from rules: BalanceRules, renaming names: [StageRename], stages: [(name: String, row: NewStage)],
        removed: [String]
    ) throws(BudgetProblem) -> [RuleChange] {
        var wanted: [String: Bool] = [:]
        for (name, row) in stages {
            let deducts = deducts(row)
            // 決めごとは名前で書くので、違う流れの段階を同じ名前にすると、片方の決めごとが変わる
            guard wanted[name] ?? deducts == deducts else { throw .mixedRules(name) }
            wanted[name] = deducts
        }
        var rules = rules
        if let name = rules.rename(names) { throw .unwritableStage(name) }
        var changes: [RuleChange] = []
        var seen: Set<String> = []
        for (name, _) in stages where seen.insert(name).inserted {
            guard let deducts = wanted[name], deducts != (rules[name] ?? true) else { continue }
            // 書かれていない段階は引くので、引くなら行を残さない
            changes.append(RuleChange(stage: name, old: rules[name], new: deducts ? nil : false))
        }
        // 消した段階の行が残ると、見つからない段階として残額が不完全になる
        for name in removed where rules[name] != nil && seen.insert(name).inserted {
            changes.append(RuleChange(stage: name, old: rules[name], new: nil))
        }
        // 項目が一度も無くならない順にする。無くなると、後の文章が項目と読まれることがある
        changes = changes.filter { $0.new != nil } + changes.filter { $0.new == nil }
        if let name = rules.apply(changes) { throw .unwritableStage(name) }
        return changes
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
