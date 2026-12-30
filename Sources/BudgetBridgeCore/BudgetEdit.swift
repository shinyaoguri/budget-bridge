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
    /// 期間とラベル付きの日付。メモを書き換えてよいと分からなければ `nil`
    public var schedule: ScheduleDraft?
    /// 編集を始めたときの、予算のメモ
    public let originalMemo: BudgetMemo?
    /// 編集を始めたときの内容
    public let original: Budget

    /// 名前と金額を変えられるか。ルート自身が予算なら、フォルダの名前を変えると管理するフォルダを見失う
    public var canRename: Bool { !original.path.components.isEmpty }

    /// - Parameter memo: 予算のフォルダのメモ。置いていなければ `nil`
    public init(_ budget: Budget, memo: BudgetMemo? = nil) {
        originalMemo = memo
        schedule = ScheduleDraft(memo: memo)
        original = budget
        name = budget.name
        amount = budget.amount.map(NewBudget.text(of:)) ?? ""
        flows = budget.flows.map { flow in
            let stages = budget.stages(inFlow: flow)
            return Flow(
                name: flow, path: stages.first?.path.parent ?? budget.path, stages: stages.map(NewStage.init))
        }
    }

    /// 段階の行を、開いたときから変えたか
    var hasChangedStages: Bool {
        flows.map { $0.stages.map(\.content) }
            != BudgetEdit(original).flows.map { $0.stages.map(\.content) }
    }

    /// 消してよい段階か。中に案件などがあれば消せない
    ///
    /// ここで分かるのは、読み取ったものだけ。ほかのファイルがあるかは、消す直前に確かめる。
    public func canRemove(_ stage: NewStage, in ledger: Ledger) -> Bool {
        guard let path = stage.folder?.path else { return true }
        // 段階の中の案件は、必ずその予算のもの
        let holdsCase = ledger.budgets.contains { budget in
            path.isInside(budget.path) && budget.cases.contains { $0.path.isInside(path) }
        }
        return !holdsCase && !ledger.misreadings.contains { $0.path.isInside(path) }
            && !(ledger.excluded + ledger.unread).contains { $0.isInside(path) }
    }

    /// 変えるフォルダ
    public struct Plan: Hashable, Sendable {
        /// 変えた後の予算の位置
        public let budget: FolderPath
        /// 消す空の段階。改名より先に行う
        public let removed: [FolderPath]
        /// 行う順。予算のフォルダは最後に変える
        public let renames: [FolderRename]
        /// 新しく作る段階。段階の改名の後、予算の改名の前に行う
        public let created: [FolderPath]
        /// 変えた後の、予算のメモ。変えなければ `nil`
        public let memo: String?
        public var isEmpty: Bool {
            removed.isEmpty && renames.isEmpty && created.isEmpty && memo == nil
        }
    }

    /// 変えるフォルダを決める。読み直して、入力したとおりの予算にならないものは変えない。
    ///
    /// - Parameter rootName: ルートの名前。金額が付いていると、中の予算の読まれ方が変わる
    public func plan(in ledger: Ledger, rootName: String) throws(BudgetProblem) -> Plan {
        // 開いている間にほかで変わったものを、古い内容に戻さない
        guard let current = ledger.budgets.first(where: { $0.path == original.path }),
            Set(current.stages) == Set(original.stages)
        else { throw .changedElsewhere }

        let budget = try budgetPath()
        var stages: [(row: NewStage, new: StageFolder)] = []
        for flow in flows { stages += try folders(in: flow) }
        let stageRenames = stages.compactMap { row, new in
            row.folder.flatMap { $0.path == new.path ? nil : FolderRename(from: $0.path, to: new.path) }
        }
        guard var renames = stageRenames.ordered() else { throw .tangledNames }
        if budget != original.path { renames.append(FolderRename(from: original.path, to: budget)) }
        let kept = Set(stages.compactMap(\.row.folder))
        let removed = original.stages.filter { !kept.contains($0) }
        for stage in removed where !canRemove(NewStage(stage), in: ledger) {
            throw .stageNotEmpty(stage.stage.name)
        }

        if let taken = ledger.budgets.first(where: { $0.path != original.path && $0.path.key == budget.key })
        {
            throw .nameTaken(taken.path)
        }
        var expected =
            canRename
            ? Budget(path: budget, name: name.normalized, amount: try readAmount())
            : Budget(path: budget, name: original.name, amount: original.amount)
        expected.stages = stages.map { _, new in
            StageFolder(
                path: FolderPath(budget.components + new.path.components.dropFirst(budget.components.count)),
                stage: new.stage, flow: new.flow)
        }
        // 金額があれば 1 つでも読めるが、作るときと同じく 2 つ以上にする。元から 1 つなら、そのままでよい
        let isShort = flows.contains { flow in
            stages.count { $0.new.flow == flow.name } < min(2, original.stages(inFlow: flow.name).count)
        }
        guard !isShort else { throw .tooFewStages }
        let created = stages.filter { $0.row.folder == nil }.map(\.new.path)
        if !removed.isEmpty || !renames.isEmpty || !created.isEmpty {
            guard Ledger.reads([expected], rootName: rootName) else {
                // 段階が 1 つのままで、金額だけを消したとき
                throw stages.count < 2 ? .tooFewStages : .misread
            }
        }
        let memo = try schedule?.newText(fiscalYear: original.fiscalYear)
        // 読み直せていないだけなら、書く直前に確かめる
        let found = ledger.budgetMemos[original.path]
        guard memo == nil || found == originalMemo || found == .unread else { throw .changedElsewhere }
        return Plan(
            budget: budget, removed: removed.map(\.path), renames: renames, created: created, memo: memo)
    }

    /// 並べた順の、変えた後の段階のフォルダ。予算の名前は変える前のままにする。
    ///
    /// 名前だけが変わるなら、番号を変えない。足すか、並べ替えるか、枝を変えたら、流れの中の番号を振り直す。
    private func folders(in flow: Flow) throws(BudgetProblem) -> [(row: NewStage, new: StageFolder)] {
        // 足しただけで名前の無い行は作らない
        let rows = flow.stages.filter { $0.folder != nil || !$0.trimmedName.isEmpty }
        guard rows.allSatisfy({ !$0.trimmedName.isEmpty }) else { throw .missingStageName }
        try checkRepeats(in: rows)
        try NewBudget.checkMarks(in: rows)
        let folders = rows.compactMap(\.folder)
        let order = original.stages(inFlow: flow.name).filter(folders.contains)
        var numbered: [String]?
        if folders != order
            || rows.contains(where: { $0.folder == nil || $0.branch != $0.folder?.stage.branch })
        {
            numbered = Stage.folderNames(for: rows.map { ($0.trimmedName, $0.branch, $0.deducts) })
            if numbered == nil { throw .tooManyStages }
        }
        var result: [(row: NewStage, new: StageFolder)] = []
        for (index, row) in rows.enumerated() {
            let folderName =
                numbered?[index] ?? row.folder?.stage.folderName(
                    renamedTo: row.trimmedName, deducts: row.deducts)
                ?? ""
            try NewBudget.check(folderName)
            guard let stage = Stage(folderName: folderName), stage.branch == row.branch,
                stage.name == row.normalizedName, stage.deducts == row.deducts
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

    private func budgetPath() throws(BudgetProblem) -> FolderPath {
        canRename ? original.path.parent.appending(try budgetFolderName()) : original.path
    }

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
            let isKept =
                same.allSatisfy { $0.folder != nil } && Set(same.map(\.folder?.stage.name)).count == 1
            guard same.count == 1 || isKept else { throw .repeatedStage(row.trimmedName) }
        }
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
    public func plan(in ledger: Ledger, rootName: String) throws(BudgetProblem) -> FolderRename? {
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
        let expected = budgets.map { budget in
            var moved = Budget(
                path: budget.path.relocated(by: [rename]), name: budget.name, amount: budget.amount)
            moved.stages = budget.stages.map {
                StageFolder(path: $0.path.relocated(by: [rename]), stage: $0.stage, flow: $0.flow)
            }
            return moved
        }
        guard Ledger.reads(expected, rootName: rootName) else { throw .misread }
        return rename
    }
}

extension String {
    /// フォルダ名に使う形
    fileprivate var normalized: String {
        trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }
}
