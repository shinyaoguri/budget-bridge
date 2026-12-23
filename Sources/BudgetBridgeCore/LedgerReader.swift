import Foundation

extension Ledger {
    /// まとまり・予算・流れの 3 階層より深くは、段階を探さない
    public static let maxDepth = 3

    /// フォルダの木から、予算と案件を見つける。
    ///
    /// 名前の意味は見ない。2 桁の番号で始まる段階が並ぶ場所を手がかりに、
    /// その上を流れ・予算・まとまりとみなす。合わないものは推測で処理せず `reviews` か `others` に残す。
    ///
    /// - Parameters:
    ///   - excluded: 人が「管理の対象にしない」と決めたフォルダ
    ///   - rules: フォルダごとの `残額の計算.txt`。予算のフォルダのものだけを使う
    ///   - unreadRules: `残額の計算.txt` があるのに、まだ読めていないフォルダ
    public static func read(
        root: FolderNode, excluded: Set<FolderPath> = [], rules: [FolderPath: BalanceRules] = [:],
        unreadRules: Set<FolderPath> = []
    ) -> Ledger {
        var reader = LedgerReader(rootName: root.name, excluded: excluded)
        var ledger = reader.read(root)
        ledger.apply(rules, unread: unreadRules)
        return ledger
    }
}

extension Ledger {
    private mutating func apply(_ rules: [FolderPath: BalanceRules], unread unreadRules: Set<FolderPath>) {
        for index in budgets.indices {
            let budget = budgets[index]
            let file = budget.path.appending(BalanceRules.fileName)
            // 黙って既定で計算すると、残額が違うことに気付けない
            if unreadRules.contains(budget.path) { unread.append(file) }
            guard let found = rules[budget.path] else { continue }
            budgets[index].rules = found
            var problems = found.problems(in: Set(budget.stages.map(\.stage.name)))
            // 読めていない流れの中にあるかもしれないので、まだ無いとは言えない
            let stages = Set(budget.stages.map(\.path))
            if unread.contains(where: { $0 != file && $0.isInside(budget.path) && !stages.contains($0) }) {
                problems.removeAll { if case .missingStage = $0 { true } else { false } }
            }
            if !problems.isEmpty { reviews.append(Review(path: file, reason: .balanceRules(problems))) }
        }
    }
}

private struct LedgerReader {
    let rootName: String
    let excluded: Set<FolderPath>
    private var ledger = Ledger()

    init(rootName: String, excluded: Set<FolderPath>) {
        self.rootName = rootName
        self.excluded = excluded
    }

    mutating func read(_ root: FolderNode) -> Ledger {
        _ = visit(root, at: FolderPath())
        reviewDuplicates()
        reviewCasesWithoutBudget()
        return ledger
    }

    /// 手続きに関わるものが中にあれば `true`
    private mutating func visit(_ node: FolderNode, at path: FolderPath) -> Bool {
        guard case .folder(let children) = node.content else {
            ledger.unread.append(path)
            return true
        }
        let folders = children.filter(\.isFolder).filter { !excluded.contains(path.appending($0.name)) }
        let stages = folders.compactMap { folder in
            Stage(folderName: folder.name).map { (folder: folder, stage: $0) }
        }
        let hasAmount = BudgetName(folderName: node.name).amount != nil
        let holdsStages = stages.count >= 2 || (stages.count == 1 && hasAmount)

        if holdsStages {
            readStages(stages, at: path)
        } else if stages.count == 1 {
            ledger.reviews.append(Review(path: path, reason: .singleStage))
        }

        var isRelevant = !stages.isEmpty
        var others: [FolderPath] = []
        for folder in folders where Stage(folderName: folder.name) == nil {
            let child = path.appending(folder.name)
            if holdsStages, Self.looksLikeStage(folder) {
                ledger.reviews.append(Review(path: child, reason: .stageWithoutNumber))
            } else if path.components.count < Ledger.maxDepth, visit(folder, at: child) {
                isRelevant = true
            } else if Self.looksLikeCase(folder) {
                ledger.reviews.append(Review(path: child, reason: .caseOutsideStage))
                isRelevant = true
            } else {
                others.append(child)
            }
        }
        // 中に何も無かったフォルダは、自分がまとめて「その他」になるので、子は並べない
        if isRelevant || path.components.isEmpty { ledger.others += others }
        return isRelevant
    }

    private mutating func readStages(_ stages: [(folder: FolderNode, stage: Stage)], at path: FolderPath) {
        if !stages.contains(where: { $0.stage.phase == .completed }) {
            ledger.reviews.append(Review(path: path, reason: .noCompletedStage))
        }
        let (budget, flow) = budgetIndex(forStagesAt: path)
        ledger.budgets[budget].stages += stages.map {
            StageFolder(path: path.appending($0.folder.name), stage: $0.stage, flow: flow)
        }
        for (folder, stage) in stages {
            let stagePath = path.appending(folder.name)
            if folder.content == .unreadFolder { ledger.unread.append(stagePath) }
            for child in folder.children {
                let childPath = stagePath.appending(child.name)
                guard !excluded.contains(childPath) else { continue }
                guard child.isFolder else {
                    if child.name.lowercased().hasSuffix(".pdf") {
                        ledger.reviews.append(Review(path: childPath, reason: .looseDocument))
                    }
                    continue
                }
                let reading = CaseName.read(child.name)
                ledger.reviews += reading.issues.map { Review(path: childPath, reason: .name($0)) }
                let item = Case(
                    path: childPath, stage: stage, flow: flow, name: reading.name, issues: reading.issues)
                if item.isMissingDate {
                    ledger.reviews.append(Review(path: childPath, reason: .missingDate))
                }
                ledger.budgets[budget].cases.append(item)
            }
        }
    }

    /// 段階の並ぶフォルダから上へたどり、最初に金額の付いたフォルダを予算とする。
    /// どこにも無ければ、段階の並ぶフォルダ自身を金額の無い予算とする
    private mutating func budgetIndex(forStagesAt path: FolderPath) -> (budget: Int, flow: String?) {
        var candidate = path
        var flow: [String] = []
        while !candidate.components.isEmpty, budgetName(at: candidate).amount == nil {
            flow.insert(candidate.name ?? "", at: 0)
            candidate = candidate.parent
        }
        if budgetName(at: candidate).amount == nil {
            candidate = path
            flow = []
        }
        let name = budgetName(at: candidate)
        let index =
            ledger.budgets.firstIndex { $0.path == candidate }
            ?? {
                ledger.budgets.append(Budget(path: candidate, name: name.name, amount: name.amount))
                return ledger.budgets.count - 1
            }()
        return (index, flow.isEmpty ? nil : flow.joined(separator: " > "))
    }

    private func budgetName(at path: FolderPath) -> BudgetName {
        BudgetName(folderName: path.name ?? rootName)
    }

    /// 段階と並んで置かれ、中に案件らしいものがある。番号を付け忘れた段階かもしれない
    private static func looksLikeStage(_ folder: FolderNode) -> Bool {
        !folder.folders.contains { Stage(folderName: $0.name) != nil }
            && folder.folders.contains(where: looksLikeCase)
    }

    private static func looksLikeCase(_ folder: FolderNode) -> Bool {
        let name = CaseName.read(folder.name).name
        if name.date != nil || name.amount != nil || name.foreignAmount != nil { return true }
        return folder.children.contains { child in
            guard !child.isFolder else { return false }
            let file = NameText.canonical(child.name).lowercased()
            return documentWords.contains { file.contains($0) }
        }
    }

    private static let documentWords = [
        "請求", "領収", "見積", "納品", "invoice", "receipt", "packingslip",
    ]

    private mutating func reviewDuplicates() {
        struct Key: Hashable {
            let period: FolderPath
            let name: String
        }
        let cases = ledger.budgets.flatMap { budget in
            budget.cases.map {
                (key: Key(period: budget.path.parent, name: $0.path.name ?? ""), path: $0.path)
            }
        }
        let counts = Dictionary(cases.map { ($0.key, 1) }, uniquingKeysWith: +)
        for item in cases where counts[item.key, default: 0] > 1 {
            ledger.reviews.append(Review(path: item.path, reason: .duplicateName))
        }
    }

    private mutating func reviewCasesWithoutBudget() {
        for budget in ledger.budgets where budget.amount == nil {
            for item in budget.cases where [.inProgress, .completed].contains(item.stage.phase) {
                ledger.reviews.append(Review(path: item.path, reason: .noBudgetAmount))
            }
        }
    }
}
