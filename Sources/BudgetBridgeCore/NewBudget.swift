import Foundation

/// これから作る予算。予算のフォルダと、中に並べる段階の入力
public struct NewBudget: Identifiable, Sendable {
    public let id = UUID()
    /// 予算を置くまとまり。空なら、ルートの直下に作る
    public var period: String
    public var name = ""
    /// 空なら、残額を計算しない予算にする
    public var amount = ""
    /// 1 行に 1 つ
    public var stages: String
    /// 段階の並びをまねた予算。標準の段階にしたなら `nil`
    public let model: FolderPath?
    /// 残額に入れない段階の設定も入れる
    public var ignoresStages = true

    public static let standardStages = [
        "10_検討中", "15_見積中", "20_発注済", "30_受取済", "40_印刷済", "50_カード処理待", "60_事務提出済",
        "80_財務システム確認済", "90_見送り",
    ]
    /// 標準の段階のうち、まだ使っていないか、使わないと決めたもの
    private static let standardIgnored: Set = ["検討中", "見積中", "見送り"]

    /// - Parameters:
    ///   - model: 画面で選んでいる予算。段階の並びをまねる。無ければ、最後の予算をまねる
    public init(in ledger: Ledger, like model: FolderPath? = nil, today: CalendarDate) {
        let budgets = ledger.budgets
        let model = budgets.first { $0.path == model } ?? budgets.last
        let isWithoutPeriods = !budgets.isEmpty && budgets.allSatisfy { $0.period == nil }
        period = isWithoutPeriods ? "" : "\(today.month >= 4 ? today.year : today.year - 1)年度"
        // 流れに分かれた予算は、段階だけをまねると別の形になる
        let own = (model?.stages ?? []).filter { $0.flow == nil }
            .sorted { ($0.stage.number, $0.stage.name) < ($1.stage.number, $1.stage.name) }
        let isUsable = own.count >= 2
        stages = (isUsable ? own.compactMap(\.path.name) : Self.standardStages).joined(separator: "\n")
        self.model = isUsable ? model?.path : nil
    }

    /// 今の段階のうち、残額に入れないものの名前。番号の順
    ///
    /// まねた予算の設定に合わせる。標準の段階なら、決まったものを入れない。
    /// 読み直すと変わるので、覚えずに毎回求める。
    public func stagesToIgnore(in ledger: Ledger) -> [String] {
        let rules = ledger.budgets.first { $0.path == model }?.rules
        var seen: Set<String> = []
        return stageNames.compactMap(Stage.init(folderName:))
            .sorted { ($0.number, $0.name) < ($1.number, $1.name) }.map(\.name)
            .filter { model == nil ? Self.standardIgnored.contains($0) : rules?[$0] == false }
            .filter { seen.insert($0).inserted }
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
    ) throws(NewBudgetProblem) -> Plan {
        let period = period.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .missingName }
        let amount = try readAmount()
        let folderName = name + (amount.map { "_" + Self.text(of: $0) } ?? "")
        let stages = try readStages()
        for text in [period, folderName] + stages {
            guard !text.hasPrefix(".") else { throw .hiddenName }
            guard !NameText.hasUnusableCharacter(text) else { throw .unusableCharacter }
        }

        let path = FolderPath((period.isEmpty ? [] : [period]) + [folderName])
        // 多くのディスクは、大文字と小文字だけが違う名前を同じとみなす
        let key = path.components.map { $0.lowercased() }
        if let taken = ledger.budgets.first(where: { $0.path.components.map { $0.lowercased() } == key }) {
            throw .nameTaken(taken.path)
        }
        guard !excluded.contains(where: path.isInside) else { throw .excluded }

        var rules = BalanceRules()
        for stage in ignoresStages ? stagesToIgnore(in: ledger) : [] {
            guard rules.set(false, for: stage) else { throw .misread }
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

    private func readAmount() throws(NewBudgetProblem) -> Amount? {
        guard !amount.allSatisfy(\.isWhitespace) else { return nil }
        guard let read = Amount(text: amount) ?? Amount(text: amount + "円") else { throw .unreadableAmount }
        return read
    }

    private var stageNames: [String] {
        stages.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func readStages() throws(NewBudgetProblem) -> [String] {
        let names = stageNames
        var seen: Set<String> = []
        for name in names {
            guard Stage(folderName: name) != nil else { throw .unreadableStage(name) }
            guard seen.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw .repeatedStage(name)
            }
        }
        guard names.count >= 2 else { throw .tooFewStages }
        return names
    }

    /// 予算は桁が大きいので、割り切れれば `120万円` と書く
    private static func text(of amount: Amount) -> String {
        (amount.isApproximate ? "約" : "")
            + amount.parts.map { $0 > 0 && $0 % 10_000 == 0 ? "\($0 / 10_000)万円" : "\($0)円" }
            .joined(separator: "+")
    }
}

/// 予算のフォルダを作れない理由。
public enum NewBudgetProblem: Error, Hashable, Sendable {
    case missingName
    case unreadableAmount
    /// 2 桁の番号と名前になっていない
    case unreadableStage(String)
    case repeatedStage(String)
    case tooFewStages
    /// `.` で始まり、隠しフォルダになる
    case hiddenName
    case unusableCharacter
    case nameTaken(FolderPath)
    /// 管理の対象にしない場所なので、作っても出てこない
    case excluded
    /// 作っても、入力したとおりの予算として読まれない
    case misread
}
