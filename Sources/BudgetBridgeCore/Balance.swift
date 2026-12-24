/// 1 つの予算の残額。円だけで計算する。
public struct Balance: Hashable, Sendable {
    /// 予算の金額
    public let budget: Int
    /// 残額から引く案件の合計
    public let deducted: Int
    /// 残額に入れない段階にある案件の合計
    public let notDeducted: Int
    /// 残額に関わるのに、計算に入れられなかったもの。空でなければ、残額は「不完全」
    public let uncounted: [FolderPath]

    /// 使える残り
    public var remaining: Int { budget - deducted }
    public var isIncomplete: Bool { !uncounted.isEmpty }
}

extension Ledger {
    /// 金額の無い予算なら `nil`
    public func balance(of budget: Budget) -> Balance? {
        guard let amount = budget.amount else { return nil }
        var (deducted, notDeducted) = (0, 0)
        var uncounted: [FolderPath] = []

        for item in budget.cases {
            let deducts = budget.rules.deducts(item.stage)
            // 推測した金額では計算しない
            guard let amount = item.name.amount, !item.issues.contains(where: \.affectsAmount) else {
                if deducts { uncounted.append(item.path) }
                continue
            }
            if deducts { deducted += amount.yen } else { notDeducted += amount.yen }
        }
        uncounted += unread.filter { $0.isInside(budget.path) }
        uncounted += reviews.filter { $0.reason.affectsBalance && $0.path.isInside(budget.path) }.map(\.path)

        return Balance(
            budget: amount.yen,
            deducted: deducted,
            notDeducted: notDeducted,
            uncounted: uncounted)
    }
}

extension Review.Reason {
    /// 数えられていない案件があるか、引く段階を決めきれないかもしれない
    var affectsBalance: Bool {
        switch self {
        case .caseOutsideStage, .stageWithoutNumber, .singleStage, .looseDocument, .balanceRules: true
        case .name, .duplicateName: false
        }
    }
}
