/// 案件のフォルダを、別の段階のフォルダへ移すこと。
public struct Move: Hashable, Sendable {
    public let item: FolderPath
    /// 移動先の段階のフォルダ
    public let stage: FolderPath

    public init(item: FolderPath, stage: FolderPath) {
        self.item = item
        self.stage = stage
    }

    /// 移した後の位置。名前は変えない
    public var result: FolderPath { FolderPath(stage.components + item.components.suffix(1)) }
}

/// 移動先を決められない理由。
public enum MoveProblem: Error, Hashable, Sendable {
    /// 移動先の予算に、その段階が無い
    case noStage(budget: String, stage: String)
    /// 当てはまる段階が 2 つ以上あり、どちらか決められない
    case ambiguousStage(budget: String, stage: String)
    /// 読み直している間に、案件か予算が無くなった
    case notFound
}

extension Ledger {
    /// 案件を、ある予算の、ある列の段階へ移すときの行き先を決める。
    ///
    /// 同じ流れの段階だけを見る。流れの分け方は予算ごとに違うことがあるので、
    /// 別の予算へ移すときに限り、流れが違っても段階が 1 つに決まればそこへ移す。
    /// 段階が無いときに、フォルダを作って補うことはしない。
    ///
    /// - Parameter budgetPath: `nil` なら、今と同じ予算
    /// - Returns: すでにそこにあれば `nil`
    public func move(
        _ item: FolderPath, to column: Board.Column.ID, inBudget budgetPath: FolderPath? = nil
    ) throws(MoveProblem) -> Move? {
        guard let source = budgets.first(where: { $0.cases.contains { $0.path == item } }),
            let found = source.cases.first(where: { $0.path == item }),
            let budget = budgets.first(where: { $0.path == budgetPath ?? source.path })
        else { throw .notFound }

        let sameName = budget.stages.filter { Board.Column.ID($0.stage) == column }
        // 同じ列に合わせられた段階が 2 つあっても、もうその中にあるなら動かさない
        if sameName.contains(where: { $0.path == item.parent }) { return nil }

        var candidates = sameName.filter { $0.flow == found.flow }
        if candidates.isEmpty, budget.path != source.path { candidates = sameName }
        guard let stage = candidates.first else {
            throw .noStage(budget: budget.name, stage: column.name)
        }
        guard candidates.count == 1 else {
            throw .ambiguousStage(budget: budget.name, stage: column.name)
        }
        return Move(item: item, stage: stage.path)
    }
}
