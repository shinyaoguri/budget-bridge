import Foundation

/// 開いている案件と、その編集の途中。
///
/// フォルダは別の Mac からも変わるので、読み直すたびに `follow` で合わせる。保存していない入力は消さない。
public struct CaseEdit: Identifiable, Sendable {
    /// 開いた 1 回ごとに変わる。前に開いていた案件への入力が、遅れて届いても混ざらないようにする
    public let id = UUID()
    /// 読めた中で最も新しい内容
    public private(set) var card: Board.Card
    /// ディスク上でのフォルダの番号。名前が変わっても同じ
    public private(set) var folderID: UInt64?
    public var draft: CaseDraft
    /// 案件の中の `メモ.txt`。一覧や残額とは別に、開いた後で読む
    public var memo = MemoState.loading
    /// 保存を始めてから、結果を読み直すまで
    public var isSaving = false
    /// 編集中に、ほかで名前が変わった。どうするかを人が選ぶまで保存しない
    public private(set) var isRenamedElsewhere = false
    /// 読み直したら見つからなかった
    public private(set) var isMissing = false
    private var original: CaseDraft

    public init(card: Board.Card, folderID: UInt64? = nil) {
        self.card = card
        self.folderID = folderID
        original = CaseDraft(folderName: card.folderName)
        draft = original
    }

    /// 保存していない変更があるか。書き方が違うだけで、同じ名前になるものは数えない
    public var isDirty: Bool { draft != original && (try? draft.folderName()) != card.folderName }

    /// 名前とメモのどちらかに、保存していない入力があるか
    public var hasUnsavedInput: Bool { isDirty || memo.edit?.isDirty == true }

    /// 保存するときの新しい名前。まだ保存できなければ `nil`
    public var nameToSave: String? {
        guard isDirty, !isSaving, !isRenamedElsewhere, !isMissing else { return nil }
        return try? draft.folderName()
    }

    /// 編集せずに、名前の書き方だけを標準の形に直すときの新しい名前
    public var tidiedName: String? {
        isDirty || isSaving || isMissing ? nil : CaseName.tidied(card.folderName)
    }

    /// 読み直した結果に合わせる
    ///
    /// - Parameter found: 同じ案件の今の内容。見つからなければ `nil`
    public mutating func follow(_ found: Board.Card?, folderID: UInt64? = nil) {
        isSaving = false
        guard let found else {
            isMissing = true
            return
        }
        isMissing = false
        self.folderID = folderID ?? self.folderID
        let wasDirty = isDirty
        let isRenamed = found.folderName != card.folderName
        card = found
        guard isRenamed else { return }
        original = CaseDraft(folderName: found.folderName)
        // 自分で保存したか、ほかで同じ名前にしたなら、もう直すところは無い
        isRenamedElsewhere = wasDirty && (try? draft.folderName()) != found.folderName
        if !isRenamedElsewhere { draft = original }
    }

    /// ほかで変わった名前を見たうえで、入力した内容の編集を続ける
    public mutating func keepDraft() { isRenamedElsewhere = false }

    /// 入力を捨てて、今の名前の内容に戻す
    public mutating func discardDraft() {
        draft = original
        isRenamedElsewhere = false
    }

    /// メモも含めて、保存していない入力をすべて捨てる
    public mutating func discardAll() {
        discardDraft()
        memo.edit?.discardDraft()
    }
}

extension Board.Card {
    /// 今のフォルダ名
    public var folderName: String { id.name ?? "" }
}

extension Ledger {
    /// すべての予算の案件
    public var cards: [Board.Card] {
        budgets.flatMap { budget in
            budget.cases.map { Board.Card(item: $0, budgetName: budget.name, budgetPath: budget.path) }
        }
    }

    /// 案件に付いているすべてのラベル
    public var labels: [String] {
        Set(budgets.flatMap(\.cases).flatMap(\.name.labels))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
