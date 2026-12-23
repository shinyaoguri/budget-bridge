/// 1 つの予算の残額。円だけで計算する。
public struct Balance: Hashable, Sendable {
    /// 予算の金額
    public let budget: Int
    /// 残額から引く、完了した案件の合計。確定分
    public let settled: Int
    /// 残額から引く、まだ完了していない案件の合計。未確定分
    public let pending: Int
    /// 検討中の案件の合計。残額からは引かない
    public let considering: Int
    /// 手続き中か完了なのに、引かないと決めた案件の合計
    public let withheld: Int
    /// 残額に関わるのに、計算に入れられなかったもの。空でなければ、残額は「不完全」
    public let uncounted: [FolderPath]

    /// 使える残り
    public var remaining: Int { budget - settled - pending }
    /// 検討中のものをすべて買った場合の残り
    public var remainingIfPurchased: Int { remaining - considering }
    public var isIncomplete: Bool { !uncounted.isEmpty }
}

extension Ledger {
    /// 金額の無い予算なら `nil`
    public func balance(of budget: Budget) -> Balance? {
        guard let amount = budget.amount else { return nil }
        var (settled, pending, considering, withheld) = (0, 0, 0, 0)
        var uncounted: [FolderPath] = []

        for item in budget.cases {
            let deducts = budget.rules.deducts(item.stage)
            // 推測した金額では計算しない
            guard let amount = item.name.amount, !item.issues.contains(where: \.affectsAmount) else {
                if deducts { uncounted.append(item.path) }
                continue
            }
            switch (item.stage.phase, deducts) {
            case (.completed, true): settled += amount.yen
            case (_, true): pending += amount.yen
            case (.considering, false): considering += amount.yen
            case (.inProgress, false), (.completed, false): withheld += amount.yen
            case (.dismissed, false): break
            }
        }
        uncounted += unread.filter { $0.isInside(budget.path) }
        uncounted += reviews.filter { $0.reason.affectsBalance && $0.path.isInside(budget.path) }.map(\.path)

        return Balance(
            budget: amount.yen,
            settled: settled,
            pending: pending,
            considering: considering,
            withheld: withheld,
            uncounted: uncounted)
    }
}

extension Review.Reason {
    /// 数えられていない案件があるか、引く段階を決めきれないかもしれない
    var affectsBalance: Bool {
        switch self {
        case .caseOutsideStage, .stageWithoutNumber, .singleStage, .looseDocument, .balanceRules: true
        case .name, .duplicateName, .noBudgetAmount, .noCompletedStage, .missingDate: false
        }
    }
}
