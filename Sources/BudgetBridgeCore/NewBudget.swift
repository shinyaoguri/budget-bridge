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
    /// 期間とラベル付きの日付
    public var schedule = ScheduleDraft()

    /// 基本の段階。人が変えていなければ、新しい予算はここから始まる (`StartingStages`)。
    /// ほかの段階は、使ったことのあるものを `StageCandidates` から選んで足す。
    ///
    /// 先頭の「未整理」は、何でもとりあえず入れておく場所。段階を決めない案件と、Gmail の添付が入る
    public static let standardStages: [(name: String, deducts: Bool)] = [
        ("未整理", false), ("検討中", false), ("発注済", true), ("完了", true),
    ]

    public init(in ledger: Ledger, today: CalendarDate) {
        let budgets = ledger.budgets
        let isWithoutPeriods = !budgets.isEmpty && budgets.allSatisfy { $0.period == nil }
        period = isWithoutPeriods ? "" : "\(today.month >= 4 ? today.year : today.year - 1)年度"
        stages = ledger.startingStages.rows
    }

    /// 作るフォルダ
    public struct Plan: Hashable, Sendable {
        /// 予算の位置
        public let budget: FolderPath
        /// 予算の中に作る段階
        public let stages: [FolderNode]
        /// 予算のメモ。書くことが無ければ `nil`
        public let memo: String?
    }

    /// 作るフォルダを決める。
    ///
    /// 読み直して同じ予算にならないものは作らない。
    ///
    /// - Parameter rootName: ルートの名前。金額が付いていると、中の予算の読まれ方が変わる
    public func plan(in ledger: Ledger, rootName: String) throws(BudgetProblem) -> Plan {
        let period = period.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .missingName }
        let amount = try Self.amount(from: amount)
        let folderName = Self.folderName(name, amount: amount)
        let named = stages.filter { !$0.trimmedName.isEmpty }
        let stages = try Self.folderNames(of: named)
        for text in [period, folderName] + stages { try Self.check(text) }

        let path = FolderPath((period.isEmpty ? [] : [period]) + [folderName])
        if let taken = ledger.budgets.first(where: { $0.path.key == path.key }) {
            throw .nameTaken(taken.path)
        }

        let plan = Plan(
            budget: path, stages: stages.map { .folder($0) },
            memo: try schedule.newText(
                fiscalYear: FiscalYear(periodName: period.trimmingCharacters(in: .whitespacesAndNewlines))))
        var node = FolderNode.folder(folderName, plan.stages)
        if !period.isEmpty { node = .folder(period, [node]) }
        let reading = Ledger.read(root: .folder(rootName, [node]))
        guard reading.misreadings.isEmpty, reading.budgets.count == 1, let budget = reading.budgets.first,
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

    /// 隠れたり、対象外になったり、作れなかったりするフォルダ名を断る
    static func check(_ folderName: String) throws(BudgetProblem) {
        guard !folderName.hasPrefix(".") else { throw .hiddenName }
        guard !ExclusionMark.isMarked(folderName) else { throw .excluded }
        guard !NameText.hasUnusableCharacter(folderName) else { throw .unusableCharacter }
    }

    /// 番号を付けた、段階のフォルダ名
    static func folderNames(of stages: [NewStage]) throws(BudgetProblem) -> [String] {
        let names = stages.map(\.trimmedName)
        var seen: Set<String> = []
        for name in names {
            guard seen.insert(key(of: name)).inserted else { throw .repeatedStage(name) }
        }
        try checkMarks(in: stages)
        guard names.count >= 2 else { throw .tooFewStages }
        guard let folderNames = Stage.folderNames(for: stages.map { ($0.trimmedName, $0.branch, $0.deducts) })
        else {
            throw .tooManyStages
        }
        return folderNames
    }

    /// 残額に入れない印と読まれる名前を断る。引くかどうかは、名前ではなく `deducts` で決める
    static func checkMarks(in stages: [NewStage]) throws(BudgetProblem) {
        for stage in stages where !Stage.isPlain(stage.normalizedName) {
            throw .markedStageName(stage.trimmedName)
        }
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
    /// 残額から引くか
    public var deducts: Bool
    /// すでにあるフォルダ。これから作る段階なら `nil`
    public let folder: StageFolder?

    public init(name: String = "", branch: Character? = nil, deducts: Bool = true) {
        self.name = name
        self.branch = branch
        self.deducts = deducts
        folder = nil
    }

    /// すでにある段階を変える行
    init(_ folder: StageFolder) {
        name = folder.stage.name
        branch = folder.stage.branch
        deducts = folder.stage.deducts
        self.folder = folder
    }

    /// 行の内容。`id` が違っても、同じことを打っていれば同じになる
    struct Content: Hashable {
        let name: String
        let branch: Character?
        let deducts: Bool
        let folder: StageFolder?
    }

    var content: Content {
        Content(name: normalizedName, branch: branch, deducts: deducts, folder: folder)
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
    /// `_` で始まり、管理の対象から外れる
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
    /// 名前の全体を囲むか、片方が欠けたかっこがあり、残額に入れない印と読まれる
    case markedStageName(String)
    /// 新しい予算の段階をメモに並べて書くときの、区切りの読点かコンマがある
    case separatorInStageName(String)
    /// 日付として読めない。値は項目の名前
    case unreadableDate(String)
    case missingDate(String)
    case missingDateLabel
    /// メモの項目の名前として読み直せないか、期間を決める項目と同じ
    case unusableDateLabel(String)
    case repeatedDateLabel(String)
    /// 終了が開始より前にある
    case reversedDates
    /// 入力したとおりの日付として読まれない
    case unwritableDates
}
