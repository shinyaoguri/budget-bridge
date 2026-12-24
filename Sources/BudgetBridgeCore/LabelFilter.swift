import Foundation

/// 選んだラベルがすべて付いている案件だけを出す。何も選んでいなければ、すべて出す
public struct LabelFilter: Hashable, Sendable {
    public struct Choice: Hashable, Sendable {
        public let label: String
        /// 今の条件に加えたときに残る案件の数
        public let count: Int
    }

    /// 選んだ順
    public private(set) var labels: [String] = []

    public init() {}

    public var isEmpty: Bool { labels.isEmpty }

    public func matches(_ name: CaseName) -> Bool { labels.allSatisfy(name.labels.contains) }

    /// 選んでいれば外し、いなければ加える
    public mutating func toggle(_ label: String) {
        if labels.contains(label) { labels.removeAll { $0 == label } } else { labels.append(label) }
    }

    /// 選べるラベル。加えると 1 件も残らないものは出さない。選んであるものは、外せるようにいつも出す
    public func choices(in budgets: [Budget]) -> [Choice] {
        var counts = Dictionary(uniqueKeysWithValues: labels.map { ($0, 0) })
        for item in budgets.flatMap(\.cases) where matches(item.name) {
            // 同じラベルが 2 回書かれていても、案件は 1 件
            for label in Set(item.name.labels) { counts[label, default: 0] += 1 }
        }
        return counts.map { Choice(label: $0.key, count: $0.value) }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
}
