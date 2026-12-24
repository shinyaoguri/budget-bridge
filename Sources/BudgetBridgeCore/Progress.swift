/// 案件がどこまで進んだか。段階の番号や名前ではなく、並びと、残額から引くかどうかだけで決める
/// (docs/decisions/0101)。
public enum CaseProgress: Hashable, Sendable {
    /// まだ引いていないが、この先に引く段階がある
    case considering
    /// 引いていて、この先にも引く段階がある。手続きの途中
    case underway
    /// 引いていて、この先に引く段階が無い
    case finished
    /// 引いておらず、この先にも引く段階が無い。見送りなど
    case dropped
}

/// 手続きの途中の案件
public struct UnderwayCase: Hashable, Sendable, Identifiable {
    public let card: Board.Card
    public let budgetName: String
    /// 予算を置いているまとまり。省略されていれば `nil`
    public let period: String?
    /// 次に進む段階。見送りのように、手続きを止める段階は含まない
    public let next: [Stage]

    public var id: FolderPath { card.id }
    public var name: CaseName { card.item.name }
}

extension StageOrder {
    /// `stage` にある案件がどこまで進んだか
    public func progress(at stage: Stage) -> CaseProgress {
        switch (stage.deducts, leadsToDeduction.contains(stage)) {
        case (false, true): .considering
        case (true, true): .underway
        case (true, false): .finished
        case (false, false): .dropped
        }
    }

    /// 次に進む段階のうち、手続きを続けるもの
    func continuing(after stage: Stage) -> [Stage] {
        next(after: stage).filter { $0.deducts || leadsToDeduction.contains($0) }
    }
}

extension Budget {
    /// 案件と、その案件のある流れの段階の並び
    private var casesInOrder: [(item: Case, order: StageOrder)] {
        let orders = Dictionary(grouping: stages, by: \.flow).mapValues { StageOrder($0.map(\.stage)) }
        return cases.compactMap { item in orders[item.flow].map { (item, $0) } }
    }

    /// これから買うかもしれない案件
    var considering: [Case] {
        casesInOrder.filter { $0.order.progress(at: $0.item.stage) == .considering }.map(\.item)
    }

    var underway: [UnderwayCase] {
        casesInOrder.filter { $0.order.progress(at: $0.item.stage) == .underway }.map { item, order in
            UnderwayCase(
                card: Board.Card(item: item, budgetPath: path), budgetName: name, period: period,
                next: order.continuing(after: item.stage))
        }
    }
}

extension Ledger {
    /// すべての予算の、手続きの途中の案件。長くかかっているものに気付けるように、カンバンと同じ、
    /// 日付の古い順に並べる。日付の無いものは後ろ
    public var underway: [UnderwayCase] {
        budgets.flatMap(\.underway).sorted { Board.isOrderedBefore($0.card, $1.card) }
    }
}
