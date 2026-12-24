import Foundation

/// 予算ごとに決めた、残額から引く段階。予算のフォルダの `残額の計算.txt` の内容。
///
/// 残額に入れない段階だけを、`見積中: 引かない` のように 1 行に 1 つ書く。書かれていない段階は引く。ほかの行は 1 文字も変えない。
public struct BalanceRules: Hashable, Sendable {
    public static let fileName = "残額の計算.txt"

    /// 書かれているのに、そのとおりに計算できないこと
    public enum Problem: Hashable, Sendable {
        /// この予算に無い段階。改名されたのかもしれない
        case missingStage(String)
        /// 「引く」とも「引かない」とも決められない
        case unclear(String)
    }

    private struct Entry {
        let index: Int
        let stage: String
        let deducts: Bool?
    }

    private var memo: Memo

    public init(text: String = "") { memo = Memo(text: text) }

    public var text: String { memo.text }

    /// 書かれていないか、どちらとも決められなければ `nil`
    public subscript(stage: String) -> Bool? {
        let values = Set(entries.filter { $0.stage == stage }.map(\.deducts))
        return values.count == 1 ? values.first ?? nil : nil
    }

    /// 決めきれなければ引く。残額を多く見せない
    public func deducts(_ stage: Stage) -> Bool { self[stage.name] ?? true }

    /// 段階を引くかどうかを決める。
    ///
    /// - Parameter deducts: `nil` なら行を消す。行の無い段階は引く
    /// - Returns: 書いても読み直せない名前なので、書けなければ `false`
    public mutating func set(_ deducts: Bool?, for stage: String) -> Bool {
        let isNew = text.isEmpty
        let indices = entries.filter { $0.stage == stage }.map(\.index)
        guard let deducts else {
            for index in indices.reversed() { memo.removeItem(at: index) }
            return true
        }
        // 同じ段階が 2 行以上あれば、最初の 1 行にまとめる
        for index in indices.dropFirst().reversed() { memo.removeItem(at: index) }
        if indices.isEmpty {
            guard memo.addItem(named: stage) else { return false }
        }
        memo.setValue(deducts ? Self.yes : Self.no, at: indices.first ?? memo.lines.count - 1)
        if isNew { memo.body = Self.introduction }
        return true
    }

    /// 段階の名前が変わるのに合わせて、行の名前を変える。値は、読み取れないものもそのまま残す。
    ///
    /// 前から新しい名前の行があっても、変える元の行があれば、そちらを残す。
    ///
    /// - Parameter names: 名前の変わらない段階も含む、すべての段階の対応。同じ名前が 2 つに分かれるなら行を増やす
    /// - Returns: 書いても読み直せない名前。無ければ `nil`
    public mutating func rename(_ names: [StageRename]) -> String? {
        var targets: [String: [String]] = [:]
        for name in names where targets[name.from]?.contains(name.to) != true {
            targets[name.from, default: []].append(name.to)
        }
        // 変えない行は触らず、書かれた位置も変えない
        let old = entries
        let written = Set(old.map(\.stage))
        let replaced = Set(names.filter { $0.from != $0.to && written.contains($0.from) }.map(\.to))
        var added: [(name: String, value: String)] = []
        var removed: [Int] = []
        for entry in old {
            guard let new = targets[entry.stage] else {
                if replaced.contains(entry.stage) { removed.append(entry.index) }
                continue
            }
            let value = memo.lines[entry.index].value
            let kept = new.contains(entry.stage) ? entry.stage : new[0]
            if kept != entry.stage {
                guard memo.renameItem(at: entry.index, to: kept) else { return kept }
            }
            added += new.filter { $0 != kept }.map { ($0, value) }
        }
        for (name, value) in added where !entries.contains(where: { $0.stage == name }) {
            guard memo.addItem(named: name) else { return name }
            memo.setValue(value, at: memo.lines.count - 1)
        }
        for index in removed.reversed() { memo.removeItem(at: index) }
        return nil
    }

    /// 順に変える
    ///
    /// - Returns: 書いても読み直せない名前。無ければ `nil`
    public mutating func apply(_ changes: [RuleChange]) -> String? {
        for change in changes {
            guard set(change.new, for: change.stage) else { return change.stage }
        }
        return nil
    }

    func problems(in stages: Set<String>) -> [Problem] {
        var seen: Set<String> = []
        return entries.compactMap { entry in
            guard seen.insert(entry.stage).inserted else { return nil }
            if stages.contains(entry.stage) { return self[entry.stage] == nil ? .unclear(entry.stage) : nil }
            // 「担当: …」のような段階と関わりの無い行かもしれない。「引く」は、無くても残額が変わらない
            let isIgnored = entries.contains { $0.stage == entry.stage && $0.deducts == false }
            return isIgnored ? .missingStage(entry.stage) : nil
        }
    }

    private var entries: [Entry] {
        memo.lines.enumerated().compactMap { index, line in
            guard let name = line.name else { return nil }
            let value = Self.canonical(line.value)
            return Entry(
                index: index, stage: Self.canonical(name),
                deducts: value == Self.yes ? true : value == Self.no ? false : nil)
        }
    }

    /// 段階の名前と同じそろえ方にする
    private static func canonical(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
    }

    private static let yes = "引く"
    private static let no = "引かない"
    /// 項目が無くなると最初の行から読み直されるので、項目と読まれるコロンを使わない
    private static let introduction =
        "この予算の残額に入れない段階を、BudgetBridge に伝えるファイルです。書かれていない段階は、すべて残額から引きます。\n"
        + "いちばん上に、段階の名前、半角のコロン、「引かない」を 1 行に 1 つ書きます。空行の後は、自由に書けます。\n"
}

/// 段階 1 つ分の決めごとの変更。`nil` は、行が無いこと
public struct RuleChange: Hashable, Sendable {
    public let stage: String
    public let old: Bool?
    public let new: Bool?

    public init(stage: String, old: Bool?, new: Bool?) {
        self.stage = stage
        self.old = old
        self.new = new
    }

    public var reversed: RuleChange { RuleChange(stage: stage, old: new, new: old) }
}

/// 段階の名前が変わること
public struct StageRename: Hashable, Sendable {
    public let from: String
    public let to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }

    public var reversed: StageRename { StageRename(from: to, to: from) }
}

/// 残額から引くかどうかを選ぶ 1 行。流れが違っても、同じ名前の段階は 1 つにまとめる
public struct StageRule: Hashable, Sendable, Identifiable {
    public let name: String
    public let deducts: Bool

    public var id: String { name }
}

extension Budget {
    /// 段階の順
    public var stageRules: [StageRule] {
        var seen: Set<String> = []
        return StageOrder(stages.map(\.stage)).stages
            .filter { seen.insert($0.name).inserted }
            .map { StageRule(name: $0.name, deducts: rules.deducts($0)) }
    }
}
