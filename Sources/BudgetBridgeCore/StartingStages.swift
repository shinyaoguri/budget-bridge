import Foundation

/// これから作る予算に、初めに並べる段階 (docs/decisions/0248)。ルートの `メモ.txt` に、段階のフォルダ名を並べて書く。
/// すでにある予算の段階は、フォルダそのものなので、これとは関わらない
public struct StartingStages: Hashable, Sendable {
    /// `メモ.txt` に書く項目
    public static let itemName = "新しい予算の段階"

    /// `StageOrder` の順
    public let stages: [Stage]

    /// どこにも書いていないときの段階
    public static let standard = StartingStages(rows: standardRows)

    private static var standardRows: [NewStage] {
        NewBudget.standardStages.map { NewStage(name: $0.name, deducts: $0.deducts) }
    }

    /// 入力の行にしたもの
    public var rows: [NewStage] {
        stages.map { NewStage(name: $0.name, branch: $0.branch, deducts: $0.deducts) }
    }

    /// 番号を付けた、段階のフォルダ名
    public var folderNames: [String] {
        Stage.folderNames(for: stages.map { ($0.name, $0.branch, $0.deducts) }) ?? []
    }

    /// 書いていないか、読めなければ、標準の段階
    public init(memo: BudgetMemo?) {
        guard case .text(let text) = memo, let written = Self.written(in: Memo(text: text)) else {
            self = .standard
            return
        }
        self = written
    }

    private init(rows: [NewStage]) {
        let names = Stage.folderNames(for: rows.map { ($0.trimmedName, $0.branch, $0.deducts) })
        stages = StageOrder((names ?? []).compactMap(Stage.init(folderName:))).stages
    }

    /// 読点かコンマで区切った、段階のフォルダ名を読む。1 つでも読めなければ `nil`。
    /// 一部だけを読むと、足りない段階で予算を作ることになる
    private init?(value: String) {
        let names = value.split(whereSeparator: Self.isSeparator)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let read = names.compactMap(Stage.init(folderName:))
        guard read.count == names.count, read.count >= 2, read.allSatisfy({ Stage.isPlain($0.name) }),
            Set(read.map { NewBudget.key(of: $0.name) }).count == read.count
        else { return nil }
        stages = StageOrder(read).stages
    }

    private static func isSeparator(_ character: Character) -> Bool { "、,，".contains(character) }

    private static func written(in memo: Memo) -> StartingStages? {
        memo.lines.lazy.filter { $0.name.map(NameText.canonical) == itemName }
            .compactMap { StartingStages(value: $0.value) }.first
    }

    /// 入力した行を、段階として読み直せるか確かめる
    fileprivate static func checked(_ rows: [NewStage]) throws(BudgetProblem) -> StartingStages {
        let rows = rows.filter { !$0.trimmedName.isEmpty }
        let names = try NewBudget.folderNames(of: rows)
        for name in names { try NewBudget.check(name) }
        if let row = rows.first(where: { $0.trimmedName.contains(where: isSeparator) }) {
            throw .separatorInStageName(row.trimmedName)
        }
        let read = StartingStages(value: names.joined(separator: "、"))
        guard let read, Set(read.rows.map(\.content)) == Set(rows.map(\.content)) else { throw .misread }
        return read
    }

    /// 段階の項目だけを変えたメモ。変わらなければ `nil`。標準の段階なら、項目を消す
    fileprivate func newMemo(in text: String?) -> String? {
        var memo = Memo(text: text ?? "")
        let isStandard = rows.map(\.content) == Self.standard.rows.map(\.content)
        let old = Self.written(in: memo)
        guard isStandard ? old != nil : old?.rows.map(\.content) != rows.map(\.content) else { return nil }
        let isChanged = memo.setItem(
            named: Self.itemName, to: isStandard ? nil : folderNames.joined(separator: "、")
        ) { StartingStages(value: $0) != nil }
        return isChanged ? memo.text : nil
    }
}

extension Ledger {
    /// これから作る予算に、初めに並べる段階
    public var startingStages: StartingStages { StartingStages(memo: rootMemo) }
}

/// これから作る予算の段階を変えるときの入力
public struct StartingStagesEdit: Sendable {
    public var stages: [NewStage]
    private let original: StartingStages

    /// メモを読めていなければ `nil`。書き換えると、読めなかった分を失う
    init?(in ledger: Ledger) {
        switch ledger.rootMemo {
        case .unread, .unsupported: return nil
        case nil, .text: break
        }
        original = ledger.startingStages
        stages = original.rows
    }

    var isChanged: Bool { stages.map(\.content) != original.rows.map(\.content) }

    public var isStandard: Bool { stages.map(\.content) == StartingStages.standard.rows.map(\.content) }

    /// 標準の段階に戻す。書くのは、決めてから
    public mutating func useStandard() { stages = StartingStages.standard.rows }

    /// 変えた後に、予算を作るとできる段階のフォルダ名。今と変わらなければ `nil`
    public func newFolderNames() throws(BudgetProblem) -> [String]? {
        let new = try StartingStages.checked(stages)
        return new.rows.map(\.content) == original.rows.map(\.content) ? nil : new.folderNames
    }

    /// 入力を始めた後に、ほかで変えられたか
    public func isOutdated(in ledger: Ledger) -> Bool { ledger.startingStages != original }

    /// 変えた後の、ルートのメモ。変わらなければ `nil`
    ///
    /// - Parameter text: 今のメモ。ファイルが無ければ `nil`
    public func newMemo(in text: String?) throws(BudgetProblem) -> String? {
        try StartingStages.checked(stages).newMemo(in: text)
    }
}
