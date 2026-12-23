/// フォルダの木を読んだ結果。
public struct Ledger: Hashable, Sendable {
    public var budgets: [Budget] = []
    /// 書き間違いかもしれず、人に確かめたいもの
    public var reviews: [Review] = []
    /// 手続きと関係なさそうなフォルダ。無視したことが分かるように残す
    public var others: [FolderPath] = []
    /// 中を読めていないフォルダ
    public var unread: [FolderPath] = []

    /// 何も見つかっていない状態
    public init() {}
}

public struct Budget: Hashable, Sendable {
    public let path: FolderPath
    public let name: String
    /// 無ければ残額を計算しない
    public let amount: Amount?
    /// 見つけた段階。案件の無いものと、流れごとの同じ段階も含む
    public var stages: [StageFolder] = []
    public var cases: [Case] = []
    /// 残額から引く段階。決めていなければ空
    public var rules = BalanceRules()

    /// 予算を置いているまとまり。省略されていれば `nil`
    public var period: String? { path.parent.name }
}

/// 実際に置かれている段階のフォルダ。
public struct StageFolder: Hashable, Sendable {
    public let path: FolderPath
    public let stage: Stage
    /// 予算と段階の間に置かれた階層。省略されていれば `nil`
    public let flow: String?
}

public struct Case: Hashable, Sendable {
    public let path: FolderPath
    public let stage: Stage
    /// 予算と段階の間に置かれた階層。省略されていれば `nil`
    public let flow: String?
    public let name: CaseName
    public let issues: [NameIssue]

    /// 30 番台から先へ進んだのに、決済日が無い
    public var isMissingDate: Bool {
        guard (30..<90).contains(stage.number), name.date == nil else { return false }
        return !issues.contains { if case .impossibleDate = $0 { true } else { false } }
    }
}

/// 「確認が必要」の 1 件。
public struct Review: Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        /// 案件名が決めきれない
        case name(NameIssue)
        /// 同じまとまりに同じ名前の案件がある
        case duplicateName
        /// 金額の無い予算のまま、検討中より先へ進んでいる
        case noBudgetAmount
        /// 30 番台から先へ進んだのに、決済日が無い
        case missingDate
        /// 案件らしいが、段階のフォルダに入っていない
        case caseOutsideStage
        /// 段階らしいが、2 桁の番号で始まっていない
        case stageWithoutNumber
        /// 完了 (80 番台) の段階が無い
        case noCompletedStage
        /// 段階が 1 つしか無く、段階の並びなのか決められない
        case singleStage
        /// 段階の直下に書類がそのまま置かれている
        case looseDocument
        /// `残額の計算.txt` のとおりに計算できない
        case balanceRules([BalanceRules.Problem])
    }

    public let path: FolderPath
    public let reason: Reason
}
