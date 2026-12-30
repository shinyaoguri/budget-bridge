/// 案件だったフォルダが、段階として読まれるようになったことに気付くための控え。
///
/// `25_受取済` という段階が無いのに、そこへ案件を移すと、案件のフォルダ自身が `25_受取済` という段階になる。
/// 空なら中に手がかりが無いので、ディスク上の番号で前の読み取りと比べる。保存はしない (docs/decisions/0209)。
public struct FormerCases: Sendable {
    /// 案件と、案件だった段階の、案件としてのフォルダ名
    private var names: [UInt64: String] = [:]

    public init() {}

    /// 新しく読んだ結果と比べて `ledger.reviews` に足し、次に比べるために覚える
    public mutating func review(_ ledger: inout Ledger, identifiers: [FolderPath: UInt64]) {
        var next: [UInt64: String] = [:]
        for item in ledger.budgets.flatMap(\.cases) {
            if let id = identifiers[item.path] { next[id] = item.path.name }
        }
        for stage in ledger.budgets.flatMap(\.stages) {
            guard let id = identifiers[stage.path], let name = names[id] else { continue }
            ledger.reviews.append(Review(path: stage.path, reason: .caseReadAsStage(name: name)))
            // 直すまで知らせ続ける
            next[id] = name
        }
        names = next
    }
}
