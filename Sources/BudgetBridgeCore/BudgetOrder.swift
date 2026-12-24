import Foundation

/// 人が並べ替えた、予算の順番。
///
/// 見た目の好みなので、フォルダには書かない (docs/decisions/0167)。並べ替えていないまとまりの予算は入れない
public struct BudgetOrder: Hashable, Sendable {
    public private(set) var paths: [FolderPath]

    public init(_ paths: [FolderPath] = []) { self.paths = paths }

    /// このまとまりの予算を並べ替えてあるか
    public func isArranged(in period: FolderPath) -> Bool { paths.contains { $0.parent == period } }

    /// このまとまりの予算を、渡した順にする。空なら名前の順に戻す
    public mutating func arrange(_ budgets: [FolderPath], in period: FolderPath) {
        paths.removeAll { $0.parent == period }
        paths += budgets.filter { $0.parent == period }
    }

    public mutating func relocate(by renames: [FolderRename]) {
        paths = paths.map { $0.relocated(by: renames) }
    }
}

extension Ledger {
    /// 同じまとまりの予算を並べ替える。まとまりの順番は変えない。
    ///
    /// `order` に無い予算は、後から増えたものとして、名前の順で最後に置く
    public mutating func arrange(by order: BudgetOrder) {
        let ranks = Dictionary(zip(order.paths, 0...)) { first, _ in first }
        let positions = Dictionary(grouping: budgets.indices) { budgets[$0].path.parent }
        for indices in positions.values {
            let arranged = indices.map { budgets[$0] }.sorted { lhs, rhs in
                switch (ranks[lhs.path], ranks[rhs.path]) {
                case (let left?, let right?): left < right
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil):
                    (lhs.path.name ?? "").localizedStandardCompare(rhs.path.name ?? "") == .orderedAscending
                }
            }
            for (index, budget) in zip(indices, arranged) { budgets[index] = budget }
        }
    }
}
