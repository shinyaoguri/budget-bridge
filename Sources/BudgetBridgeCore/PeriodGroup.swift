/// 同じまとまりに置かれた予算
public struct PeriodGroup: Hashable, Sendable {
    /// まとまりのフォルダ。予算がルートの直下にあれば空
    public let path: FolderPath
    public let budgets: [Budget]
    /// 残額がマイナスか「不完全」の予算がある。畳んでいても見落とさないように、見出しで知らせる
    public let needsAttention: Bool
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
            return PeriodGroup(
                path: path, budgets: budgets,
                needsAttention: budgets.compactMap(balance(of:)).contains {
                    $0.remaining < 0 || $0.isIncomplete
                })
        }
    }
}
