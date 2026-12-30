/// フォルダの木を読んだ結果。
public struct Ledger: Hashable, Sendable {
    public var budgets: [Budget] = []
    /// 書き間違いかもしれず、人に確かめたいもの
    public var reviews: [Review] = []
    /// 手続きと関係なさそうなフォルダ。無視したことが分かるように残す
    public var others: [FolderPath] = []
    /// 人が管理の対象から外したもの。隠したことが分かるように残す
    public var excluded: [FolderPath] = []
    /// 中を読めていないフォルダ
    public var unread: [FolderPath] = []
    /// 形式の番号。読めていなければ、残額はすべて不完全
    public var format = LedgerFormat.supported
    /// 予算のフォルダにある `メモ.txt`。置いていない予算は入れない。残額には使わない
    public var budgetMemos: [FolderPath: BudgetMemo] = [:]
    /// ルートにある `メモ.txt`。置いていなければ `nil`。残額には使わない
    public var rootMemo: BudgetMemo?

    /// 何も見つかっていない状態
    public init() {}

    /// このフォルダの中にある案件の数。中に別の予算があれば、その案件も数える
    public func caseCount(in folder: FolderPath) -> Int {
        budgets.flatMap(\.cases).count { $0.path.isInside(folder) }
    }
}

public struct Budget: Hashable, Sendable {
    public let path: FolderPath
    public let name: String
    /// 無ければ残額を計算しない
    public let amount: Amount?
    /// 見つけた段階。案件の無いものと、流れごとの同じ段階も含む
    public var stages: [StageFolder] = []
    public var cases: [Case] = []

    /// 予算を置いているまとまり。省略されていれば `nil`
    public var period: String? { path.parent.name }

    /// 同じになれば、名前の重なる案件とみなすもの。段階や予算が違っても、まとまりが同じなら重なる
    struct CaseKey: Hashable {
        fileprivate let period: FolderPath
        fileprivate let name: [String]
    }

    /// - Parameter name: 案件のフォルダ名
    func caseKey(named name: String) -> CaseKey {
        CaseKey(period: path.parent, name: FolderPath([name]).key)
    }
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

    /// 残額や小計に足してよい金額。金額が無いか、推測になるなら `nil`
    public var countableAmount: Amount? {
        issues.contains(where: \.affectsAmount) ? nil : name.amount
    }
}

/// 「確認が必要」の 1 件。
public struct Review: Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        /// 案件名が決めきれない
        case name(NameIssue)
        /// 同じまとまりに同じ名前の案件がある
        case duplicateName
        /// 案件らしいが、段階のフォルダに入っていない
        case caseOutsideStage
        /// 段階らしいが、2 桁の番号で始まっていない
        case stageWithoutNumber
        /// 段階が 1 つしか無く、段階の並びなのか決められない
        case singleStage
        /// 段階の直下に、書類などのファイルがそのまま置かれている。案件のフォルダが段階として読まれているときも、こうなる
        case looseDocument
        /// 残額に入れない印のかっこの、片方が欠けた段階
        case unclosedStageMark
        /// 案件の中に、別の案件らしいフォルダがある。同じ名前の案件がある所へ移すと、こうなる
        case caseInsideCase
        /// 案件だったフォルダが、段階として読まれている。無い段階へ移すと、こうなる
        /// - Parameter name: 案件だったときのフォルダ名
        case caseReadAsStage(name: String)
        /// 隣の段階と、送り仮名などのほかは同じ名前の段階
        /// - Parameter name: 似ている段階の名前
        case similarStage(name: String)
    }

    public let path: FolderPath
    public let reason: Reason
}

extension Ledger {
    /// 名前や置き方を読み違えているかもしれないもの。似た名前の段階は、名前のとおりに読めているので含まない
    var misreadings: [Review] {
        reviews.filter { if case .similarStage = $0.reason { false } else { true } }
    }
}
