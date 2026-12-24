import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Observation

/// 読み取った結果と、読み直しの管理。
@MainActor @Observable
final class LedgerStore {
    typealias Scan = @Sendable (_ root: URL, _ fetching: Bool) throws -> FolderScan
    typealias MoveFolder = @Sendable (_ source: URL, _ destination: URL) throws -> Void
    typealias ReadMemo = @Sendable (_ folder: URL) throws -> MemoFile
    typealias SearchMemo = @Sendable (_ folder: URL, _ fetching: Bool) throws -> MemoFile
    typealias Trash = @Sendable (_ folder: URL) throws -> Void
    typealias Watch = @Sendable (_ root: URL) -> AsyncStream<Void>

    private(set) var root: URL?
    /// 一度も読めていなければ `nil`。読み直せなくなっても、前の結果を残す
    private(set) var ledger: Ledger?
    private(set) var urls: [FolderPath: URL] = [:]
    /// フォルダの形式。このアプリの知らない番号なら `ledger` を出さず、読み書きできると分かるまで何も変えない
    private(set) var format = LedgerFormat.unread
    private(set) var isFetching = false
    /// ルートを読めないときの理由
    private(set) var failure: String?
    private(set) var lastRead: Date?
    /// 直前の操作ができなかった理由。次の操作ができるか、人が閉じるまで残す
    var problem: String?
    /// 画面を見ただけでは分からない、できたこと。次の操作をするか、人が閉じるまで残す
    var notice: String?
    /// 不具合の報告に添える、最近の失敗。新しい順。ファイルには残さない
    private(set) var recentFailures: [ProblemReport.Failure] = []
    /// 新しい案件に入れるメモ
    private(set) var template = MemoTemplate.loading
    /// 詳細を開いている案件と、保存していない入力。移動や改名をしても追い続ける
    private(set) var edit: CaseEdit?
    /// 保存していない入力があるので、まだ応じていない選択
    private(set) var heldSelection: HeldSelection?
    /// 入れる予算があり、ほかの確認を待っていない
    var canCreateCase: Bool { ledger?.budgets.isEmpty == false && heldSelection == nil }
    /// まとめて動かすために選んだ案件
    var selection = CaseSelection()
    /// カンバンに出す案件の条件。隠れた案件に気付かないまま使い始めないよう、次に開くときまでは残さない
    var labelFilter = LabelFilter() {
        // 見えなくなるものを、選んだままにしない
        didSet { selection.follow([], in: visibleCards(in: ledger)) }
    }
    /// 検索欄の文字と、探すために集めたもの。変えるのは `LedgerStore+Search.swift` から
    var search = CaseSearch()
    /// 左で選んだ範囲。改名をしても追い続ける
    private var shownBudget: BudgetSelection? = .all
    /// 左の一覧で畳んでいるまとまり
    private(set) var collapsedPeriods: Set<FolderPath> = []
    /// カンバンで畳んでいる列
    private(set) var foldedColumns: Set<Board.Column.ID> = []
    /// 人が並べ替えた、予算の順番
    private(set) var budgetOrder = BudgetOrder()
    /// 作成・移動・改名を取り消すための記録先。ウィンドウが持つものを使う
    @ObservationIgnored weak var undoManager: UndoManager?

    @ObservationIgnored private var identifiers: [FolderPath: UInt64] = [:]
    @ObservationIgnored private var isReadingLocal = false
    /// 手元の分を読んでいる間に、フォルダが変わったと知らされたか
    @ObservationIgnored private var changedWhileReading = false
    /// ルートを選び直したら増やし、前のルートの読み取り結果を捨てる
    @ObservationIgnored private var generation = 0
    /// 取得を待っている間に、手元の分を読み直した回数
    @ObservationIgnored private var localReads = 0
    /// 変更を始めた回数。変更より前に始めた読み取りの結果を捨てるために使う
    @ObservationIgnored private var changes = 0
    /// まだ終わっていない変更の数
    @ObservationIgnored private var pendingChanges = 0
    @ObservationIgnored private var lastChange: Task<Void, Never>?
    /// 変更した後、まだ画面に出していないもの
    @ObservationIgnored private var unshownChanges: [FolderChange] = []
    /// 作ったばかりで、読み直したら詳細を開く案件
    @ObservationIgnored private var createdCase: FolderPath?
    /// メモを読んでいる途中の案件。取得を待っている間に、同じものを重ねて読まない
    @ObservationIgnored private var memoReads: Set<URL> = []
    /// メモの保存を始めたか終えた回数。保存より前に始めた読み取りの結果を捨てるために使う
    @ObservationIgnored private var memoChanges = 0
    @ObservationIgnored private var undoTargets: [UndoTarget] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scan: Scan
    @ObservationIgnored private let moveFolder: MoveFolder
    @ObservationIgnored private let readMemoFile: ReadMemo
    @ObservationIgnored let searchMemo: SearchMemo
    @ObservationIgnored private let trash: Trash
    @ObservationIgnored let extract: DocumentImport.Extract
    @ObservationIgnored let suggest: DocumentImport.Suggest
    /// 開いている案件の書類から値を読むもの。使うのは `CaseDocuments.swift` だけ
    @ObservationIgnored var valueReader: (edit: CaseEdit.ID, reader: DocumentValueReader<String>)?
    @ObservationIgnored private let watch: Watch

    private static let rootKey = "rootPath"
    /// ルートの場所ごとの、畳んでいるまとまり。見た目の好みなので、フォルダには残さない
    private static let collapsedKey = "collapsedPeriods"
    /// ルートの場所ごとの、畳んでいる列の名前
    private static let foldedKey = "foldedColumns"
    /// ルートの場所ごとの、並べ替えた予算の順番
    private static let orderKey = "budgetOrder"

    init(
        defaults: UserDefaults = .standard,
        scan: @escaping Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping MoveFolder = { try FolderWriter.move($0, to: $1) },
        readMemo: @escaping ReadMemo = { try FolderScanner.memo(in: $0) },
        searchMemo: @escaping SearchMemo = { try FolderScanner.memo(in: $0, fetching: $1) },
        trash: @escaping Trash = { try FolderWriter.moveToTrash($0) },
        extract: @escaping DocumentImport.Extract = DocumentImport.extractText,
        suggest: @escaping DocumentImport.Suggest = DocumentImport.suggestTitle,
        watch: @escaping Watch = { FolderWatcher.changes(in: $0) }
    ) {
        self.defaults = defaults
        self.scan = scan
        self.moveFolder = moveFolder
        readMemoFile = readMemo
        self.searchMemo = searchMemo
        self.trash = trash
        self.extract = extract
        self.suggest = suggest
        self.watch = watch
        root = defaults.string(forKey: Self.rootKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
        collapsedPeriods = savedCollapsedPeriods()
        foldedColumns = savedFoldedColumns()
        budgetOrder = savedBudgetOrder()
    }

    func choose(_ url: URL) async {
        defaults.set(url.path, forKey: Self.rootKey)
        generation += 1
        root = url
        collapsedPeriods = savedCollapsedPeriods()
        foldedColumns = savedFoldedColumns()
        budgetOrder = savedBudgetOrder()
        ledger = nil
        urls = [:]
        format = .unread
        failure = nil
        lastRead = nil
        problem = nil
        notice = nil
        recentFailures = []
        template = .loading
        edit = nil
        heldSelection = nil
        // 検索も終わる
        budgetSelection = .all
        labelFilter = LabelFilter()
        selection.clear()
        identifiers = [:]
        unshownChanges = []
        createdCase = nil
        forgetUndo()
        isReadingLocal = false
        changedWhileReading = false
        isFetching = false
        await refresh()
    }

    func setCollapsed(_ isCollapsed: Bool, period: FolderPath) {
        guard let root, collapsedPeriods.contains(period) != isCollapsed else { return }
        if isCollapsed { collapsedPeriods.insert(period) } else { collapsedPeriods.remove(period) }
        var saved = defaults.dictionary(forKey: Self.collapsedKey) ?? [:]
        saved[root.path] = collapsedPeriods.isEmpty ? nil : collapsedPeriods.map(\.components)
        defaults.set(saved, forKey: Self.collapsedKey)
    }

    func setFolded(_ isFolded: Bool, column: Board.Column.ID) {
        guard let root, foldedColumns.contains(column) != isFolded else { return }
        if isFolded { foldedColumns.insert(column) } else { foldedColumns.remove(column) }
        var saved = defaults.dictionary(forKey: Self.foldedKey) ?? [:]
        saved[root.path] = foldedColumns.isEmpty ? nil : foldedColumns.map(\.name)
        defaults.set(saved, forKey: Self.foldedKey)
    }

    /// まとまりの中の予算を、渡した順に並べる。空なら名前の順に戻す
    func arrange(_ budgets: [FolderPath], in period: FolderPath) {
        var order = budgetOrder
        order.arrange(budgets, in: period)
        // 動かさずに離しただけなら、名前の順のままにする
        guard budgets != self.budgets(in: period), order != budgetOrder else { return }
        change(order)
    }

    /// 同じまとまりの中で、予算を上 (負) か下へ動かす
    func shift(_ budget: FolderPath, by offset: Int) {
        var budgets = budgets(in: budget.parent)
        guard let index = budgets.firstIndex(of: budget), budgets.indices.contains(index + offset) else {
            return
        }
        budgets.swapAt(index, index + offset)
        arrange(budgets, in: budget.parent)
    }

    private func budgets(in period: FolderPath) -> [FolderPath] {
        (ledger?.budgets ?? []).map(\.path).filter { $0.parent == period }
    }

    /// 並べ替えも取り消せるようにする。できないと、⌘Z でその前の別の変更が戻る
    private func change(_ order: BudgetOrder) {
        let old = budgetOrder
        keep(order)
        ledger?.arrange(by: order)
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.change(old) }
        }
        undoManager?.setActionName("予算の並べ替え")
    }

    private func keep(_ order: BudgetOrder) {
        guard let root, order != budgetOrder else { return }
        budgetOrder = order
        var saved = defaults.dictionary(forKey: Self.orderKey) ?? [:]
        saved[root.path] = order.paths.isEmpty ? nil : order.paths.map(\.components)
        defaults.set(saved, forKey: Self.orderKey)
    }

    private func savedBudgetOrder() -> BudgetOrder {
        guard let root else { return BudgetOrder() }
        let saved = defaults.dictionary(forKey: Self.orderKey)?[root.path] as? [[String]]
        return BudgetOrder((saved ?? []).map { FolderPath($0) })
    }

    private func savedFoldedColumns() -> Set<Board.Column.ID> {
        guard let root else { return [] }
        let saved = defaults.dictionary(forKey: Self.foldedKey)?[root.path] as? [String]
        return Set((saved ?? []).map(Board.Column.ID.init(name:)))
    }

    /// 左で選んだ、カンバンに出す範囲
    var budgetSelection: BudgetSelection? {
        get { shownBudget }
        set {
            endSearch()
            guard newValue != shownBudget else { return }
            shownBudget = newValue
            // 見えなくなるものを、選んだままにしない
            selection.clear()
            // 作ったばかりの予算が、畳んだまとまりに隠れたままにならないようにする
            if let budget = newValue?.budget { setCollapsed(false, period: budget.parent) }
        }
    }

    /// 左で選んだ予算。「すべての予算」か、フォルダが改名されて見つからなければ `nil`
    var selectedBudget: Budget? {
        guard let path = shownBudget?.budget else { return nil }
        return ledger?.budgets.first { $0.path == path }
    }

    /// 詳細に出す案件。カンバンに出ている予算のものだけにする。検索中は、どの予算のものでも出す。
    /// 保存していない入力があれば、ほかを見ていても、見つからなくなっても出し続ける
    var shownEdit: CaseEdit? {
        guard let edit else { return nil }
        let isInScope = isSearching || selectedBudget?.path == edit.card.budgetPath
        return edit.hasUnsavedInput || isInScope && !edit.isMissing ? edit : nil
    }

    private func savedCollapsedPeriods() -> Set<FolderPath> {
        guard let root else { return [] }
        let saved = defaults.dictionary(forKey: Self.collapsedKey)?[root.path] as? [[String]]
        return Set((saved ?? []).map { FolderPath($0) })
    }

    /// ルートの下が変わったと知らされるたびに読み直す。やめるまで戻らない。
    ///
    /// 背面にいる間は読まない。前面に戻したときに読む
    func followFolder(isActive: () -> Bool) async {
        guard let root else { return }
        for await _ in watch(root) where isActive() {
            // 途中の読み取りには、この変更が入っていないことがある
            if isReadingLocal { changedWhileReading = true }
            // 取得が止まっても、次の知らせまで止めない
            Task { await refresh() }
        }
    }

    /// 手元にある分をすぐ見せ、足りない分があれば取得しながら読み直す。
    ///
    /// 取得はオフラインだと長く止まることがある。止まっている間も、手元の分の読み直しは続ける。
    func refresh() async {
        // 変更の途中は読まない。終わったら読み直す
        guard let root, !isReadingLocal, pendingChanges == 0 else { return }
        let current = generation
        let changesBefore = changes
        isReadingLocal = true
        let local = await run(root, fetching: false)
        guard current == generation else { return }
        isReadingLocal = false
        if changedWhileReading {
            changedWhileReading = false
            Task { await refresh() }
        }
        // 読んでいる間に変更した。古い結果を見せると、動かしたカードが元の列へ戻って見える
        guard changesBefore == changes else { return await refresh() }
        localReads += 1

        if case .success(let found) = local {
            var hasUnread = found.format == .unread
            if follow(found.format) {
                let ledger = read(found)
                hasUnread =
                    hasUnread || !ledger.unread.isEmpty || ledger.budgetMemos.values.contains(.unread)
                // 前に見えていた場所が一瞬「未取得」に戻らないよう、取得を待てるときは待つ
                let known = Set(self.ledger?.unread ?? [])
                if self.ledger == nil || isFetching || !unshownChanges.isEmpty
                    || known.isSuperset(of: ledger.unread)
                {
                    show(ledger, of: found)
                }
            }
            if !hasUnread { return }
        }
        guard !isFetching else { return }

        isFetching = true
        let startedAt = localReads
        let fetched = await run(root, fetching: true)
        guard current == generation else { return }
        isFetching = false
        switch fetched {
        case .success(let found):
            if localReads == startedAt, changesBefore == changes {
                guard follow(found.format) else { return }
                show(read(found), of: found)
            } else {
                // 待っている間に新しい状態を読んでいるので、古い結果で上書きしない
                await refresh()
            }
        case .failure(let error):
            failure = error.localizedDescription
            recentFailures.remember(.init("フォルダの読み取り", error))
        }
    }

    /// 形式の番号を確かめる。知らない番号なら、残額を間違えて見せないように、前の結果も消す
    ///
    /// - Returns: 中を読んで見せてよいか
    private func follow(_ found: LedgerFormat) -> Bool {
        // 読めないものは、前に読めた番号を使う
        if found != .unread { format = found }
        guard case .newer = format else { return true }
        failure = nil
        lastRead = .now
        ledger = nil
        urls = [:]
        selection.clear()
        endSearch()
        return false
    }

    /// `follow` で決めた番号を添えて読む
    private func read(_ found: FolderScan) -> Ledger {
        var ledger = Ledger.read(root: found.root)
        ledger.format = format
        ledger.budgetMemos = found.budgetMemos
        return ledger
    }

    private func show(_ ledger: Ledger, of scan: FolderScan) {
        failure = nil
        lastRead = .now
        followEdit(in: ledger, identifiers: scan.identifiers)
        let renames = unshownChanges.flatMap(\.renames)
        var ledger = ledger
        ledger.keepMemos(from: self.ledger, renames: renames)
        // 作ったものが隠れたままだと、作れなかったように見える
        if let created = ledger.cards.first(where: { $0.id == createdCase }) {
            endSearch()
            if !labelFilter.matches(created.item.name) { labelFilter = LabelFilter() }
        }
        search.index?.follow(ledger, renames: renames)
        if let budget = shownBudget?.budget { shownBudget = .budget(budget.relocated(by: renames)) }
        selection.follow(renames, in: visibleCards(in: ledger))
        for period in collapsedPeriods {
            let new = period.relocated(by: renames)
            guard new != period else { continue }
            setCollapsed(false, period: period)
            setCollapsed(true, period: new)
        }
        var order = budgetOrder
        order.relocate(by: renames)
        keep(order)
        ledger.arrange(by: order)
        unshownChanges = []
        identifiers = scan.identifiers
        if self.ledger != ledger { self.ledger = ledger }
        if urls != scan.urls { urls = scan.urls }
        // 別の案件に入力の途中なら、そのまま続けてもらう
        if let createdCase, edit?.hasUnsavedInput != true { open(createdCase) }
        createdCase = nil
    }

    /// カンバンに出ている案件。選んでおけるのはこれだけなので、選んだ案件は必ず 1 つの予算のものになる
    private func visibleCards(in ledger: Ledger?) -> [Board.Card] {
        (ledger?.cards ?? []).filter {
            $0.budgetPath == shownBudget?.budget && labelFilter.matches($0.item.name)
        }
    }

    private func followEdit(in ledger: Ledger, identifiers: [FolderPath: UInt64]) {
        guard let edit else { return }
        let path = edit.card.id.relocated(by: unshownChanges.flatMap(\.renames))
        let cards = ledger.cards
        // 同じ名前の別のフォルダに入れ替わっていることもあるので、番号で先に探す
        let found =
            edit.folderID.flatMap { id in cards.first { identifiers[$0.id] == id } }
            ?? cards.first { $0.id == path }
        self.edit?.follow(found, folderID: found.flatMap { identifiers[$0.id] })
    }

    private func run(_ root: URL, fetching: Bool) async -> Result<FolderScan, any Error> {
        let scan = scan
        return await onOwnThread { try scan(root, fetching) }
    }
}

/// 取得で長く止まることがあるので、Swift の並行処理が使うスレッドを塞がない
func onOwnThread<Value: Sendable>(
    _ body: @escaping @Sendable () throws -> Value
) async -> Result<Value, any Error> {
    await withCheckedContinuation { continuation in
        Thread.detachNewThread { continuation.resume(returning: Result { try body() }) }
    }
}

/// 新しい案件に入れるメモの、読み取りの状態
enum MemoTemplate: Equatable {
    case loading
    /// 置いていない
    case none
    case ready(Data)
    /// 読めないので、使わずに作る
    case failed
}

extension LedgerStore {
    /// 開いている案件のメモを読む。保存していない文は消さない
    func readMemo() async {
        guard let edit, !edit.isMissing, edit.memo.edit?.isSaving != true, let folder = urls[edit.card.id],
            memoReads.insert(folder).inserted
        else { return }
        let changesBefore = memoChanges
        let read = readMemoFile
        let result = await onOwnThread { try read(folder) }
        memoReads.remove(folder)
        // 読んでいる間に保存した。古い中身と比べると、ほかで書き換えられたように見える
        guard changesBefore == memoChanges else { return await readMemo() }
        // 待っている間に、別の案件を開いたか、改名した
        guard let now = self.edit, urls[now.card.id] == folder else { return }
        if case .failure(let error) = result { recentFailures.remember(.init("メモの読み取り", error)) }
        updateEdit(now.id) {
            switch result {
            case .success(let found): $0.memo.follow(found)
            case .failure(let error): $0.memo.fail(error.localizedDescription)
            }
        }
    }

    func saveMemo() async {
        guard let edit, !edit.isMissing, !edit.isSaving, let memo = edit.memo.edit,
            let text = memo.textToSave,
            let folder = urls[edit.card.id]
        else { return }
        if let message = format.message {
            problem = message
            return
        }
        updateEdit(edit.id) { $0.memo.edit?.isSaving = true }
        let current = generation
        memoChanges += 1
        // 移動や改名の途中で保存しないよう、同じ順番待ちに並ぶ
        let previous = lastChange
        let task = Task {
            _ = await previous?.value
            return await onOwnThread { try FolderWriter.saveMemo(text, in: folder, replacing: memo.base) }
        }
        lastChange = Task { _ = await task.value }
        let result = await task.value
        memoChanges += 1
        updateEdit(edit.id) { $0.memo.edit?.isSaving = false }
        switch result {
        case .success:
            problem = nil
            updateEdit(edit.id) { $0.memo.edit?.saved(text) }
        case .failure(MemoWriteError.changed(.unsupported)):
            problem = "メモが、ほかで UTF-8 ではない形に書き換えられたので、保存しませんでした。入力は残してあります"
        case .failure(MemoWriteError.changed(let found)):
            updateEdit(edit.id) { $0.memo.follow(found) }
        case .failure(let error):
            if case MemoWriteError.failed(let reason) = error {
                problem = reason.memoMessage
            } else {
                problem = error.localizedDescription
            }
            if current == generation { recentFailures.remember(.init("メモの保存", error)) }
        }
        // 新しくできたメモを、中の書類にも出す
        Task { await refresh() }
    }

    /// 新しい案件に入れるひな形を読む
    func readTemplate() async {
        guard let root else { return }
        let current = generation
        template = .loading
        let result = await onOwnThread { try FolderScanner.memoTemplate(in: root) }
        guard current == generation else { return }
        template =
            switch result {
            case .success(let data?): .ready(data)
            case .success(nil): .none
            case .failure: .failed
            }
    }
}

/// 保存していない入力を捨ててよいと決まったら、次に開く案件
struct HeldSelection: Hashable {
    /// `nil` なら詳細を閉じる
    let item: FolderPath?
}

extension LedgerStore {
    /// 詳細を開いている案件。保存していない入力があれば、変える前に確かめる
    var selectedCase: FolderPath? {
        get { edit?.card.id }
        set {
            guard newValue != selectedCase else { return }
            if edit?.hasUnsavedInput == true {
                heldSelection = HeldSelection(item: newValue)
            } else {
                open(newValue)
            }
        }
    }

    /// 詳細の欄が開け閉めされたことに応じる。閉じられたら案件を閉じるが、保存していない入力があれば先に確かめる。
    /// - Returns: 欄を開いておくべきか。案件が無ければ、開こうとしても開かない
    func settleDetail(isOpen: Bool) -> Bool {
        // ほかの予算を見ていて出していないだけの案件は、閉じない
        if !isOpen, shownEdit != nil { selectedCase = nil }
        return shownEdit != nil
    }

    /// 案件のある予算へ移り、詳細を開く
    func show(_ card: Board.Card) {
        budgetSelection = .budget(card.budgetPath)
        // 開いたのにカードが無いと、違うところへ来たように見える
        if !labelFilter.matches(card.item.name) { labelFilter = LabelFilter() }
        selectedCase = card.id
    }

    private func open(_ item: FolderPath?) {
        edit = ledger?.cards.first { $0.id == item }.map { CaseEdit(card: $0, folderID: identifiers[$0.id]) }
    }

    /// 入力を捨てて、待たせていた選択に応じる
    func discardAndSelect() {
        guard let heldSelection else { return }
        self.heldSelection = nil
        open(heldSelection.item)
    }

    func keepEditing() { heldSelection = nil }

    /// 開いている案件の入力を失う操作の前に呼ぶ。保存していない入力があるときだけ `confirm` で確かめる
    func mayDiscardInput(_ confirm: (_ folderName: String) -> Bool) -> Bool {
        guard let edit, edit.hasUnsavedInput else { return true }
        return confirm(edit.card.folderName)
    }

    func discardInput() {
        guard let edit else { return }
        updateEdit(edit.id) { $0.discardAll() }
    }

    /// - Parameter id: 入力を受けた画面が開いている編集。もう別の案件を開いていれば、何もしない
    func updateEdit(_ id: CaseEdit.ID, _ change: (inout CaseEdit) -> Void) {
        guard edit?.id == id else { return }
        change(&edit!)
    }

    /// 入力した内容で、案件のフォルダ名を変える
    func save() async {
        guard let edit, let name = edit.nameToSave else { return }
        await rename(edit, to: name)
    }

    /// 内容は変えずに、名前の書き方だけを標準の形に直す
    func tidy() async {
        guard let edit, let name = edit.tidiedName else { return }
        await rename(edit, to: name)
    }

    private func rename(_ edit: CaseEdit, to name: String) async {
        let path = edit.card.id
        guard let source = urls[path] else {
            problem = FolderWriteError.sourceMissing.message(for: .rename)
            return
        }
        updateEdit(edit.id) { $0.startSaving() }
        let isDone = await run(
            FolderChange(
                operation: .rename, source: source, destination: FolderWriter.renamed(source, to: name),
                from: path, to: FolderPath(path.parent.components + [name])))
        // うまくいったときは、読み直した結果が届くまで待つ
        if !isDone { updateEdit(edit.id) { $0.failSaving() } }
    }
}

/// フォルダを 1 つ変えた記録。取り消すときは逆向きに使う
struct FolderChange: Sendable {
    enum Operation {
        case move, rename
        /// 案件のフォルダを作る。元と先は同じ場所にする
        case create
        /// 作った案件を、作ったときのままのときだけ取り除く。元と先は同じ場所にする
        case uncreate
        /// 予算のフォルダを、段階ごと作る。元と先は同じ場所にする
        case createBudget
        /// 作った予算のフォルダを、作ったときのままならゴミ箱へ移す。元と先は同じ場所にする
        case discardBudget
        /// 管理の対象から外す・対象に戻す。名前の先頭の印だけを変える
        case exclude, include
        /// 段階を残額から引くかどうかを変える。元と先は予算のフォルダにする
        case setRule
        /// すでにある案件に書類を 1 つ足す。元と先は案件のフォルダにする
        case addDocument
        /// 予算の名前・金額・段階を変える。元と先は予算のフォルダにする
        case editBudget
        /// まとまりの名前を変える
        case renamePeriod
        /// 予算のフォルダを、中身ごとゴミ箱へ移す。取り消せない。元と先は同じ場所にする
        case deleteBudget
        /// 足した書類を、足したときのままなら元の場所へ戻す。元と先は案件のフォルダにする
        case discardDocument

        var reversed: Operation {
            switch self {
            case .move, .rename, .setRule, .editBudget, .renamePeriod, .deleteBudget: self
            case .create: .uncreate
            case .uncreate: .create
            case .createBudget: .discardBudget
            case .discardBudget: .createBudget
            case .exclude: .include
            case .include: .exclude
            case .addDocument: .discardDocument
            case .discardDocument: .addDocument
            }
        }

        /// 「取り消す」と「やり直す」のメニューに出す名前
        var undoName: String {
            switch self {
            case .move: "案件の移動"
            case .rename: "案件の名前の変更"
            case .create, .uncreate: "案件の作成"
            case .createBudget, .discardBudget: "予算の作成"
            case .exclude, .include: "対象外の変更"
            case .setRule: "残額から引く段階の変更"
            case .addDocument, .discardDocument: "書類の追加"
            case .editBudget: "予算の変更"
            case .renamePeriod: "まとまりの名前の変更"
            case .deleteBudget: "予算の削除"
            }
        }
    }

    let operation: Operation
    let source: URL
    let destination: URL
    let from: FolderPath
    let to: FolderPath
    /// 作るときに入れる `メモ.txt` の中身
    var memo: Data?
    /// 案件を作るときに入れる書類。足すときは 1 つだけ
    var documents: [SourceDocument] = []
    /// 予算を作るときに、中に入れるフォルダ
    var contents: [NewFolder] = []
    /// 予算を作るときに、案内も置くルート
    var guideRoot: URL?
    /// ルートに無ければ置く案内。置いた後は、実際に置いたものだけにする
    var guides: [RootGuide] = []
    /// 予算か段階を変えるときに、順に行うこと
    var steps: [FolderStep] = []
    /// `steps` で名前が変わるフォルダ
    var stepRenames: [FolderRename] = []

    var reversed: FolderChange {
        FolderChange(
            operation: operation.reversed, source: destination, destination: source, from: to, to: from,
            memo: memo, documents: documents, contents: contents, guideRoot: guideRoot,
            guides: guides, steps: steps.reversed().map(\.reversed), stepRenames: stepRenames.reversedRenames)
    }

    /// 場所の変わるフォルダ
    var renames: [FolderRename] { steps.isEmpty ? [FolderRename(from: from, to: to)] : stepRenames }
}

/// 取り消しの記録 1 つ分。まとめて行った変更は、1 回で取り消す
@MainActor private final class UndoTarget {
    /// うまくいかなかったものは、後から外す
    var changes: [FolderChange]

    init(_ changes: [FolderChange]) { self.changes = changes }
}

/// できなかった変更と、その理由
struct ChangeFailure: Error {
    /// 理由だけで何のことか分かるなら `nil`
    let item: FolderPath?
    let reason: String
}

extension LedgerStore {
    /// 案件のフォルダを作り、詳細を開く
    ///
    /// - Parameter documents: 入れる書類
    /// - Returns: 作れたか。作れなければ `problem` に理由が残る。作れても、元の場所に残った書類か、書けなかった請求書番号があれば `problem` で知らせる
    func create(_ new: NewCase, documents: [SourceDocument] = []) async -> Bool {
        guard let ledger else { return refuse() }
        let path: FolderPath
        do { path = try new.destination(in: ledger) } catch {
            problem = error.message
            return false
        }
        guard let stage = urls[path.parent], let name = path.name else {
            problem = FolderWriteError.destinationMissing.message(for: .create)
            return false
        }
        let folder = FolderWriter.child(of: stage, named: name)
        let found: Data? = if case .ready(let data) = template { data } else { nil }
        let memo = new.memo(from: found)
        let isDone = await run(
            FolderChange(
                operation: .create, source: folder, destination: folder, from: path, to: path,
                memo: memo.data, documents: documents))
        if isDone, memo.isMissingNumber {
            let message = "「\(Memo.templateFileName)」が UTF-8 のテキストではないので、請求書番号をメモに書いていません"
            problem = [problem, message].compactMap(\.self).joined(separator: "\n")
        }
        return isDone
    }

    /// 予算のフォルダを、段階ごと作る。まとまりのフォルダが無ければ、それも作る
    ///
    /// - Returns: 作った予算の位置。作れなければ `nil` で、`problem` に理由が残る
    func create(_ new: NewBudget) async -> FolderPath? {
        guard let root, let ledger else {
            _ = refuse()
            return nil
        }
        let plan: NewBudget.Plan
        do { plan = try self.plan(for: new, in: ledger) } catch {
            problem = error.message
            return nil
        }
        var path = plan.budget
        var contents = plan.stages.map { NewFolder($0.name) }
        var memo = plan.memo.map { Data($0.utf8) }
        if urls[path.parent] == nil {
            contents = [NewFolder(path.name ?? "", contents, memo: memo)]
            memo = nil
            path = path.parent
        }
        let folder = FolderWriter.child(of: urls[path.parent] ?? root, named: path.name ?? "")
        let isDone = await run(
            FolderChange(
                operation: .createBudget, source: folder, destination: folder, from: path, to: path,
                memo: memo, contents: contents, guideRoot: root,
                // 番号を付ける前からあるフォルダには、番号を書き足さない
                guides: ledger.budgets.isEmpty ? [.people, .agents] : [.agents]))
        return isDone ? plan.budget : nil
    }

    /// 入力している間に、知らない形式に変わっていたことを伝える
    private func refuse() -> Bool {
        problem = format.message
        return false
    }

    func plan(for new: NewBudget, in ledger: Ledger) throws(BudgetProblem) -> NewBudget.Plan {
        try new.plan(in: ledger, rootName: root?.lastPathComponent ?? "")
    }

    func plan(for edit: BudgetEdit, in ledger: Ledger) throws(BudgetProblem) -> BudgetEdit.Plan {
        try edit.plan(in: ledger, rootName: root?.lastPathComponent ?? "")
    }

    func plan(for period: PeriodRename, in ledger: Ledger) throws(BudgetProblem) -> FolderRename? {
        try period.plan(in: ledger, rootName: root?.lastPathComponent ?? "")
    }

    /// 予算の名前・金額・段階と、期間と日付を変える
    ///
    /// - Returns: 変えられたか、変えるところが無かったか。変えられなければ `problem` に理由が残る
    func save(_ edit: BudgetEdit) async -> Bool {
        guard let ledger else { return refuse() }
        do {
            let plan = try plan(for: edit, in: ledger)
            return await change(plan, of: edit.original.path, replacing: edit.schedule?.base)
        } catch {
            problem = error.message
            return false
        }
    }

    /// まとまりの名前を変える
    ///
    /// - Returns: 変えられたか、変えるところが無かったか。変えられなければ `problem` に理由が残る
    func save(_ period: PeriodRename) async -> Bool {
        guard let ledger else { return refuse() }
        let rename: FolderRename?
        do { rename = try plan(for: period, in: ledger) } catch {
            problem = error.message
            return false
        }
        guard let rename else { return true }
        guard let folder = urls[rename.from] else {
            problem = FolderWriteError.sourceMissing.message(for: .renamePeriod)
            return false
        }
        return await run(
            FolderChange(
                operation: .renamePeriod, source: folder,
                destination: FolderWriter.renamed(folder, to: rename.to.name ?? ""), from: rename.from,
                to: rename.to))
    }

    /// 予算のフォルダを、中の案件や書類ごとゴミ箱へ移す。取り消せないので、人に確かめてから呼ぶ
    ///
    /// - Returns: 移せたか。移せなければ `problem` に理由が残る
    @discardableResult
    func delete(_ budget: Budget) async -> Bool {
        // ルート自身が予算なら、移すと管理するフォルダを見失う
        guard !budget.path.components.isEmpty, let folder = urls[budget.path] else {
            problem = FolderWriteError.sourceMissing.message(for: .deleteBudget)
            return false
        }
        let current = generation
        let (_, failures) = await finish([
            FolderChange(
                operation: .deleteBudget, source: folder, destination: folder, from: budget.path,
                to: budget.path)
        ])
        report(failures, of: 1)
        guard failures.isEmpty else { return false }
        // 移している間に、別のフォルダを選び直していることがある
        guard current == generation else { return true }
        // 残しておくと、削除を戻すつもりの ⌘Z で、その前の別の変更が戻る
        forgetUndo()
        if shownBudget?.budget?.isInside(budget.path) == true { budgetSelection = .all }
        return true
    }

    /// メモと段階を先に変え、予算のフォルダは最後に変える
    ///
    /// - Parameter memo: 編集を始めたときのメモ
    private func change(
        _ plan: BudgetEdit.Plan, of budget: FolderPath, replacing memo: String?
    ) async -> Bool {
        guard !plan.isEmpty else { return true }
        guard let folder = urls[budget] else {
            problem = FolderWriteError.sourceMissing.message(for: .editBudget)
            return false
        }
        var steps: [FolderStep] = []
        var last: [FolderStep] = []
        if let new = plan.memo { steps.append(.writeMemo(in: folder, from: memo, to: new)) }
        for path in plan.removed {
            guard let stage = urls[path] else {
                problem = FolderWriteError.sourceMissing.message(for: .editBudget)
                return false
            }
            steps.append(.discard(stage))
        }
        for rename in plan.renames {
            guard let source = urls[rename.from], let name = rename.to.name else {
                problem = FolderWriteError.sourceMissing.message(for: .editBudget)
                return false
            }
            let step = FolderStep.rename(source, to: FolderWriter.renamed(source, to: name))
            if rename.from == budget { last.append(step) } else { steps.append(step) }
        }
        for path in plan.created {
            guard let parent = urls[path.parent], let name = path.name else {
                problem = FolderWriteError.destinationMissing.message(for: .editBudget)
                return false
            }
            steps.append(.create(FolderWriter.child(of: parent, named: name)))
        }
        return await run(
            FolderChange(
                operation: .editBudget, source: folder,
                destination: FolderWriter.renamed(folder, to: plan.budget.name ?? ""), from: budget,
                to: plan.budget, steps: steps + last, stepRenames: plan.renames))
    }

    /// 案件を、ある予算の、ある列の段階へ移す
    func move(_ item: FolderPath, to column: Board.Column.ID?, inBudget budget: FolderPath? = nil) async {
        await move([item], to: column, inBudget: budget)
    }

    /// 案件をまとめて移す。移せないものがあっても、ほかは移す
    ///
    /// - Parameters:
    ///   - column: `nil` なら、それぞれの今と同じ段階
    ///   - budget: `nil` なら、それぞれの今と同じ予算
    func move(_ items: [FolderPath], to column: Board.Column.ID?, inBudget budget: FolderPath? = nil) async {
        guard let ledger else { return }
        var changes: [FolderChange] = []
        var failures: [ChangeFailure] = []
        let stages = Dictionary(
            ledger.cards.map { ($0.id, $0.item.stage) }, uniquingKeysWith: { first, _ in first })
        for item in items {
            do throws(MoveProblem) {
                guard let column = column ?? stages[item].map(Board.Column.ID.init) else { throw .notFound }
                guard let move = try ledger.move(item, to: column, inBudget: budget) else { continue }
                guard let change = change(for: move) else { throw .notFound }
                changes.append(change)
            } catch {
                failures.append(ChangeFailure(item: item, reason: error.message))
            }
        }
        guard !changes.isEmpty || !failures.isEmpty else { return }
        // 移せたものを、移った先で選んだままにしない
        selection.remove(items)
        let total = changes.count + failures.count
        failures += await run(changes).failures
        report(failures, of: total)
        if items.count > 1, selection.isEmpty {
            selection.add(failures.compactMap(\.item))
            // 移している間に、ほかの予算へ切り替えていることがある
            selection.follow([], in: visibleCards(in: self.ledger))
        }
    }

    func apply(_ move: Move) async {
        // 今ある段階を選び直しただけで、何も戻さない取り消しを残さない
        guard move.result != move.item else { return }
        guard let change = change(for: move) else {
            problem = MoveProblem.notFound.message
            return
        }
        await run(change)
    }

    private func change(for move: Move) -> FolderChange? {
        guard let source = urls[move.item], let stage = urls[move.stage] else { return nil }
        // 画面の名前ではなく、ディスク上の名前をそのまま使う
        return FolderChange(
            operation: .move, source: source,
            destination: stage.appending(component: source.lastPathComponent, directoryHint: .isDirectory),
            from: move.item, to: move.result)
    }

    /// 管理の対象から外す・対象に戻す
    func setExcluded(_ isExcluded: Bool, _ item: FolderPath) async {
        guard let new = item.marked(asExcluded: isExcluded), let name = new.name else { return }
        let operation: FolderChange.Operation = isExcluded ? .exclude : .include
        guard let source = urls[item] else {
            problem = FolderWriteError.sourceMissing.message(for: operation)
            return
        }
        await run(
            FolderChange(
                operation: operation, source: source, destination: FolderWriter.renamed(source, to: name),
                from: item, to: new))
    }

    /// 段階を、残額から引くかどうかを変える
    ///
    /// - Returns: 変えられたか。変えられなければ `problem` に理由が残る
    @discardableResult
    func setDeducts(_ deducts: Bool, for rule: StageRule, in budget: Budget) async -> Bool {
        let renames = rule.renames(deducting: deducts)
        guard !renames.isEmpty else { return true }
        let steps = renames.compactMap { rename in
            urls[rename.from].map {
                FolderStep.rename($0, to: FolderWriter.renamed($0, to: rename.to.name ?? ""))
            }
        }
        guard let folder = urls[budget.path], steps.count == renames.count else {
            problem = FolderWriteError.sourceMissing.message(for: .setRule)
            return false
        }
        return await run(
            FolderChange(
                operation: .setRule, source: folder, destination: folder, from: budget.path, to: budget.path,
                steps: steps, stepRenames: renames))
    }

    /// 変更を行い、できたら取り消せるようにする。できなければ `problem` に理由を残す
    @discardableResult
    private func run(_ change: FolderChange) async -> Bool {
        let (done, failures) = await run([change])
        report(failures, of: 1)
        reportLeftBehind(in: done)
        return failures.isEmpty
    }

    /// 変更をまとめて行い、できた分を 1 回で取り消せるようにする
    func run(_ changes: [FolderChange]) async -> (done: [FolderChange], failures: [ChangeFailure]) {
        let current = generation
        let (done, failures) = await finish(changes)
        if !done.isEmpty, current == generation { registerUndo(of: done) }
        return (done, failures)
    }

    private func finish(_ changes: [FolderChange]) async -> (done: [FolderChange], failures: [ChangeFailure])
    {
        // 取り消しも含めて、フォルダの変更はすべてここを通る
        if let message = format.message {
            return ([], changes.map { _ in ChangeFailure(item: nil, reason: message) })
        }
        // 間にほかの変更が入らないよう、先に全部並べる
        let tasks = changes.map(enqueue)
        var done: [FolderChange] = []
        var failures: [ChangeFailure] = []
        for task in tasks {
            switch await task.value {
            case .success(let change): done.append(change)
            case .failure(let failure): failures.append(failure)
            }
        }
        return (done, failures)
    }

    /// できなかった理由を残す。すべてできていれば、前の理由を消す
    func report(_ failures: [ChangeFailure], of total: Int, kept: String = "変えられませんでした") {
        notice = nil
        guard total > 1, !failures.isEmpty else {
            problem = failures.first?.reason
            return
        }
        // 同じ理由のものは 1 行にまとめる
        var reasons: [String] = []
        for failure in failures where !reasons.contains(failure.reason) { reasons.append(failure.reason) }
        let lines = reasons.map { reason in
            let names = failures.filter { $0.reason == reason }.compactMap(\.item).map {
                "「\($0.name ?? "")」"
            }
            return names.isEmpty ? reason : names.joined() + ": " + reason
        }
        problem =
            (["\(total) 件のうち \(failures.count) 件は、\(kept)"] + lines).joined(separator: "\n")
    }

    /// 案件に入れても、元の場所に残った書類を知らせる。できなかった理由があれば、その後に続ける
    func reportLeftBehind(in changes: [FolderChange]) {
        let documents = changes.filter { [.create, .addDocument].contains($0.operation) }.flatMap(\.documents)
        guard let message = SourceDocument.leftBehindMessage(for: documents) else { return }
        problem = [problem, message].compactMap(\.self).joined(separator: "\n")
    }

    /// 変更は 1 つずつ、頼まれた順に行う
    ///
    /// - Returns: 実際に行った変更か、できなかった理由を返すもの
    private func enqueue(_ change: FolderChange) -> Task<Result<FolderChange, ChangeFailure>, Never> {
        changes += 1
        pendingChanges += 1
        let previous = lastChange
        let task = Task {
            _ = await previous?.value
            return await perform(change)
        }
        lastChange = Task { _ = await task.value }
        return task
    }

    private func perform(_ change: FolderChange) async -> Result<FolderChange, ChangeFailure> {
        let current = generation
        let moveFolder = moveFolder
        let trash = trash
        let result = await onOwnThread {
            var change = change
            switch change.operation {
            case .move, .rename, .renamePeriod, .exclude, .include:
                try moveFolder(change.source, change.destination)
            case .editBudget, .setRule:
                try FolderWriter.perform(change.steps, move: moveFolder, trash: trash)
            case .create:
                change.documents = try FolderWriter.create(
                    change.destination, memo: change.memo, documents: change.documents, trash: trash)
            case .uncreate where change.documents.isEmpty:
                try FolderWriter.removeEmpty(change.source, memo: change.memo)
            case .uncreate:
                try FolderWriter.discard(
                    change.source, memo: change.memo, documents: change.documents, trash: trash)
            case .createBudget:
                try FolderWriter.create(
                    change.destination, containing: change.contents, memo: change.memo)
                // 案内が無くても使えるので、置けなくても予算の作成は止めない
                if let root = change.guideRoot {
                    change.guides = change.guides.filter {
                        (try? FolderWriter.addGuide($0, to: root)) == true
                    }
                }
            case .discardBudget:
                try FolderWriter.discard(
                    change.source, containing: change.contents, memo: change.memo, trash: trash)
                if let root = change.guideRoot {
                    for guide in change.guides {
                        try? FolderWriter.discardGuide(guide, from: root, trash: trash)
                    }
                }
            case .deleteBudget:
                try FolderWriter.discardWithContents(change.source, trash: trash)
            case .addDocument:
                // 取り消せるように、実際に付けた名前と、元を片付けたかを覚える
                change.documents = try change.documents.map {
                    try FolderWriter.add($0, to: change.source, trash: trash)
                }
            case .discardDocument:
                for document in change.documents {
                    try FolderWriter.discard(document, from: change.source, trash: trash)
                }
            }
            return change
        }
        pendingChanges -= 1
        // 取得を待って長く止まることがあるので、読み直しの終わりは待たない
        defer { Task { await refresh() } }
        switch result {
        case .success(let change):
            if current == generation {
                unshownChanges.append(change)
                if change.operation == .create { createdCase = change.to }
                if change.operation == .discardDocument, let edit, edit.card.id == change.from {
                    updateEdit(edit.id) { edit in
                        for document in change.documents { edit.forgetReading(document.name) }
                    }
                }
            }
            return .success(change)
        case .failure(let error):
            if current == generation {
                recentFailures.remember(.init(change.operation.reportName, error))
            }
            let reason =
                (error as? FolderWriteError)?.message(for: change.operation) ?? error.localizedDescription
            // 書類についての理由には、書類の名前が入っている
            let isDocument = [.addDocument, .discardDocument].contains(change.operation)
            return .failure(ChangeFailure(item: isDocument ? nil : change.from, reason: reason))
        }
    }

    @discardableResult
    private func registerUndo(of changes: [FolderChange]) -> UndoTarget {
        let target = UndoTarget(changes)
        undoTargets.append(target)
        undoManager?.registerUndo(withTarget: target) { [weak self] target in
            MainActor.assumeIsolated { self?.undo(target.changes) }
        }
        undoManager?.setActionName(changes.first?.operation.undoName ?? "")
        return target
    }

    private func forgetUndo() {
        for target in undoTargets { undoManager?.removeAllActions(withTarget: target) }
        undoTargets = []
        // 予算の並べ替え
        undoManager?.removeAllActions(withTarget: self)
    }

    /// 取り消しとやり直しの両方で呼ばれる
    private func undo(_ changes: [FolderChange]) {
        let reversed = changes.reversed().map(\.reversed)
        // 逆向きの記録は、呼ばれているうちに登録しないと「やり直す」にならない
        let target = registerUndo(of: reversed)
        Task {
            let (done, failures) = await finish(reversed)
            report(failures, of: reversed.count)
            reportLeftBehind(in: done)
            target.changes = done
            if done.isEmpty { undoManager?.removeAllActions(withTarget: target) }
        }
    }
}
