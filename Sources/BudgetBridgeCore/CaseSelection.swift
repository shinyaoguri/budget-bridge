/// まとめて動かすために選んだ案件。詳細を開いている案件とは別に持つ
public struct CaseSelection: Hashable, Sendable {
    public private(set) var items: Set<FolderPath> = []
    /// 範囲で選ぶときの、もう片方の端
    private var anchor: FolderPath?

    public init() {}

    public var isEmpty: Bool { items.isEmpty }

    /// - Parameter opened: 詳細を開いている案件。1 件目を選ぶときは、これも選んでいたものとして加える
    public mutating func toggle(_ item: FolderPath, opened: FolderPath? = nil) {
        if isEmpty, let opened, opened != item { items.insert(opened) }
        if items.remove(item) == nil { items.insert(item) }
        anchor = items.contains(item) ? item : nil
    }

    /// 前に選んだものから、ここまでを加える。同じ列に無ければ、これだけを加える
    ///
    /// - Parameter column: 押した案件のある列の、上からの並び
    public mutating func extend(to item: FolderPath, in column: [FolderPath], opened: FolderPath? = nil) {
        if isEmpty, let opened {
            items.insert(opened)
            anchor = opened
        }
        guard let end = column.firstIndex(of: item) else { return }
        let start = anchor.flatMap { column.firstIndex(of: $0) }
        if start == nil { anchor = item }
        items.formUnion(column[min(start ?? end, end)...max(start ?? end, end)])
    }

    public mutating func add(_ added: some Sequence<FolderPath>) { items.formUnion(added) }

    public mutating func remove(_ removed: some Sequence<FolderPath>) {
        items.subtract(removed)
        if let anchor, !items.contains(anchor) { self.anchor = nil }
    }

    public mutating func clear() { self = CaseSelection() }

    /// 改名されたものを追い、見つからなくなったものを外す
    public mutating func follow(renamed: [(from: FolderPath, to: FolderPath)], in cards: [Board.Card]) {
        for (from, to) in renamed where items.remove(from) != nil {
            items.insert(to)
            if anchor == from { anchor = to }
        }
        remove(items.subtracting(cards.map(\.id)))
    }
}
