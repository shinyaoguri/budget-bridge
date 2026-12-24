/// 同じまとまりに置かれた予算
public struct PeriodGroup: Hashable, Sendable {
    /// まとまりのフォルダ。予算がルートの直下にあれば空
    public let path: FolderPath
    public let budgets: [Budget]
    /// 金額のある予算の残額を足したもの。金額のある予算が無ければ `nil`
    public let total: Balance?
    /// 金額が無く、`total` に足していない予算の数
    public let budgetsWithoutAmount: Int
    /// 残額がマイナスか「不完全」の予算がある。畳んでいるときや、合計ではプラスになるときも
    /// 見落とさないように、見出しで知らせる
    public let needsAttention: Bool
}

extension Balance {
    /// 残額の合計。マイナスの予算も、そのまま足す
    init?(sumOf balances: [Balance]) {
        guard !balances.isEmpty else { return nil }
        self.init(
            budget: balances.reduce(0) { $0 + $1.budget },
            deducted: balances.reduce(0) { $0 + $1.deducted },
            notDeducted: balances.reduce(0) { $0 + $1.notDeducted },
            considering: balances.reduce(0) { $0 + $1.considering },
            consideringUncounted: balances.reduce(0) { $0 + $1.consideringUncounted },
            uncounted: balances.flatMap(\.uncounted),
            isFormatKnown: balances.allSatisfy(\.isFormatKnown))
    }
}

extension Ledger {
    /// 予算をまとまりごとに分ける。まとまりも予算も、`budgets` に出てくる順に並べる
    public var periodGroups: [PeriodGroup] {
        var order: [FolderPath] = []
        var groups: [FolderPath: [Budget]] = [:]
        for budget in budgets {
            let period = budget.path.parent
            if groups[period] == nil { order.append(period) }
            groups[period, default: []].append(budget)
        }
        return order.map { path in
            let budgets = groups[path] ?? []
            let balances = budgets.compactMap(balance(of:))
            return PeriodGroup(
                path: path, budgets: budgets,
                total: Balance(sumOf: balances),
                budgetsWithoutAmount: budgets.count - balances.count,
                needsAttention: balances.contains { $0.remaining < 0 || $0.isIncomplete })
        }
    }
}
