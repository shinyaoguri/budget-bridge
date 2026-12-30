import Foundation

extension Ledger {
    /// まとまり・予算・流れの 3 階層より深くは、段階を探さない
    public static let maxDepth = 3

    /// フォルダの木から、予算と案件を見つける。
    ///
    /// 名前の意味は見ない。2 桁の番号で始まる段階が並ぶ場所を手がかりに、
    /// その上を流れ・予算・まとまりとみなす。合わないものは推測で処理せず `reviews` か `others` に残す。
    public static func read(root: FolderNode) -> Ledger {
        var reader = LedgerReader(rootName: root.name)
        return reader.read(root)
    }
}

private struct LedgerReader {
    let rootName: String
    private var ledger = Ledger()

    init(rootName: String) { self.rootName = rootName }

    mutating func read(_ root: FolderNode) -> Ledger {
        _ = visit(root, at: FolderPath())
        reviewDuplicates()
        return ledger
    }

    /// 手続きに関わるものが中にあれば `true`
    private mutating func visit(_ node: FolderNode, at path: FolderPath) -> Bool {
        guard case .folder(let children) = node.content else {
            ledger.unread.append(path)
            return true
        }
        let folders = children.filter { $0.isFolder && !ExclusionMark.isMarked($0.name) }
        // 関わりの無いフォルダの中でも残す。ここに出ないと、対象に戻せない
        ledger.excluded += children.filter { $0.isFolder && ExclusionMark.isMarked($0.name) }
            .map { path.appending($0.name) }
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
            if holdsStages, Self.looksLikeStage(folder), !Self.holdsFlow(folder, at: child) {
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
        let (budget, flow) = budgetIndex(forStagesAt: path)
        ledger.budgets[budget].stages += stages.map {
            StageFolder(path: path.appending($0.folder.name), stage: $0.stage, flow: flow)
        }
        for (index, item) in stages.enumerated() {
            let (folder, stage) = item
            let stagePath = path.appending(folder.name)
            if folder.content == .unreadFolder { ledger.unread.append(stagePath) }
            if stage.hasUnclosedMark {
                ledger.reviews.append(Review(path: stagePath, reason: .unclosedStageMark))
            }
            if let similar = stages[..<index].first(where: { $0.stage.isSimilar(to: stage) }) {
                ledger.reviews.append(
                    Review(path: stagePath, reason: .similarStage(name: similar.stage.name)))
            }
            for child in folder.children {
                let childPath = stagePath.appending(child.name)
                let isExcluded = ExclusionMark.isMarked(child.name)
                guard child.isFolder else {
                    // `.DS_Store` のような、人が置いたのではないもの
                    guard !child.name.hasPrefix(".") else { continue }
                    if isExcluded {
                        ledger.excluded.append(childPath)
                    } else {
                        ledger.reviews.append(Review(path: childPath, reason: .looseDocument))
                    }
                    continue
                }
                guard !isExcluded else {
                    ledger.excluded.append(childPath)
                    continue
                }
                let reading = CaseName.read(child.name)
                ledger.reviews += reading.issues.map { Review(path: childPath, reason: .name($0)) }
                ledger.budgets[budget].cases.append(
                    Case(
                        path: childPath, stage: stage, flow: flow, name: reading.name, issues: reading.issues)
                )
                readInside(child, at: childPath)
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

    /// 読める深さに流れがあり、その段階に、名前から案件と分かるものがある。
    /// 番号を付け忘れた段階とみなして読み飛ばすと、その金額が残額から落ちる
    private static func holdsFlow(_ folder: FolderNode, at path: FolderPath) -> Bool {
        guard path.components.count < Ledger.maxDepth else { return false }
        return folder.folders.contains { child in
            guard !ExclusionMark.isMarked(child.name), !isNamedLikeCase(child) else { return false }
            let stages = child.folders.filter {
                !ExclusionMark.isMarked($0.name) && Stage(folderName: $0.name) != nil
            }
            let hasCases = stages.contains {
                $0.folders.contains { !ExclusionMark.isMarked($0.name) && isNamedLikeCase($0) }
            }
            return stages.count >= 2 && hasCases || holdsFlow(child, at: path.appending(child.name))
        }
    }

    private static func looksLikeCase(_ folder: FolderNode) -> Bool {
        isNamedLikeCase(folder)
            || folder.children.contains { !$0.isFolder && DocumentKind.isLikely(fileName: $0.name) }
    }

    private static func isNamedLikeCase(_ folder: FolderNode) -> Bool {
        let name = CaseName.read(folder.name).name
        return name.date != nil || name.amount != nil || name.foreignAmount != nil
    }

    /// 間違えて中に入った、別の案件らしいフォルダを知らせる。対象外にしたものは、戻せるように残す
    private mutating func readInside(_ item: FolderNode, at path: FolderPath) {
        for folder in item.folders {
            let isExcluded = ExclusionMark.isMarked(folder.name)
            let name = isExcluded ? ExclusionMark.unmarking(folder.name) : folder.name
            guard let name, Self.isCase(name, insideCase: item.name) else { continue }
            if isExcluded {
                ledger.excluded.append(path.appending(folder.name))
            } else {
                ledger.reviews.append(Review(path: path.appending(folder.name), reason: .caseInsideCase))
            }
        }
    }

    /// 案件の中は自由に使えるので、日付だけのフォルダ (`2026-12-22 納品`) は、別の案件とはみなさない
    private static func isCase(_ name: String, insideCase parent: String) -> Bool {
        if FolderPath([name]).key == FolderPath([parent]).key { return true }
        let reading = CaseName.read(name)
        return reading.name.amount != nil || reading.name.foreignAmount != nil
            || reading.issues.contains { if case .multipleAmounts = $0 { true } else { false } }
    }

    private mutating func reviewDuplicates() {
        let cases = ledger.budgets.flatMap { budget in
            budget.cases.map { (key: budget.caseKey(named: $0.path.name ?? ""), path: $0.path) }
        }
        let counts = Dictionary(cases.map { ($0.key, 1) }, uniquingKeysWith: +)
        for item in cases where counts[item.key, default: 0] > 1 {
            ledger.reviews.append(Review(path: item.path, reason: .duplicateName))
        }
    }
}
