import Foundation

/// これから作る案件。作る場所と、内容の入力
///
/// 場所を 1 つに決められないときは、推測で入れずに空にして選んでもらう。
public struct NewCase: Identifiable, Sendable {
    public let id = UUID()
    public var draft = CaseDraft() { didSet { filler.notice(draft) } }
    private var filler = DraftFiller()
    /// 名前ではなく、`メモ.txt` に書く
    public var invoiceNumber = "" { didSet { numberFiller.notice(invoiceNumber) } }
    private var numberFiller = InvoiceNumberFiller()
    public private(set) var budget: FolderPath?
    /// 作る先の段階のフォルダ
    public private(set) var stage: FolderPath?
    /// 作りたい列。`nil` なら、いちばん小さい番号の段階
    private var column: Board.Column.ID?

    /// - Parameters:
    ///   - budget: 画面で選んでいる予算。無ければ、予算が 1 つのときだけそれにする
    ///   - column: 作る先に選んだ列
    public init(in ledger: Ledger, budget: FolderPath? = nil, column: Board.Column.ID? = nil) {
        self.column = column
        if let budget = budget ?? (ledger.budgets.count == 1 ? ledger.budgets[0].path : nil) {
            choose(budget: budget, in: ledger)
        }
    }

    /// 同じ場所に続けて作る、内容が空の案件
    public func following() -> NewCase {
        var next = NewCase()
        next.take(placeOf: self)
        return next
    }

    private init() {}

    /// 作る場所だけを、ほかの案件と同じにする
    public mutating func take(placeOf other: NewCase) {
        (budget, stage, column) = (other.budget, other.stage, other.column)
    }

    /// 予算を変える。段階は、変える前と同じ列のものにする
    public mutating func choose(budget: FolderPath, in ledger: Ledger) {
        self.budget = budget
        let stages = ledger.budgets.first { $0.path == budget }?.stages ?? []
        let candidates: [StageFolder]
        if let column {
            candidates = stages.filter { Board.Column.ID($0.stage) == column }
        } else {
            let first = stages.map(\.stage.number).min()
            candidates = stages.filter { $0.stage.number == first }
        }
        stage = candidates.count == 1 ? candidates[0].path : nil
    }

    public mutating func choose(stage: StageFolder) {
        self.stage = stage.path
        column = Board.Column.ID(stage.stage)
    }

    /// 書類から読めた値を入れる。人が触った欄は変えない
    public mutating func fill(with proposal: DocumentProposal) {
        draft = filler.filling(draft, with: proposal)
        if let number = numberFiller.fill(with: proposal.invoiceNumber) { invoiceNumber = number }
    }

    /// 書類にある値の 1 つに決める。この後に読めた値では変えない
    public mutating func choose(_ choice: DocumentProposal.Choice) {
        draft = filler.choosing(choice, in: draft)
        if case .invoiceNumber(let number) = choice {
            numberFiller.hold()
            invoiceNumber = number
        }
    }

    /// 作る案件の `メモ.txt` の中身。書くことが無ければ `nil`
    ///
    /// - Parameter template: メモのひな形。UTF-8 でなければ、書き換えると壊すのでそのまま使う
    public func memo(from template: Data?) -> (data: Data?, isMissingNumber: Bool) {
        let number = invoiceNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !number.isEmpty else { return (template, false) }
        guard let text = String(validating: template ?? Data(), as: UTF8.self) else {
            return (template, true)
        }
        var memo = Memo(text: text)
        memo.setValue(number, named: Memo.invoiceNumberName)
        return (Data(memo.text.utf8), false)
    }

    /// 作るフォルダの位置
    public func destination(in ledger: Ledger) throws(NewCaseProblem) -> FolderPath {
        guard let budget = ledger.budgets.first(where: { $0.path == budget }) else { throw .noBudget }
        guard let stage = budget.stages.first(where: { $0.path == stage }) else { throw .noStage }
        let name: String
        do { name = try draft.folderName() } catch { throw .draft(error) }
        if let taken = ledger.caseNamed(name, near: budget) { throw .nameTaken(taken) }
        return stage.path.appending(name)
    }

    /// 同じ名前の案件があるときの、番号を付けた件名の案。要らないか、作れなければ `nil`
    ///
    /// フォルダ名の最後ではなく件名に付ける。`電球_500円 2` は、複製されたものと読まれる
    public func suggestedTitle(in ledger: Ledger) -> String? {
        guard case .nameTaken = problem(in: ledger) else { return nil }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        for number in 2...99 {
            var other = self
            other.draft.title = "\(title) \(number)"
            switch other.problem(in: ledger) {
            case nil: return other.draft.title
            case .nameTaken: continue
            default: return nil
            }
        }
        return nil
    }

    /// このままでは作れない理由
    public func problem(in ledger: Ledger) -> NewCaseProblem? {
        do {
            _ = try destination(in: ledger)
            return nil
        } catch { return error }
    }
}

/// 新しい案件を作れない理由。
public enum NewCaseProblem: Error, Hashable, Sendable {
    /// 予算をまだ選んでいないか、選んだ予算が無くなった
    case noBudget
    case noStage
    case draft(CaseDraftProblem)
    /// 同じまとまりに、同じ名前の案件がある
    case nameTaken(FolderPath)
}

extension Ledger {
    /// 同じまとまりにある、同じ名前の案件。別の段階にあっても、作ると「同じ名前」の確認が必要になる
    fileprivate func caseNamed(_ name: String, near budget: Budget) -> FolderPath? {
        // 多くのディスクは、大文字と小文字だけが違う名前を同じとみなす
        let key = FolderPath([name]).components[0].lowercased()
        return budgets.lazy.filter { $0.path.parent == budget.path.parent }.flatMap(\.cases)
            .first { $0.path.name?.lowercased() == key }?.path
    }
}
