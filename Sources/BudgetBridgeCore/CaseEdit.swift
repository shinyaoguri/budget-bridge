import Foundation

/// 開いている案件と、その編集の途中。
///
/// フォルダは別の Mac からも変わるので、読み直すたびに `follow` で合わせる。保存していない入力は消さない。
public struct CaseEdit: Identifiable, Sendable {
    /// 開いた 1 回ごとに変わる。前に開いていた案件への入力が、遅れて届いても混ざらないようにする
    public let id = UUID()
    /// 読めた中で最も新しい内容
    public private(set) var card: LocatedCase
    /// ディスク上でのフォルダの番号。名前が変わっても同じ
    public private(set) var folderID: UInt64?
    public var draft: CaseDraft { didSet { filler.notice(draft) } }
    /// 案件の中の `メモ.txt`。一覧や残額とは別に、開いた後で読む
    public var memo = MemoState.loading {
        didSet {
            // 読み込みや保存を待っていた番号も、ここで入る
            if let edit = memo.edit { numberFiller.notice(edit.draft.invoiceNumber) }
            fillInvoiceNumber()
        }
    }
    private var numberFiller = InvoiceNumberFiller()
    /// 保存を始めてから、結果を読み直すまで
    public private(set) var isSaving = false
    /// 保存しているのが選んだ種別か日付だけで、ほかに保存していない名前の入力が無い
    private var isSavingOnlyChoice = false
    /// 中の書類から読んだ値
    public private(set) var readings = DocumentReadings()
    /// 書類の写しを足している途中の回数
    public var additions = 0
    /// 編集中に、ほかで名前が変わった。どうするかを人が選ぶまで保存しない
    public private(set) var isRenamedElsewhere = false
    /// 読み直したら見つからなかった
    public private(set) var isMissing = false
    private var original: CaseDraft
    private var filler: DraftFiller

    public init(card: LocatedCase, folderID: UInt64? = nil) {
        self.card = card
        self.folderID = folderID
        original = CaseDraft(folderName: card.folderName)
        draft = original
        filler = DraftFiller(keeping: original)
    }

    /// 保存していない変更があるか。書き方が違うだけで、同じ名前になるものは数えない
    public var isDirty: Bool { draft != original && (try? draft.folderName()) != card.folderName }

    /// 名前とメモのどちらかに、保存していない入力があるか
    public var hasUnsavedInput: Bool { isDirty || memo.edit?.isDirty == true }

    /// 閉じると失う入力があるか。選んだ種別や日付をそのまま保存している間は、失うものが無い
    public var losesInputOnClose: Bool {
        isSaving && isSavingOnlyChoice ? memo.edit?.isDirty == true : hasUnsavedInput
    }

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
    public mutating func follow(_ found: LocatedCase?, folderID: UInt64? = nil) {
        isSaving = false
        // 保存や行き違いの間に読めた値は、新しい内容に合わせてから入れる
        defer { refill() }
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
        let before = original
        original = CaseDraft(folderName: found.folderName)
        if wasDirty, !isRenamedElsewhere, (try? draft.folderName()) != found.folderName,
            let merged = draft.merging(from: before, to: original)
        {
            draft = merged
            return
        }
        // 自分で保存したか、ほかで同じ名前にしたなら、もう直すところは無い
        isRenamedElsewhere = wasDirty && (try? draft.folderName()) != found.folderName
        guard !isRenamedElsewhere else { return }
        filler.rebase(on: original)
        draft = original
    }

    /// ほかで変わった名前を見たうえで、入力した内容の編集を続ける
    public mutating func keepDraft() {
        isRenamedElsewhere = false
        refill()
    }

    /// 入力を捨てて、今の名前の内容に戻す。書類から読めた値も、候補として並べるだけにする
    public mutating func discardDraft() {
        filler.hold(original)
        draft = original
        isRenamedElsewhere = false
    }

    public mutating func startSaving() { isSaving = true }

    /// 種別を選び、すぐに保存できるなら保存を始める。ほかの欄の入力は、保存せずに残す
    ///
    /// - Returns: 今の名前から種別だけを変えた、新しい名前。今の名前のままでよいか、名前を決められなければ `nil`。
    ///   決められないときは、入力した内容として残る
    public mutating func chooseKind(_ kind: String?, in kinds: ExpenseKinds) -> String? {
        saveChoice { $0.setKind(kind, in: kinds) }
    }

    /// カレンダーで日付を選び、種別と同じように、すぐに保存できるなら保存を始める
    ///
    /// - Parameter day: 日付を消すなら `nil`
    public mutating func chooseDay(_ day: CalendarDate?) -> String? {
        saveChoice { $0.date = day?.text ?? "" }
    }

    private mutating func saveChoice(_ choose: (inout CaseDraft) -> Void) -> String? {
        guard !isSaving else { return nil }
        choose(&draft)
        guard !isRenamedElsewhere, !isMissing else { return nil }
        var saved = original
        choose(&saved)
        guard saved.labelList != original.labelList || saved.date != original.date,
            let name = try? saved.folderName(), name != card.folderName
        else { return nil }
        isSaving = true
        isSavingOnlyChoice = (try? draft.folderName()) == name
        return name
    }

    /// 保存できなかった
    public mutating func failSaving() {
        isSaving = false
        refill()
    }

    /// メモも含めて、保存していない入力をすべて捨てる
    public mutating func discardAll() {
        discardDraft()
        discardMemo()
    }

    /// メモの入力を捨てる。書類から読めた番号も、候補として並べるだけにする
    public mutating func discardMemo() {
        numberFiller.hold()
        memo.edit?.discardDraft()
    }
}

extension CaseDraft {
    /// 名前のラベルと日付だけが変わったなら、変わった分を加えた入力。どちらを残すか決められなければ `nil`
    fileprivate func merging(from old: CaseDraft, to new: CaseDraft) -> CaseDraft? {
        var changed = old
        changed.labels = new.labels
        changed.date = new.date
        guard let name = try? changed.folderName(), name == (try? new.folderName()) else { return nil }
        var merged = self
        if new.date != old.date {
            // 入力でも別の日付に変えていれば、どちらにするかは人が決める
            guard [old.date, new.date].contains(date) else { return nil }
            merged.date = new.date
        }
        merged.applyLabelChange(from: old, to: new)
        return merged
    }

    /// 名前のラベルが変わった分だけを、入力にも加える。入力の途中のほかのラベルは残す
    fileprivate mutating func applyLabelChange(from old: CaseDraft, to new: CaseDraft) {
        guard labelList != old.labelList else {
            labels = new.labels
            return
        }
        let removed = old.labelList.filter { !new.labelList.contains($0) }
        let kept = labelList.filter { !removed.contains($0) }
        let added = new.labelList.filter { !old.labelList.contains($0) && !kept.contains($0) }
        labels = (added + kept).joined(separator: " ")
    }
}

/// 中の書類から読めた値。空の欄にだけ入れ、値のある欄は人が選ぶまで変えない
extension CaseEdit {
    /// 書類にある値のうち、今の名前と食い違うものと、今の名前に無いもの
    public var offers: DocumentProposal {
        readings.proposal.differing(from: original)
            .differing(fromInvoiceNumber: memo.edit?.savedInvoiceNumber ?? "")
    }

    /// 次に件名の案を頼む書類。件名があるか、人が触っていれば頼まない
    public var documentToTitle: String? { filler.takesTitle ? readings.nextToTitle : nil }

    /// 書類を読み始める
    ///
    /// - Parameter startingOver: 前に読んだ値を使わない
    public mutating func startReading(_ names: [String], startingOver: Bool = false) {
        if startingOver { readings = DocumentReadings() }
        readings.start(names)
        filler.reopen(draft)
        if memo.edit?.draft.invoiceNumber.allSatisfy(\.isWhitespace) != false { numberFiller.reopen() }
    }

    /// 読めた値を入れる。続きが読めたら、もう一度呼んでよい
    public mutating func read(_ source: DocumentProposal.Source, from name: String) {
        readings.update(name, with: source)
        refill()
    }

    public mutating func finishReading(_ name: String) { readings.finish(name) }

    /// 件名の案を頼み始める。`suggest` で終わる
    public mutating func startSuggesting(_ name: String) { readings.startSuggesting(name) }

    /// - Parameter title: 件名の案。作れなければ空
    public mutating func suggest(_ title: String, for name: String) {
        readings.suggest(title, for: name)
        refill()
    }

    /// 書類が無くなったので、そこから読んだ値も使わない
    public mutating func forgetReading(_ name: String) {
        readings.forget(name)
        refill()
    }

    /// 書類にある値の 1 つに決める
    public mutating func choose(_ choice: DocumentProposal.Choice) {
        draft = filler.choosing(choice, in: draft)
        if case .invoiceNumber(let number) = choice {
            numberFiller.hold()
            memo.edit?.setInvoiceNumber(number)
        }
    }

    /// 保存の途中で入力を変えると、ほかで名前を変えられたように見えるので、終わるまで待つ
    private mutating func refill() {
        fillInvoiceNumber()
        guard !isSaving, !isMissing, !isRenamedElsewhere else { return }
        draft = filler.filling(draft, with: readings.proposal)
    }

    /// ファイルに番号があるときと、ほかで書き換えられたメモをどうするか決めていないときは、何もしない
    private mutating func fillInvoiceNumber() {
        guard !isMissing, var edit = memo.edit, !edit.isSaving, edit.conflict == nil,
            edit.savedInvoiceNumber.allSatisfy(\.isWhitespace),
            let number = numberFiller.fill(with: readings.proposal.invoiceNumber),
            number != edit.draft.invoiceNumber
        else { return }
        edit.setInvoiceNumber(number)
        memo.edit = edit
    }
}
