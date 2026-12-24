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
    /// 形式の番号を読めているか。読めていなければ、知らない規則で書かれているかもしれないので「不完全」
    public var isFormatKnown = true

    /// 使える残り
    public var remaining: Int { budget - deducted }
    public var isIncomplete: Bool { !uncounted.isEmpty || !isFormatKnown }
    /// 予算のうち引いた割合。超えていれば 1 より大きい。0 円の予算なら `nil`
    public var usedRatio: Double? { budget > 0 ? Double(deducted) / Double(budget) : nil }
}

extension Budget {
    /// 残額から引く 1 件
    struct Deduction: Hashable {
        let date: CalendarDate?
        let yen: Int
    }

    /// 残額から引く案件。金額を決めきれないものは含まない。残額と推移が食い違わないよう、ここだけで選ぶ
    var deductions: [Deduction] {
        cases.filter(\.stage.deducts).compactMap { item in
            item.countableAmount.map { Deduction(date: item.name.date, yen: $0.yen) }
        }
    }
}

extension Ledger {
    /// 金額の無い予算なら `nil`
    public func balance(of budget: Budget) -> Balance? {
        guard let amount = budget.amount else { return nil }
        var notDeducted = 0
        var uncounted: [FolderPath] = []

        for item in budget.cases {
            let deducts = item.stage.deducts
            guard let amount = item.countableAmount else {
                if deducts { uncounted.append(item.path) }
                continue
            }
            if !deducts { notDeducted += amount.yen }
        }
        uncounted += unread.filter { $0.isInside(budget.path) }
        uncounted += reviews.filter { $0.reason.affectsBalance && $0.path.isInside(budget.path) }.map(\.path)

        return Balance(
            budget: amount.yen,
            deducted: budget.deductions.reduce(0) { $0 + $1.yen },
            notDeducted: notDeducted,
            uncounted: uncounted,
            isFormatKnown: format == .supported)
    }
}

extension Review.Reason {
    /// 数えられていない案件があるか、引く段階を決めきれないかもしれない
    var affectsBalance: Bool {
        switch self {
        case .caseOutsideStage, .stageWithoutNumber, .singleStage, .looseDocument, .unclosedStageMark: true
        case .name, .duplicateName: false
        }
    }
}
