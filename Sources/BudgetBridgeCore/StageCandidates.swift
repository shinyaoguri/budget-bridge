/// 予算を作るか変えるときに選べる段階。基本の段階と、新しい予算の初めの段階と、いまあるすべての予算の段階
///
/// どこにも保存せず、フォルダから毎回求める (docs/decisions/0172)。
public struct StageCandidates: Hashable, Sendable {
    public struct Candidate: Hashable, Sendable, Identifiable {
        public let name: String
        /// 残額から引くか
        public let deducts: Bool

        public var id: String { name }
        fileprivate var key: String { NewBudget.key(of: name) }
    }

    /// 手続きの順
    public private(set) var all: [Candidate]

    /// - Parameter model: 画面で選んでいる予算。順番と、残額から引くかを、ほかの予算より優先する
    public init(in ledger: Ledger, like model: FolderPath? = nil) {
        all = NewBudget.standardStages.map { Candidate(name: $0.name, deducts: $0.deducts) }
        let budgets = Array(ledger.budgets.reversed())
        for budget in budgets.filter({ $0.path == model }) { merge(budget) }
        merge(StageOrder(ledger.startingStages.stages))
        for budget in budgets.filter({ $0.path != model }) { merge(budget) }
    }

    private mutating func merge(_ budget: Budget) {
        for flow in budget.flows {
            merge(StageOrder(budget.stages.filter { $0.flow == flow }.map(\.stage)))
        }
    }

    /// 知らない段階を、直前にある知っている段階の後ろに入れる。無ければ、直後にあるものの前に入れる。
    ///
    /// 見送りのように、引かずに終わる段階は最後に置く。引く段階より前では、検討中と数えられる (docs/decisions/0101)。
    private mutating func merge(_ order: StageOrder) {
        var previous: String?
        // 知っている段階がまだ出てこない間に見つけたもの
        var leading: [Candidate] = []
        // かっこの片方が欠けた名前では、新しい段階を作れない
        for stage in order.stages where Stage.isPlain(stage.name) {
            let candidate = Candidate(name: stage.name, deducts: stage.deducts)
            if let index = index(of: candidate.key) {
                all.insert(contentsOf: leading, at: index)
                leading = []
            } else if !stage.deducts, !order.leadsToDeduction.contains(stage) {
                all.append(candidate)
            } else if let previous, let index = index(of: previous) {
                all.insert(candidate, at: index + 1)
            } else {
                if !leading.contains(where: { $0.key == candidate.key }) { leading.append(candidate) }
                continue
            }
            previous = candidate.key
        }
        all += leading
    }

    private func index(of key: String) -> Int? { all.firstIndex { $0.key == key } }

    /// まだ並べていない候補
    public func unused(in rows: [NewStage]) -> [Candidate] {
        let used = Set(rows.map(\.key))
        return all.filter { !used.contains($0.key) }
    }

    /// 候補を足すときに入る位置と枝。手続きの順に合わせ、枝は直前の段階と同じにする
    public func place(for candidate: Candidate, in rows: [NewStage]) -> (index: Int, branch: Character?) {
        guard let index = index(of: candidate.key) else { return (rows.endIndex, nil) }
        let places = Dictionary(rows.enumerated().map { ($1.key, $0) }) { max($0, $1) }
        if let previous = all[..<index].last(where: { places[$0.key] != nil }).flatMap({ places[$0.key] }) {
            return (previous + 1, rows[previous].branch)
        }
        let next = all[(index + 1)...].first { places[$0.key] != nil }
        return (next.flatMap { places[$0.key] } ?? rows.endIndex, nil)
    }

    /// 候補を、`place(for:in:)` の位置に足す
    public func add(_ candidate: Candidate, to rows: inout [NewStage]) {
        let (index, branch) = place(for: candidate, in: rows)
        rows.insert(
            NewStage(name: candidate.name, branch: branch, deducts: candidate.deducts), at: index)
    }

    /// 打った名前と似ていて、まだ並べていない候補。
    ///
    /// 意味が同じかは決められないので、大文字と小文字だけが違うか、一方が他方を含むものを、知らせるだけにする。
    public func similar(to row: NewStage, in rows: [NewStage]) -> Candidate? {
        let name = row.normalizedName
        // 前からある名前は、打ったものではない
        guard name != row.folder?.stage.name, !all.contains(where: { $0.name == name }) else { return nil }
        let key = row.key
        return unused(in: rows.filter { $0.id != row.id })
            .filter { candidate in
                let (short, long) =
                    key.count < candidate.key.count ? (key, candidate.key) : (candidate.key, key)
                // 1 文字では、関係の無い名前にも当てはまる
                return short == long || short.count >= 2 && long.contains(short)
            }
            .min { abs($0.key.count - key.count) < abs($1.key.count - key.count) }
    }
}

extension NewStage {
    fileprivate var key: String { NewBudget.key(of: trimmedName) }

    /// 似た候補と同じ名前にする。これから作る段階なら、残額から引くかも合わせる
    public mutating func use(_ candidate: StageCandidates.Candidate) {
        name = candidate.name
        if folder == nil { deducts = candidate.deducts }
    }
}
