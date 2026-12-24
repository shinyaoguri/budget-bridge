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

/// 残額から引くかどうかを選ぶ 1 行。流れが違っても、同じ名前の段階は 1 つにまとめる
public struct StageRule: Hashable, Sendable, Identifiable {
    public let name: String
    public let deducts: Bool

    public var id: String { name }
}

extension Budget {
    /// 番号の順
    public var stageRules: [StageRule] {
        var seen: Set<String> = []
        return stages.map(\.stage).sorted { ($0.number, $0.name) < ($1.number, $1.name) }
            .filter { seen.insert($0.name).inserted }
            .map { StageRule(name: $0.name, deducts: rules.deducts($0)) }
    }
}
