import AppKit
import BudgetBridgeCore
import SwiftUI

/// 開いているシート
enum OpenSheet: Identifiable {
    case newCase(CaseEntry)
    case newBudget(NewBudget)
    case mergeCase(CaseMerge)
    case folderEdit(FolderEdit)
    case budgetColor(BudgetColorEdit)
    case kindColors(KindColorEdit)
    case problemReport(ProblemReport)

    var id: AnyHashable {
        switch self {
        case .newCase(let entry): entry.id
        case .newBudget(let new): new.id
        case .mergeCase(let merge): merge.id
        case .folderEdit(let edit): edit.id
        case .budgetColor(let edit): edit.id
        case .kindColors(let edit): edit.id
        case .problemReport(let report): report.id
        }
    }
}

/// ウィンドウに重ねて出すシート・ファイルの選択画面・削除の確認を開くところ。メニューも画面も、ここを通して開く
///
/// 同時に開くのは 1 つだけにする。重ねて頼むと、SwiftUI は後のものを出さず、出したことにだけなって、
/// 次に頼んでも出なくなる
@MainActor @Observable final class SheetPresenter {
    /// ファイルの選択画面
    enum FilePicker {
        case root
        /// 新しい案件に入れる書類
        case documents
        /// 開いている案件に足す書類
        case addedDocuments
    }

    /// 閉じるときは `nil` にする
    var sheet: OpenSheet?
    private(set) var filePicker: FilePicker?
    /// ゴミ箱へ移すかを確かめている予算。閉じるときは `nil` にする
    private(set) var budgetToDelete: Budget?
    /// 別の案件に重ねて落とした案件。まとめるかを確かめている。閉じるときは `nil` にする
    private(set) var overlap: CaseOverlap?
    /// 印刷画面か、その前の確認を出しているか
    private(set) var isPrinting = false
    @ObservationIgnored private let currentStore: () -> LedgerStore
    private var store: LedgerStore { currentStore() }

    /// - Parameter store: 今開いているもの。フォルダを選び直すと替わるので、使うたびに聞く
    init(store: @escaping () -> LedgerStore) { currentStore = store }

    /// ほかに何も開いていないか。入力を捨てるかを確かめている間も、開いているとみなす
    var canOpen: Bool {
        sheet == nil && filePicker == nil && budgetToDelete == nil && overlap == nil
            && !isPrinting && store.heldSelection == nil
    }

    var canCreateCase: Bool { canOpen && store.ledger?.budgets.isEmpty == false }
    var canCreateBudget: Bool { canOpen && store.ledger != nil }
    /// 左で選んでいる予算を変えられるか
    var canEditSelectedBudget: Bool { canOpen && store.selectedBudget != nil }

    /// - Parameter budget: `nil` なら、左で選んでいる予算
    func createCase(in budget: FolderPath? = nil, column: StageName? = nil) {
        guard canCreateCase, let ledger = store.ledger else { return }
        sheet = .newCase(
            CaseEntry(
                new: NewCase(in: ledger, budget: budget ?? store.budgetSelection?.budget, column: column)))
    }

    /// 書類を見ながら新しい案件を作る画面を開く。ほかの入力の途中なら、何もしない
    ///
    /// - Parameter budget: `nil` なら、左で選んでいる予算
    func importDocuments(_ urls: [URL], to budget: FolderPath? = nil, column: StageName? = nil) {
        guard canOpen, let ledger = store.ledger, !urls.isEmpty else { return }
        let keepsOriginal = store.keepsOriginals
        // Finder から落とした後、そのまま打てるようにする
        NSApp?.activate()
        sheet = .newCase(
            CaseEntry(
                new: NewCase(in: ledger, budget: budget ?? store.budgetSelection?.budget, column: column),
                documents: DocumentImport(
                    urls, read: { try ReceivedFiles.read($0, keepsOriginal: keepsOriginal) })))
    }

    /// 案件をまとめる先を選ぶ画面を開く
    func merge(_ card: LocatedCase) {
        guard canOpen, let ledger = store.ledger else { return }
        sheet = .mergeCase(CaseMerge(card, in: ledger))
    }

    func createBudget() {
        guard canCreateBudget, let ledger = store.ledger else { return }
        sheet = .newBudget(NewBudget(in: ledger, today: .today))
    }

    func edit(_ budget: Budget) {
        guard canOpen else { return }
        sheet = .folderEdit(.budget(BudgetEdit(budget, memo: store.ledger?.budgetMemos[budget.path])))
    }

    func editSelectedBudget() {
        if let budget = store.selectedBudget { edit(budget) }
    }

    /// 予算の色を選ぶ画面を開く
    func chooseColor(of budget: Budget) {
        guard canOpen else { return }
        sheet = .budgetColor(BudgetColorEdit(budget, color: store.ledger?.budgetColors[budget.path]))
    }

    func chooseColorOfSelectedBudget() {
        if let budget = store.selectedBudget { chooseColor(of: budget) }
    }

    /// 支出の種別の色を選ぶ画面を開く。並べるのは、この予算の種別の一覧
    func chooseKindColors(of budget: Budget) {
        guard canOpen, let ledger = store.ledger else { return }
        guard let kinds = ledger.expenseKinds(of: budget.path) else {
            store.problem = "予算の「\(Memo.fileName)」を読めていないので、支出の種別が分かりません"
            return
        }
        guard let edit = KindColorEdit(kinds, colors: ledger.kindColors) else {
            store.problem = "この予算の支出の種別には、色を付けられる名前がありません"
            return
        }
        sheet = .kindColors(edit)
    }

    func chooseKindColorsOfSelectedBudget() {
        if let budget = store.selectedBudget { chooseKindColors(of: budget) }
    }

    func rename(_ period: PeriodRename) {
        guard canOpen else { return }
        sheet = .folderEdit(.period(period))
    }

    func confirmDeletion(of budget: Budget) {
        guard canOpen else { return }
        budgetToDelete = budget
    }

    func closeDeletion() { budgetToDelete = nil }

    /// 案件を別の案件に重ねて落とした。1 件だけなら、まとめるかを確かめる
    ///
    /// - Returns: 扱ったか。いくつかをまとめて落としたときは、列へ移すつもりとみなして扱わない
    func drop(_ items: [FolderPath], on target: LocatedCase) -> Bool {
        guard items.count == 1, let item = items.first else { return false }
        // 少し動かして離しただけのときと、見つからないときは、何もしない
        guard canOpen, item != target.id, let source = store.ledger?.cards.first(where: { $0.id == item })
        else { return true }
        overlap = CaseOverlap(source: source, target: target)
        return true
    }

    func closeOverlap() { overlap = nil }

    /// 案件の中の PDF を集めて、1 つの印刷画面を出す。入らないものがあれば、先に確かめる
    ///
    /// - Parameters:
    ///   - confirm: 残りだけを印刷してよいか
    ///   - show: 印刷画面を出し、閉じるまで待つ。出せなければ `false`
    func printPDFs(
        of item: FolderPath, confirm: (GatheredPDFs) async -> Bool = PrintPanel.confirm,
        show: (GatheredPDFs) async -> Bool = PrintPanel.show
    ) async {
        let store = store
        guard canOpen, let pdfs = await store.gatherPDFs(of: item) else { return }
        // 集めている間に、別のフォルダを選び直した
        guard store === self.store else { return }
        guard canOpen else {
            store.problem = "ほかの画面を開いていたので、「\(pdfs.title)」を印刷しませんでした。閉じてから、もう一度印刷してください"
            return
        }
        isPrinting = true
        defer { isPrinting = false }
        if !pdfs.omitted.isEmpty {
            guard await confirm(pdfs) else { return }
        }
        if !(await show(pdfs)) { store.problem = "「\(pdfs.title)」の印刷画面を開けませんでした" }
    }

    func reportProblem() {
        guard canOpen else { return }
        sheet = .problemReport(store.problemReport())
    }

    func open(_ picker: FilePicker) {
        guard canOpen else { return }
        filePicker = picker
    }

    /// - Parameter picker: 閉じた選択画面。もう別のものを開いていれば、何もしない
    func close(_ picker: FilePicker) {
        if filePicker == picker { filePicker = nil }
    }
}

extension SheetPresenter {
    /// `fileImporter` に渡す、選択画面を開いているか
    func isChoosing(_ picker: FilePicker) -> Binding<Bool> {
        Binding(get: { self.filePicker == picker }, set: { if !$0 { self.close(picker) } })
    }
}
