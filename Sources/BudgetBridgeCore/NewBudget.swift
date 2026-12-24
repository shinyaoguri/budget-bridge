import Foundation

/// これから作る予算。予算のフォルダと、中に並べる段階の入力
public struct NewBudget: Identifiable, Sendable {
    public let id = UUID()
    /// 予算を置くまとまり。空なら、ルートの直下に作る
    public var period: String
    public var name = ""
    /// 空なら、残額を計算しない予算にする
    public var amount = ""
    /// 並べた順に、アプリが番号を付ける。名前が空の行は作らない
    public var stages: [NewStage]
    /// 段階の並びをまねた予算。標準の段階にしたなら `nil`
    public let model: FolderPath?

    public static let standardStages = [
        "検討中", "見積中", "発注済", "受取済", "印刷済", "カード処理待", "事務提出済", "財務システム確認済", "見送り",
    ]
    /// 標準の段階のうち、まだ使っていないか、使わないと決めたもの
    private static let standardIgnored: Set = ["検討中", "見積中", "見送り"]
    /// 標準の段階の終わり方。分けないと、確認済の次が見送りになる
    private static let standardBranches: [String: Character] = ["財務システム確認済": "a", "見送り": "b"]

    /// - Parameters:
    ///   - model: 画面で選んでいる予算。段階の並びをまねる。無ければ、最後の予算をまねる
    public init(in ledger: Ledger, like model: FolderPath? = nil, today: CalendarDate) {
        let budgets = ledger.budgets
        let model = budgets.first { $0.path == model } ?? budgets.last
        let isWithoutPeriods = !budgets.isEmpty && budgets.allSatisfy { $0.period == nil }
        period = isWithoutPeriods ? "" : "\(today.month >= 4 ? today.year : today.year - 1)年度"
        // 流れに分かれた予算は、段階だけをまねると別の形になる
        let own = (model?.stages(inFlow: nil) ?? []).map(\.stage)
        // 番号だけが違う同じ名前の段階は、新しい予算では 1 つにする
        var seen: Set<String> = []
        let copied = own.filter { seen.insert(Self.key(of: $0.name)).inserted }
            .map { NewStage(name: $0.name, branch: $0.branch, origin: $0.name) }
        let isUsable = copied.count >= 2
        stages =
            isUsable
            ? copied
            : Self.standardStages.map {
                NewStage(name: $0, branch: Self.standardBranches[$0], origin: $0)
            }
        self.model = isUsable ? model?.path : nil
    }

    /// この段階を残額から引くか。
    ///
    /// 人が選ぶまでは、まねた予算の設定に合わせる。標準の段階なら、決まったものを引かない。
    /// まねた予算を読み直すと変わるので、覚えずに毎回求める。
    public func deducts(_ stage: NewStage, in ledger: Ledger) -> Bool {
        if let deducts = stage.deducts { return deducts }
        guard let origin = stage.origin else { return true }
        guard let model else { return !Self.standardIgnored.contains(origin) }
        return ledger.budgets.first { $0.path == model }?.rules[origin] != false
    }

    /// まねた予算の設定を読めていないので、引き継ぐものがあるか分からない
    public func isMissingRules(in ledger: Ledger) -> Bool {
        guard let model else { return false }
        return !ledger.budgets.contains { $0.path == model }
            || ledger.unread.contains(model.appending(BalanceRules.fileName))
    }

    /// 作るフォルダ
    public struct Plan: Hashable, Sendable {
        /// 予算の位置
        public let budget: FolderPath
        /// 予算の中に作る段階
        public let stages: [FolderNode]
        /// `残額の計算.txt` の内容。書くことが無ければ空で、ファイルも作らない
        public let rules: BalanceRules
    }

    /// 作るフォルダを決める。
    ///
    /// 読み直して同じ予算にならないものは作らない。
    ///
    /// - Parameter rootName: ルートの名前。金額が付いていると、中の予算の読まれ方が変わる
    public func plan(
        in ledger: Ledger, rootName: String, excluded: [FolderPath] = []
    ) throws(BudgetProblem) -> Plan {
        let period = period.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .missingName }
        let amount = try Self.amount(from: amount)
        let folderName = Self.folderName(name, amount: amount)
        let named = stages.filter { !$0.trimmedName.isEmpty }
        let stages = try folderNames(of: named)
        for text in [period, folderName] + stages { try Self.check(text) }

        let path = FolderPath((period.isEmpty ? [] : [period]) + [folderName])
        if let taken = ledger.budgets.first(where: { $0.path.key == path.key }) {
            throw .nameTaken(taken.path)
        }
        guard !excluded.contains(where: path.isInside) else { throw .excluded }

        var rules = BalanceRules()
        for (stage, folderName) in zip(named, stages) where !deducts(stage, in: ledger) {
            guard let name = Stage(folderName: folderName)?.name, rules.set(false, for: name) else {
                throw .misread
            }
        }
        let plan = Plan(budget: path, stages: stages.map { .folder($0) }, rules: rules)
        var node = FolderNode.folder(folderName, plan.stages)
        if !period.isEmpty { node = .folder(period, [node]) }
        let reading = Ledger.read(root: .folder(rootName, [node]), excluded: Set(excluded))
        guard reading.reviews.isEmpty, reading.budgets.count == 1, let budget = reading.budgets.first,
            budget.name == name.precomposedStringWithCanonicalMapping,
            budget.amount == amount, budget.stages.count == stages.count
        else { throw .misread }
        return plan
    }

    /// - Returns: 空なら `nil`
    static func amount(from text: String) throws(BudgetProblem) -> Amount? {
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        guard let read = Amount(text: text) ?? Amount(text: text + "円") else { throw .unreadableAmount }
        return read
    }

    static func folderName(_ name: String, amount: Amount?) -> String {
        name + (amount.map { "_" + text(of: $0) } ?? "")
    }

    /// 隠れたり、作れなかったりするフォルダ名を断る
    static func check(_ folderName: String) throws(BudgetProblem) {
        guard !folderName.hasPrefix(".") else { throw .hiddenName }
        guard !NameText.hasUnusableCharacter(folderName) else { throw .unusableCharacter }
    }

    private func folderNames(of stages: [NewStage]) throws(BudgetProblem) -> [String] {
        let names = stages.map(\.trimmedName)
        var seen: Set<String> = []
        for name in names {
            guard seen.insert(Self.key(of: name)).inserted else { throw .repeatedStage(name) }
        }
        guard names.count >= 2 else { throw .tooFewStages }
        guard let folderNames = Stage.folderNames(for: stages.map { ($0.trimmedName, $0.branch) }) else {
            throw .tooManyStages
        }
        return folderNames
    }

    /// 同じ段階とみなす名前を見分ける。全角と半角、大文字と小文字は区別しない
    static func key(of name: String) -> String {
        name.precomposedStringWithCompatibilityMapping.lowercased()
    }

    /// 予算は桁が大きいので、割り切れれば `120万円` と書く
    static func text(of amount: Amount) -> String {
        (amount.isApproximate ? "約" : "")
            + amount.parts.map { $0 > 0 && $0 % 10_000 == 0 ? "\($0 / 10_000)万円" : "\($0)円" }
            .joined(separator: "+")
    }
}

/// 予算を作るか変える画面の、段階 1 つ分の行
public struct NewStage: Hashable, Sendable, Identifiable {
    public let id = UUID()
    public var name: String
    /// どの枝の段階か。`a`〜`z`。共通の段階なら `nil`
    public var branch: Character?
    /// 残額から引くか。人が選んでいなければ `nil` で、`NewBudget` が決める
    public var deducts: Bool?
    /// まねた段階の名前。改名しても、引くかどうかの初期値を変えないために覚える
    let origin: String?
    /// すでにあるフォルダ。これから作る段階なら `nil`
    public let folder: StageFolder?

    /// 人が足す行
    public init(name: String = "", branch: Character? = nil) {
        self.init(name: name, branch: branch, origin: nil)
    }

    init(name: String, branch: Character?, origin: String?) {
        self.name = name
        self.branch = branch
        self.origin = origin
        folder = nil
    }

    /// すでにある段階を変える行
    init(_ folder: StageFolder) {
        name = folder.stage.name
        branch = folder.stage.branch
        origin = folder.stage.name
        self.folder = folder
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// フォルダから読み直したときの名前
    var normalizedName: String {
        trimmedName.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
    }
}

/// 予算のフォルダを作れないか、変えられない理由。
public enum BudgetProblem: Error, Hashable, Sendable {
    case missingName
    case unreadableAmount
    case repeatedStage(String)
    case tooFewStages
    /// 2 桁の番号に収まらない
    case tooManyStages
    /// `.` で始まり、隠しフォルダになる
    case hiddenName
    case unusableCharacter
    case nameTaken(FolderPath)
    /// 管理の対象にしない場所なので、作っても出てこない
    case excluded
    /// 入力したとおりの予算として読まれない
    case misread
    case missingStageName
    case missingPeriodName
    /// 消そうとした段階の中に、案件などがある
    case stageNotEmpty(String)
    /// 編集を始めた後に、ほかで変わった
    case changedElsewhere
    /// 互いに名前を入れ替えていて、どれからも変えられない
    case tangledNames
    /// 残額から引く段階と引かない段階が、同じ名前になる
    case mixedRules(String)
    /// `残額の計算.txt` に書くと、別の意味に読まれる名前
    case unwritableStage(String)
}
