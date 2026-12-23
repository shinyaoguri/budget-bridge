import Foundation

/// 予算ごとに決めた、残額から引く段階。予算のフォルダの `残額の計算.txt` の内容。
///
/// 番号の既定と違う段階だけを、`見積中: 引く` のように 1 行に 1 つ書く。ほかの行は 1 文字も変えない。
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

    public func deducts(_ stage: Stage) -> Bool { self[stage.name] ?? stage.phase.deductsByDefault }

    /// 段階を引くかどうかを決める。
    ///
    /// - Parameter deducts: `nil` なら行を消し、番号の既定に戻す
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
            // 「担当: …」のような、段階と関わりの無い行かもしれない
            let isRule = entries.contains { $0.stage == entry.stage && $0.deducts != nil }
            return isRule ? .missingStage(entry.stage) : nil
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
        "この予算の残額から引く段階を、BudgetBridge の既定から変えるためのファイルです。\n"
        + "いちばん上に、段階の名前、半角のコロン、「引く」か「引かない」を 1 行に 1 つ書きます。空行の後は、自由に書けます。\n"
}

extension Stage.Phase {
    /// 人が決めていないときに、残額から引くか
    var deductsByDefault: Bool {
        switch self {
        case .inProgress, .completed: true
        case .considering, .dismissed: false
        }
    }
}

/// 残額から引くかどうかを選ぶ 1 行。流れが違っても、同じ名前の段階は 1 つにまとめる
public struct StageRule: Hashable, Sendable, Identifiable {
    public let name: String
    public let deducts: Bool
    /// 番号の既定と違う
    public let isChanged: Bool

    public var id: String { name }
}

extension Budget {
    /// 番号の順
    public var stageRules: [StageRule] {
        var seen: Set<String> = []
        return stages.map(\.stage).sorted { ($0.number, $0.name) < ($1.number, $1.name) }
            .filter { seen.insert($0.name).inserted }
            .map { stage in
                let same = stages.map(\.stage).filter { $0.name == stage.name }
                return StageRule(
                    name: stage.name, deducts: same.allSatisfy(rules.deducts),
                    isChanged: same.contains { rules.deducts($0) != $0.phase.deductsByDefault })
            }
    }

    /// ファイルに書く値。番号の既定と同じなら、書かないので `nil`
    public func ruleToWrite(_ deducts: Bool, for stage: String) -> Bool? {
        stages.map(\.stage).ruleToWrite(deducts, for: stage)
    }

    /// 既定に戻すときに消す行の、段階の名前。見つからない段階も含む
    public var writtenRules: [String] {
        let names = Set(stages.map(\.stage.name))
        let missing = rules.problems(in: names).compactMap { problem -> String? in
            if case .missingStage(let name) = problem { name } else { nil }
        }
        return stageRules.map(\.name).filter(rules.mentions) + missing
    }
}

extension [Stage] {
    /// 番号の既定と同じなら `nil`
    func ruleToWrite(_ deducts: Bool, for name: String) -> Bool? {
        filter { $0.name == name }.allSatisfy { $0.phase.deductsByDefault == deducts } ? nil : deducts
    }
}

extension BalanceRules {
    fileprivate func mentions(_ stage: String) -> Bool { entries.contains { $0.stage == stage } }
}
