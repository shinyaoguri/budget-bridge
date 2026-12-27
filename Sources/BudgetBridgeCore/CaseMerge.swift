import Foundation

/// 案件の中身を、すでにある別の案件へまとめるための選択 (docs/decisions/0151)
public struct CaseMerge: Identifiable, Sendable {
    public let id = UUID()
    /// 中身を移す案件。まとめると無くなる
    public private(set) var source: LocatedCase
    /// まとめる先の案件。名前は変えない
    public var target: FolderPath?
    /// まとめる先を探す文字
    public var query = ""
    private var index: CaseSearchIndex
    private var isSourceMissing = false

    public init(_ source: LocatedCase, in ledger: Ledger) {
        self.source = source
        index = CaseSearchIndex(ledger)
    }

    /// 読み直した結果に合わせる。選んだ案件が無くなっていれば、選んでいないことにする
    public mutating func follow(_ ledger: Ledger) {
        index.follow(ledger, renames: [])
        let cards = ledger.cards
        isSourceMissing = !cards.contains { $0.id == source.id }
        if !cards.contains(where: { $0.id == target }) { target = nil }
    }

    /// まとめる先に選べる案件。同じ予算のものを先に、それぞれ日付の新しい順に並べる
    public var candidates: [FoundCase] {
        let found = index.results(for: CaseQuery(query)).filter { $0.id != source.id }
        return found.filter { $0.card.budgetPath == source.budgetPath }
            + found.filter { $0.card.budgetPath != source.budgetPath }
    }

    /// まとめる先に決まった案件
    public func destination() throws(CaseMergeProblem) -> LocatedCase {
        guard !isSourceMissing else { throw .sourceMissing }
        guard let target, target != source.id,
            // 選んだ後に打ち変えて一覧から外れても、選んだままにする
            let found = index.results(for: nil).first(where: { $0.id == target })
        else { throw .noTarget }
        return found.card
    }
}

/// まだまとめられない理由
public enum CaseMergeProblem: Error, Hashable, Sendable {
    case noTarget
    /// 選んでいる間に、まとめる案件が無くなった
    case sourceMissing
}

extension CaseName {
    /// まとめると、片方の値だけが残る項目
    public enum MergedField: CaseIterable, Sendable {
        case date, foreignAmount, amount, labels
    }

    /// 値の違う項目。ラベルの順番の違いは数えない
    public func fieldsDiffering(from other: CaseName) -> Set<MergedField> {
        Set(
            MergedField.allCases.filter { field in
                switch field {
                case .date: date != other.date
                case .foreignAmount: foreignAmount != other.foreignAmount
                case .amount: amount != other.amount
                case .labels: Set(labels) != Set(other.labels)
                }
            })
    }
}
