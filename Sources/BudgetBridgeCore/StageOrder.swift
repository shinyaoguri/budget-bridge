/// 1 つの流れの段階の、並びと進み方。
///
/// 共通の段階に挟まれた、枝のある段階の並びを 1 つの分岐とみなす。
/// 枝の中では同じ枝の次の段階へ進み、終わったら分岐の先の共通の段階に合流する。
public struct StageOrder: Sendable {
    /// 番号の順。分岐の中は、枝ごとにまとめる
    public private(set) var stages: [Stage] = []
    private var following: [Stage: [Stage]] = [:]
    /// この先に、残額から引く段階がある段階
    private(set) var leadsToDeduction: Set<Stage> = []

    /// 番号が同じで、どちらが先とも決められない段階
    private typealias Step = [Stage]

    public init(_ stages: some Sequence<Stage>) {
        // 1 つの要素が、共通の段階なら 1 本、分岐なら枝の数だけの並びを持つ
        var sections: [(isFork: Bool, paths: [[Step]])] = []
        let byNumber = Dictionary(grouping: Set(stages), by: \.number).sorted { $0.key < $1.key }
        var fork: [Character: [Step]] = [:]
        func closeFork() {
            guard !fork.isEmpty else { return }
            sections.append((true, fork.sorted { $0.key < $1.key }.map(\.value)))
            fork = [:]
        }
        for (_, sameNumber) in byNumber {
            let steps = Dictionary(
                grouping: sameNumber.sorted { ($0.name, $0.deducts ? 0 : 1) < ($1.name, $1.deducts ? 0 : 1) },
                by: \.branch)
            if let common = steps[nil] {
                closeFork()
                sections.append((false, [[common]]))
            }
            for case (let branch?, let step) in steps { fork[branch, default: []].append(step) }
        }
        closeFork()

        // 後ろから見て、その先の入り口を持っておく
        var entrance: Step = []
        for section in sections.reversed() {
            for path in section.paths {
                for (step, next) in zip(path, path.dropFirst() + [entrance]) {
                    for stage in step { following[stage] = next }
                }
            }
            let first = section.paths.flatMap { $0.first ?? [] }
            // 枝が 1 本だけなら、通らずに先へ進める
            entrance = section.isFork && section.paths.count == 1 ? first + entrance : first
        }
        self.stages = sections.flatMap { $0.paths.flatMap { $0.flatMap(\.self) } }
        // 次の段階は必ず後ろにあるので、後ろから見れば 1 回で決まる
        for stage in self.stages.reversed()
        where next(after: stage).contains(where: { $0.deducts || leadsToDeduction.contains($0) }) {
            leadsToDeduction.insert(stage)
        }
    }

    /// 次に進む段階。分かれるなら 2 つ以上、終わりなら空
    public func next(after stage: Stage) -> [Stage] { following[stage] ?? [] }
}

extension Budget {
    /// 段階のある流れ。フォルダの並びの順で、どの画面でもこの順に出す
    public var flows: [String?] {
        var seen: Set<String?> = []
        return stages.map(\.flow).filter { seen.insert($0).inserted }
    }

    /// 1 つの流れの段階。`StageOrder` の順
    public func stages(inFlow flow: String?) -> [StageFolder] { ordered(inFlow: flow).folders }

    private func ordered(inFlow flow: String?) -> (folders: [StageFolder], order: StageOrder) {
        let own = stages.filter { $0.flow == flow }
        let order = StageOrder(own.map(\.stage))
        // 書き方だけが違うフォルダは、同じ段階として読まれる
        let folders = Dictionary(grouping: own, by: \.stage)
        return (order.stages.flatMap { folders[$0] ?? [] }, order)
    }

    /// 取引が次に進む段階
    public func stages(after item: Case) -> [StageFolder] {
        let (folders, order) = ordered(inFlow: item.flow)
        let next = order.next(after: item.stage)
        return folders.filter { next.contains($0.stage) }
    }
}
