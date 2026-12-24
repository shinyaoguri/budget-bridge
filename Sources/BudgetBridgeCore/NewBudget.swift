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
    /// 期間とラベル付きの日付。まねる予算のものは、前の年度の日付なので引き継がない
    public var schedule = ScheduleDraft()

    /// 先頭の「未整理」は、何でもとりあえず入れておく場所。段階を決めない案件と、Gmail の添付が入る
    public static let standardStages = [
        "未整理", "検討中", "見積中", "発注済", "受取済", "印刷済", "カード処理待", "事務提出済", "財務システム確認済",
        "見送り",
    ]
    /// 標準の段階のうち、まだ使っていないか、使わないと決めたもの
    private static let standardIgnored: Set = ["未整理", "検討中", "見積中", "見送り"]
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
            .map { NewStage(name: $0.name, branch: $0.branch, deducts: $0.deducts) }
        stages =
            copied.count >= 2
            ? copied
            : Self.standardStages.map {
                NewStage(
                    name: $0, branch: Self.standardBranches[$0], deducts: !Self.standardIgnored.contains($0))
            }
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
        let stages = try folderNames(of: named)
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

    /// 隠れたり、対象外になったり、作れなかったりするフォルダ名を断る
    static func check(_ folderName: String) throws(BudgetProblem) {
        guard !folderName.hasPrefix(".") else { throw .hiddenName }
        guard !ExclusionMark.isMarked(folderName) else { throw .excluded }
        guard !NameText.hasUnusableCharacter(folderName) else { throw .unusableCharacter }
    }

    private func folderNames(of stages: [NewStage]) throws(BudgetProblem) -> [String] {
        let names = stages.map(\.trimmedName)
        var seen: Set<String> = []
        for name in names {
            guard seen.insert(Self.key(of: name)).inserted else { throw .repeatedStage(name) }
        }
        try Self.checkMarks(in: stages)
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
