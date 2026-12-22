/// 1 つの予算の残額。円だけで計算する。
public struct Balance: Hashable, Sendable {
    /// 予算の金額
    public let budget: Int
    /// 完了した案件の合計。確定分
    public let settled: Int
    /// 手続き中の案件の合計。未確定分
    public let pending: Int
    /// 検討中の案件の合計。残額からは引かない
    public let considering: Int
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
        var totals: [Stage.Phase: Int] = [:]
        var uncounted: [FolderPath] = []

        for item in budget.cases where item.stage.phase != .dismissed {
            // 推測した金額では計算しない
            if let amount = item.name.amount, !item.issues.contains(where: \.affectsAmount) {
                totals[item.stage.phase, default: 0] += amount.yen
            } else if item.stage.phase != .considering {
                uncounted.append(item.path)
            }
        }
        uncounted += unread.filter { $0.isInside(budget.path) }
        uncounted += reviews.filter { $0.reason.hidesCases && $0.path.isInside(budget.path) }.map(\.path)

        return Balance(
            budget: amount.yen,
            settled: totals[.completed, default: 0],
            pending: totals[.inProgress, default: 0],
            considering: totals[.considering, default: 0],
            uncounted: uncounted)
    }
}

extension Review.Reason {
    /// 案件として数えられていないものが、ここにあるかもしれない
    var hidesCases: Bool {
        switch self {
        case .caseOutsideStage, .stageWithoutNumber, .singleStage, .looseDocument: true
        case .name, .duplicateName, .noBudgetAmount, .noCompletedStage, .missingDate: false
        }
    }
}
