import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Observation

/// 管理するフォルダ 1 つ分の、読み取った結果と操作。別のフォルダを選び直したら、`OpenedRoot` が作り直す
@MainActor @Observable
final class LedgerStore {
    typealias Scan = @Sendable (_ root: URL, _ fetching: Bool) throws -> FolderScan
    typealias MoveFolder = @Sendable (_ source: URL, _ destination: URL) throws -> Void
    typealias ReadMemo = @Sendable (_ folder: URL) throws -> MemoFile
    typealias ListFiles = @Sendable (_ folder: URL) throws -> [CaseFile]
    typealias SearchMemo = @Sendable (_ folder: URL, _ fetching: Bool) throws -> MemoFile
    typealias ReadPDF = @Sendable (_ file: URL) throws -> Data
    typealias Trash = @Sendable (_ folder: URL) throws -> Void
    typealias Watch = @Sendable (_ root: URL) -> AsyncStream<Void>

    /// まだ選んでいなければ `nil`
    let root: URL?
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
    /// 新しい取引に入れるメモ
    private(set) var template = MemoTemplate.loading
    /// 詳細を開いている取引と、保存していない入力。移動や改名をしても追い続ける
    private(set) var edit: CaseEdit? {
        didSet {
            let new = edit.map(OpenedCase.init)
            if new != openedCase { openedCase = new }
        }
    }
    /// `edit` のうち、1 文字打つたびには変わらないもの。
    /// 詳細の外の画面が `edit` を読むと、打つたびにカンバンや残額まで作り直すので、こちらを読む
    private(set) var openedCase: OpenedCase?
    /// 保存していない入力があるので、まだ応じていない選択
    private(set) var heldSelection: HeldSelection?
    /// まとめて動かすために選んだ取引
    var selection = CaseSelection()
    /// カンバンに出す取引の条件。隠れた取引に気付かないまま使い始めないよう、次に開くときまでは残さない
    var labelFilter = LabelFilter() {
        // 見えなくなるものを、選んだままにしない
        didSet { selection.follow([], in: visibleCards(in: ledger)) }
    }
    /// 設定のウィンドウの、見ている所と保存していない入力
    var settings = SettingsState()
    /// 検索欄の文字と、探すために集めたもの。変えるのは `LedgerStore+Search.swift` から
    var search = CaseSearch()
    /// 印刷する PDF を集めている途中なら、その取引。変えるのは `CasePrinting.swift` から
    var gathering: PDFGathering?
    /// 左で選んだ範囲。改名をしても追い続ける
    private var shownBudget: BudgetSelection? = .all
    /// 選んでいるルートの、見た目の好み
    let preferences: RootPreferences
    /// 作成・移動・改名を取り消すための記録先。ウィンドウが持つものを使う
    var undoManager: UndoManager? {
        get { undoHistory.manager }
        set { undoHistory.manager = newValue }
    }

    @ObservationIgnored private var identifiers: [FolderPath: UInt64] = [:]
    @ObservationIgnored private var formerCases = FormerCases()
    @ObservationIgnored private var isReadingLocal = false
    /// 手元の分を読んでいる間に、フォルダが変わったと知らされたか
    @ObservationIgnored private var changedWhileReading = false
    /// 取得を待っている間に、手元の分を読み直した回数
    @ObservationIgnored private var localReads = 0
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let queue: FolderChangeQueue
    @ObservationIgnored private let undoHistory = UndoHistory()
    /// 変更した後、まだ画面に出していないもの
    @ObservationIgnored private var unshownChanges: [FolderChange] = []
    /// 作ったばかりで、読み直したら詳細を開く取引
    @ObservationIgnored private var createdCase: FolderPath?
    /// メモを読んでいる途中の取引。取得を待っている間に、同じものを重ねて読まない
    @ObservationIgnored private var memoReads: Set<URL> = []
    /// 開いている取引の中の書類。別の取引のものを出さないよう、どの編集で読んだかと一緒に持つ
    private var listedFiles: ListedFiles?
    /// 書類の一覧を読んでいる途中の取引と、その間にもう一度頼まれたか
    @ObservationIgnored private var fileReads: [URL: Bool] = [:]
    /// メモの保存を始めたか終えた回数。保存より前に始めた読み取りの結果を捨てるために使う
    @ObservationIgnored private var memoChanges = 0
    @ObservationIgnored private let scan: Scan
    @ObservationIgnored private let moveFolder: MoveFolder
    @ObservationIgnored private let readMemoFile: ReadMemo
    @ObservationIgnored private let listFiles: ListFiles
    @ObservationIgnored let searchMemo: SearchMemo
    @ObservationIgnored let readPDF: ReadPDF
    @ObservationIgnored private let trash: Trash
    @ObservationIgnored let extract: DocumentImport.Extract
    @ObservationIgnored let suggest: DocumentImport.Suggest
    /// 開いている取引の書類から値を読むもの。使うのは `CaseDocuments.swift` だけ
    @ObservationIgnored var valueReader: (edit: CaseEdit.ID, reader: DocumentValueReader<String>)?
    @ObservationIgnored private let watch: Watch

    init(
        root: URL?, defaults: UserDefaults, queue: FolderChangeQueue = FolderChangeQueue(),
        scan: @escaping Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping MoveFolder = { try FolderWriter.move($0, to: $1) },
        readMemo: @escaping ReadMemo = { try FolderScanner.memo(in: $0) },
        listFiles: @escaping ListFiles = { try FolderScanner.files(in: $0) },
        searchMemo: @escaping SearchMemo = { try FolderScanner.memo(in: $0, fetching: $1) },
        readPDF: @escaping ReadPDF = { try SourceDocument.read($0, keepsOriginal: true).data },
        trash: @escaping Trash = { try FolderWriter.moveToTrash($0) },
        extract: @escaping DocumentImport.Extract = DocumentImport.extractText,
        suggest: @escaping DocumentImport.Suggest = DocumentImport.suggestTitle,
        watch: @escaping Watch = { FolderWatcher.changes(in: $0) }
    ) {
        self.root = root
        preferences = RootPreferences(root: root, defaults: defaults)
        self.defaults = defaults
        self.queue = queue
        self.scan = scan
        self.moveFolder = moveFolder
        readMemoFile = readMemo
        self.listFiles = listFiles
        self.searchMemo = searchMemo
        self.readPDF = readPDF
        self.trash = trash
        self.extract = extract
        self.suggest = suggest
        self.watch = watch
    }

    /// 別のフォルダを開いた後の ⌘Z で、このフォルダを変えないようにする。終わっていない変更の分も、後から足さない
    func forgetUndo() {
        undoHistory.removeAll()
        undoHistory.manager = nil
    }

    /// 取引に入れた書類の元を残すか。読み始めるときの設定に従い、途中では変えない
    var keepsOriginals: Bool { defaults.bool(forKey: AppSetting.keepsOriginals) }

    /// フォルダの変更が、まだ終わっていないか
    var isChangingFolders: Bool { queue.pending > 0 }

    /// 頼んだフォルダの変更が、すべて終わるまで待つ
    func finishFolderChanges() async { await queue.finishFolderChanges() }

    /// まとまりの中の予算を、渡した順に並べる。空なら名前の順に戻す
    func arrange(_ budgets: [FolderPath], in period: FolderPath) {
        var order = preferences.budgetOrder
        order.arrange(budgets, in: period)
        // 動かさずに離しただけなら、名前の順のままにする
        guard budgets != self.budgets(in: period), order != preferences.budgetOrder else { return }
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
        let old = preferences.budgetOrder
        preferences.setOrder(order)
        ledger?.arrange(by: order)
        undoHistory.add(named: "予算の並べ替え") { [weak self] in self?.change(old) }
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
            if let budget = newValue?.budget { preferences.setCollapsed(false, period: budget.parent) }
        }
    }

    /// 左で選んだ予算。「すべての予算」か、フォルダが改名されて見つからなければ `nil`
    var selectedBudget: Budget? {
        guard let path = shownBudget?.budget else { return nil }
        return ledger?.budgets.first { $0.path == path }
    }

    /// 詳細に出す取引。カンバンに出ている予算のものだけにする。検索中は、どの予算のものでも出す。
    /// 保存していない入力があれば、ほかを見ていても、見つからなくなっても出し続ける
    var shownEdit: CaseEdit? { isShowingEdit ? edit : nil }

    /// `shownEdit` があるか
    var isShowingEdit: Bool {
        guard let openedCase else { return false }
        let isInScope = isSearching || selectedBudget?.path == openedCase.card.budgetPath
        return openedCase.hasUnsavedInput || isInScope && !openedCase.isMissing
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
        guard let root, !isReadingLocal, queue.pending == 0 else { return }
        let changesBefore = queue.requested
        isReadingLocal = true
        let local = await run(root, fetching: false)
        isReadingLocal = false
        if changedWhileReading {
            changedWhileReading = false
            Task { await refresh() }
        }
        // 読んでいる間に変更した。古い結果を見せると、動かしたカードが元の列へ戻って見える
        guard changesBefore == queue.requested else { return await refresh() }
        localReads += 1

        if case .success(let found) = local {
            var hasUnread = found.ledger.format == .unread
            if follow(found.ledger.format) {
                let ledger = withKnownFormat(found.ledger)
                hasUnread =
                    hasUnread || !ledger.unread.isEmpty || ledger.budgetMemos.values.contains(.unread)
                    || ledger.rootMemo == .unread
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
        isFetching = false
        switch fetched {
        case .success(let found):
            if localReads == startedAt, changesBefore == queue.requested {
                guard follow(found.ledger.format) else { return }
                show(withKnownFormat(found.ledger), of: found)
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

    /// `follow` で決めた番号に替える
    private func withKnownFormat(_ found: Ledger) -> Ledger {
        var ledger = found
        ledger.format = format
        return ledger
    }

    private func show(_ ledger: Ledger, of scan: FolderScan) {
        failure = nil
        lastRead = .now
        followEdit(in: ledger, identifiers: scan.identifiers)
        let renames = unshownChanges.flatMap(\.renames)
        var ledger = ledger
        ledger.keepMemos(from: self.ledger, renames: renames)
        formerCases.review(&ledger, identifiers: scan.identifiers)
        // 作ったものが隠れたままだと、作れなかったように見える
        if let created = ledger.cards.first(where: { $0.id == createdCase }) {
            endSearch()
            if !labelFilter.matches(created.item.name) { labelFilter = LabelFilter() }
        }
        search.index?.follow(ledger, renames: renames)
        if let budget = shownBudget?.budget { shownBudget = .budget(budget.relocated(by: renames)) }
        selection.follow(renames, in: visibleCards(in: ledger))
        preferences.relocate(by: renames)
        ledger.arrange(by: preferences.budgetOrder)
        unshownChanges = []
        identifiers = scan.identifiers
        if self.ledger != ledger {
            self.ledger = ledger
            settings.follow(ledger, renames: renames)
        }
        if urls != scan.urls { urls = scan.urls }
        // 別の取引に入力の途中なら、そのまま続けてもらう
        if let createdCase, edit?.hasUnsavedInput != true { open(createdCase) }
        createdCase = nil
    }

    /// カンバンに出ている取引。選んでおけるのはこれだけなので、選んだ取引は必ず 1 つの予算のものになる
    private func visibleCards(in ledger: Ledger?) -> [LocatedCase] {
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

/// ある編集で読んだ、取引の中の書類
private struct ListedFiles {
    let edit: CaseEdit.ID
    let files: Result<[CaseFile], any Error>
}

/// 新しい取引に入れるメモの、読み取りの状態
enum MemoTemplate: Equatable {
    case loading
    /// 置いていない
    case none
    case ready(Data)
    /// 読めないので、使わずに作る
    case failed
}

extension LedgerStore {
    /// 開いている取引の中の書類。まだ読めていなければ `nil`
    var files: Result<[CaseFile], any Error>? {
        guard let listedFiles, listedFiles.edit == edit?.id else { return nil }
        return listedFiles.files
    }

    /// 開いている取引の中の書類を読む。
    ///
    /// 取得を待って止まることがあるので、同じ取引を重ねて読まない。読んでいる間に頼まれたら、終わってからもう一度読む
    func readFiles() async {
        guard let edit, let folder = urls[edit.card.id] else { return }
        guard fileReads[folder] == nil else {
            fileReads[folder] = true
            return
        }
        fileReads[folder] = false
        let list = listFiles
        let found = await onOwnThread { try list(folder) }
        let isStale = fileReads.removeValue(forKey: folder) == true
        // 待っている間に、別の取引を開いたか、改名した
        guard let now = self.edit, urls[now.card.id] == folder else { return }
        listedFiles = ListedFiles(edit: now.id, files: found)
        if isStale { await readFiles() }
    }

    /// 開いている取引のメモを読む。保存していない文は消さない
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
        // 待っている間に、別の取引を開いたか、改名した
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
        let task: Task<Result<Void, any Error>, Never>
        do {
            // 移動や改名の途中で保存しないよう、同じ順番待ちに並ぶ
            task = try queue.add(in: format, changesFolders: false) {
                try FolderWriter.saveMemo(text, in: folder, replacing: memo.base)
            } finish: {
                $0
            }
        } catch {
            problem = error.message
            return
        }
        updateEdit(edit.id) { $0.memo.edit?.isSaving = true }
        memoChanges += 1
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
            recentFailures.remember(.init("メモの保存", error))
        }
        // 新しくできたメモを、中の書類にも出す
        Task { await refresh() }
    }

    /// 新しい取引に入れるひな形を読む
    func readTemplate() async {
        guard let root else { return }
        template = .loading
        let result = await onOwnThread { try FolderScanner.memoTemplate(in: root) }
        template =
            switch result {
            case .success(let data?): .ready(data)
            case .success(nil): .none
            case .failure: .failed
            }
    }
}

/// 詳細を開いている取引と、入力の状態。打っている内容は含まない
struct OpenedCase: Hashable {
    let card: LocatedCase
    let hasUnsavedInput: Bool
    let isMissing: Bool

    init(_ edit: CaseEdit) {
        card = edit.card
        hasUnsavedInput = edit.hasUnsavedInput
        isMissing = edit.isMissing
    }
}

/// 保存していない入力を捨ててよいと決まったら、次に開く取引
struct HeldSelection: Hashable {
    /// `nil` なら詳細を閉じる
    let item: FolderPath?
}

extension LedgerStore {
    /// 詳細を開いている取引。保存していない入力があれば、変える前に確かめる
    var selectedCase: FolderPath? {
        get { openedCase?.card.id }
        set {
            guard newValue != selectedCase else { return }
            if edit?.losesInputOnClose == true {
                heldSelection = HeldSelection(item: newValue)
            } else {
                open(newValue)
            }
        }
    }

    /// 詳細の欄が開け閉めされたことに応じる。閉じられたら取引を閉じるが、保存していない入力があれば先に確かめる。
    /// - Returns: 欄を開いておくべきか。取引が無ければ、開こうとしても開かない
    func settleDetail(isOpen: Bool) -> Bool {
        // ほかの予算を見ていて出していないだけの取引は、閉じない
        if !isOpen, isShowingEdit { selectedCase = nil }
        return isShowingEdit
    }

    /// 取引のある予算へ移り、詳細を開く
    func show(_ card: LocatedCase) {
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

    /// 開いている取引と設定の入力を失う操作の前に呼ぶ。保存していない入力があるときだけ `confirm` で確かめる
    func mayDiscardInput(_ confirm: (_ name: String) -> Bool) -> Bool {
        if let edit, edit.hasUnsavedInput, !confirm(edit.card.folderName) { return false }
        if let name = settings.unsavedName, !confirm(name) { return false }
        return true
    }

    func discardInput() {
        guard let edit else { return }
        updateEdit(edit.id) { $0.discardAll() }
    }

    /// - Parameter id: 入力を受けた画面が開いている編集。もう別の取引を開いていれば、何もしない
    func updateEdit(_ id: CaseEdit.ID, _ change: (inout CaseEdit) -> Void) {
        guard edit?.id == id else { return }
        change(&edit!)
    }

    /// 入力した内容で、取引のフォルダ名を変える
    func save() async {
        guard let edit, let name = edit.nameToSave else { return }
        await rename(edit, to: name)
    }

    /// 種別を選ぶ。選ぶだけで決まる欄なので、「保存」を待たずに名前を変える
    ///
    /// - Returns: 名前を変えているところ。すぐに保存できず、入力に残しただけなら `nil`
    @discardableResult
    func chooseKind(_ kind: String?, in kinds: ExpenseKinds, for id: CaseEdit.ID) -> Task<Void, Never>? {
        saveChoice(for: id) { $0.chooseKind(kind, in: kinds) }
    }

    /// カレンダーで日付を選ぶ。種別と同じく、「保存」を待たずに名前を変える
    @discardableResult
    func chooseDay(_ day: CalendarDate?, for id: CaseEdit.ID) -> Task<Void, Never>? {
        saveChoice(for: id) { $0.chooseDay(day) }
    }

    private func saveChoice(
        for id: CaseEdit.ID, _ choose: (inout CaseEdit) -> String?
    ) -> Task<Void, Never>? {
        var name: String?
        updateEdit(id) { name = choose(&$0) }
        guard let edit, let name else { return nil }
        return Task { await rename(edit, to: name) }
    }

    /// 内容は変えずに、名前の書き方だけを標準の形に直す
    func tidy() async {
        guard let edit, let name = edit.tidiedName else { return }
        await rename(edit, to: name)
    }

    private func rename(_ edit: CaseEdit, to name: String) async {
        let path = edit.card.id
        guard let source = place(path) else {
            problem = FolderWriteError.sourceMissing.message(for: .rename)
            updateEdit(edit.id) { $0.failSaving() }
            return
        }
        updateEdit(edit.id) { $0.startSaving() }
        let isDone = await run(
            .rename(.init(source: source, destination: source.renamed(to: name))))
        // うまくいったときは、読み直した結果が届くまで待つ
        if !isDone { updateEdit(edit.id) { $0.failSaving() } }
    }
}

/// できなかった変更と、その理由
struct ChangeFailure: Error {
    /// 理由だけで何のことか分かるなら `nil`
    let item: FolderPath?
    let reason: String
}

extension LedgerStore {
    /// 取引のフォルダを作り、詳細を開く
    ///
    /// - Parameter documents: 入れる書類
    /// - Returns: 作れても知らせること。元の場所に残った書類と、書けなかった請求書番号
    @discardableResult
    func create(_ new: NewCase, documents: [SourceDocument] = []) async throws(ChangeRefusal) -> [String] {
        let ledger = try readLedger()
        let path: FolderPath
        do { path = try new.destination(in: ledger) } catch {
            throw ChangeRefusal(message: error.message)
        }
        guard let stage = place(path.parent), let name = path.name else {
            throw refusal(.destinationMissing, .create)
        }
        let found: Data? = if case .ready(let data) = template { data } else { nil }
        let memo = new.memo(from: found)
        let done = try await runOrRefuse(
            .create(.init(folder: stage.child(name), memo: memo.data, documents: documents)))
        return [
            SourceDocument.leftBehindMessage(for: done.addedDocuments),
            memo.isMissingNumber
                ? "「\(Memo.templateFileName)」が UTF-8 のテキストではないので、請求書番号をメモに書いていません" : nil,
        ].compactMap(\.self)
    }

    /// 取引の中身をすべて別の取引へ移し、まとめた先の詳細を開く。元の取引はゴミ箱へ移す
    ///
    /// - Returns: できても知らせること
    func merge(_ source: FolderPath, into target: FolderPath) async throws(ChangeRefusal) -> [String] {
        // 詳細で打っている途中の内容は、まだフォルダに無い
        if let edit, edit.hasUnsavedInput, [source, target].contains(edit.card.id) {
            throw ChangeRefusal(
                message: "「\(edit.card.folderName)」に保存していない入力があるので、まとめませんでした。閉じて、保存するか元に戻してください")
        }
        guard let from = place(source), let to = place(target) else {
            throw refusal(.sourceMissing, .merge)
        }
        let done = try await runOrRefuse(.merge(.init(source: from, target: to)))
        // ほかの取引に入力の途中なら、その詳細を開いたままにする
        if edit?.hasUnsavedInput != true { selectedCase = target }
        if shownEdit?.card.id != target { notice = "「\(target.name ?? "")」にまとめました" }
        guard case .merge(let union) = done, let memo = union.merged?.separateMemo else { return [] }
        return [
            "「\(Memo.fileName)」が UTF-8 のテキストではないので、1 つにせず、まとめた取引のメモを「\(memo)」として入れました"
        ]
    }

    /// 重ねて落とした取引をまとめる。シートが無いので、できなかった理由は帯に出す
    func merge(_ overlap: CaseOverlap) async {
        clearNotices()
        do { tell(try await merge(overlap.source.id, into: overlap.target.id)) } catch {
            problem = error.message
        }
    }

    /// 予算のフォルダを、段階ごと作る。まとまりのフォルダが無ければ、それも作る
    ///
    /// - Returns: 作った予算の位置
    @discardableResult
    func create(_ new: NewBudget) async throws(ChangeRefusal) -> FolderPath {
        let ledger = try readLedger()
        guard let root else { throw refusal(.destinationMissing, .createBudget) }
        let plan: NewBudget.Plan
        do { plan = try self.plan(for: new, in: ledger) } catch {
            throw ChangeRefusal(message: error.message)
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
        _ = try await runOrRefuse(
            .createBudget(
                .init(
                    folder: Place(url: folder, path: path), contents: contents, memo: memo, root: root,
                    // 番号を付ける前からあるフォルダには、番号を書き足さない
                    guides: ledger.budgets.isEmpty ? [.people, .agents] : [.agents])))
        return plan.budget
    }

    /// 読めている内容。入力している間に知らない形式に変わっていれば、無くなっている
    private func readLedger() throws(ChangeRefusal) -> Ledger {
        guard let ledger else {
            throw ChangeRefusal(message: format.message ?? LedgerFormat.unread.message ?? "")
        }
        return ledger
    }

    private func refusal(_ error: FolderWriteError, _ operation: FolderChange.Operation) -> ChangeRefusal {
        ChangeRefusal(message: error.message(for: operation))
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

    /// 予算の名前・金額・段階と、期間と日付を変える。変えるところが無ければ、何もしない
    func save(_ edit: BudgetEdit) async throws(ChangeRefusal) {
        let ledger = try readLedger()
        let plan: BudgetEdit.Plan
        do { plan = try self.plan(for: edit, in: ledger) } catch {
            throw ChangeRefusal(message: error.message)
        }
        try await change(plan, of: edit.original.path, replacing: edit.schedule?.base)
    }

    /// 予算の色を、予算のメモに書く。変わらなければ、何もしない
    func save(_ edit: BudgetColorEdit) async throws(ChangeRefusal) {
        let ledger = try readLedger()
        let color: BudgetColor?
        do { color = try edit.input.color() } catch { throw ChangeRefusal(message: error.message) }
        // シートを開いた後にほかで書き足されたものを失わないよう、今のメモの色だけを変える
        let old = try Self.writableText(ledger.budgetMemos[edit.budget], toChange: "色")
        guard let new = BudgetColor.newMemo(color, in: old) else { return }
        guard let folder = urls[edit.budget] else { throw refusal(.sourceMissing, .editBudget) }
        _ = try await runOrRefuse(
            .editBudget(
                .init(
                    budget: edit.budget, result: edit.budget,
                    steps: [.writeMemo(in: folder, from: old, to: new)], renames: [])))
    }

    /// 支出の種別の一覧と色を、ルートと予算のメモに書く。変えていなければ、何もしない
    ///
    /// - Returns: 書いたか
    @discardableResult
    func save(_ edit: KindEdit) async throws(ChangeRefusal) -> Bool {
        let ledger = try readLedger()
        let what = "支出の種別"
        let budget: FolderPath? = if case .budget(let path) = edit.target { path } else { nil }
        let old = (
            root: try Self.writableText(ledger.rootMemo, toChange: what),
            budget: try Self.writableText(budget.flatMap { ledger.budgetMemos[$0] }, toChange: what)
        )
        guard !edit.isOutdated(in: ledger) else {
            throw ChangeRefusal(message: "支出の種別がほかで変えられたので、変えませんでした。「元に戻す」を押して、やり直してください")
        }
        let new: (root: String?, budget: String?)
        do { new = try edit.newMemos(root: old.root, budget: old.budget) } catch {
            throw ChangeRefusal(message: error.message)
        }
        var steps: [FolderStep] = []
        for (path, old, new) in [(FolderPath(), old.root, new.root), (budget, old.budget, new.budget)] {
            guard let path, let new else { continue }
            guard let folder = urls[path] else { throw refusal(.sourceMissing, .editKinds) }
            steps.append(.writeMemo(in: folder, from: old, to: new))
        }
        guard !steps.isEmpty else { return false }
        _ = try await runOrRefuse(.editKinds(steps))
        return true
    }

    /// これから作る予算の段階を、ルートのメモに書く。すでにある予算は変えない。変わらなければ、何もしない
    ///
    /// - Returns: 書いたか
    @discardableResult
    func save(_ edit: StartingStagesEdit) async throws(ChangeRefusal) -> Bool {
        let ledger = try readLedger()
        let old = try Self.writableText(ledger.rootMemo, toChange: "新しい予算の段階")
        guard !edit.isOutdated(in: ledger) else {
            throw ChangeRefusal(message: BudgetProblem.changedElsewhere.message)
        }
        let new: String?
        do { new = try edit.newMemo(in: old) } catch { throw ChangeRefusal(message: error.message) }
        guard let new else { return false }
        guard let root = urls[FolderPath()] else { throw refusal(.sourceMissing, .editStartingStages) }
        _ = try await runOrRefuse(.editStartingStages([.writeMemo(in: root, from: old, to: new)]))
        return true
    }

    /// 書き足せる、今のメモ。ファイルが無ければ `nil`
    private static func writableText(
        _ memo: BudgetMemo?, toChange what: String
    ) throws(ChangeRefusal) -> String? {
        switch memo {
        case nil: return nil
        case .text(let text): return text
        case .unread:
            throw ChangeRefusal(message: "「\(Memo.fileName)」をまだ読めていないので、\(what)を変えられません")
        case .unsupported:
            throw ChangeRefusal(message: "「\(Memo.fileName)」が UTF-8 のテキストではないので、\(what)を変えられません")
        }
    }

    /// まとまりの名前を変える。変えるところが無ければ、何もしない
    func save(_ period: PeriodRename) async throws(ChangeRefusal) {
        let ledger = try readLedger()
        let rename: FolderRename?
        do { rename = try plan(for: period, in: ledger) } catch {
            throw ChangeRefusal(message: error.message)
        }
        guard let rename else { return }
        guard let folder = place(rename.from) else { throw refusal(.sourceMissing, .renamePeriod) }
        _ = try await runOrRefuse(
            .renamePeriod(.init(source: folder, destination: folder.renamed(to: rename.to.name ?? ""))))
    }

    /// 予算のフォルダを、中の取引や書類ごとゴミ箱へ移す。取り消せないので、人に確かめてから呼ぶ
    ///
    /// - Returns: 移せたか。移せなければ `problem` に理由が残る
    @discardableResult
    func delete(_ budget: Budget) async -> Bool {
        // ルート自身が予算なら、移すと管理するフォルダを見失う
        guard !budget.path.components.isEmpty, let folder = place(budget.path) else {
            problem = FolderWriteError.sourceMissing.message(for: .deleteBudget)
            return false
        }
        let (_, failures) = await finish([.deleteBudget(folder)])
        report(failures, of: 1)
        guard failures.isEmpty else { return false }
        // 残しておくと、削除を戻すつもりの ⌘Z で、その前の別の変更が戻る
        undoHistory.removeAll()
        if shownBudget?.budget?.isInside(budget.path) == true { budgetSelection = .all }
        return true
    }

    /// 取引のフォルダを、中の書類やメモごとゴミ箱へ移す。取り消せないので、人に確かめてから呼ぶ
    ///
    /// - Returns: 移せたか。移せなければ `problem` に理由が残る
    @discardableResult
    func delete(_ card: LocatedCase) async -> Bool {
        guard let folder = place(card.id) else {
            problem = FolderWriteError.sourceMissing.message(for: .deleteCase)
            return false
        }
        let (_, failures) = await finish([.deleteCase(folder)])
        report(failures, of: 1)
        guard failures.isEmpty else { return false }
        // 予算の削除と同じ理由で、その前の変更も戻せなくする
        undoHistory.removeAll()
        // 入力が残っていると、無くなった取引の詳細が開いたままになる
        if edit?.card.id == card.id { edit = nil }
        return true
    }

    /// メモと段階を先に変え、予算のフォルダは最後に変える
    ///
    /// - Parameter memo: 編集を始めたときのメモ
    private func change(
        _ plan: BudgetEdit.Plan, of budget: FolderPath, replacing memo: String?
    ) async throws(ChangeRefusal) {
        guard !plan.isEmpty else { return }
        guard let folder = urls[budget] else { throw refusal(.sourceMissing, .editBudget) }
        var steps: [FolderStep] = []
        var last: [FolderStep] = []
        if let new = plan.memo { steps.append(.writeMemo(in: folder, from: memo, to: new)) }
        for path in plan.removed {
            guard let stage = urls[path] else { throw refusal(.sourceMissing, .editBudget) }
            steps.append(.discard(stage))
        }
        for rename in plan.renames {
            guard let source = urls[rename.from], let name = rename.to.name else {
                throw refusal(.sourceMissing, .editBudget)
            }
            let step = FolderStep.rename(source, to: FolderWriter.renamed(source, to: name))
            if rename.from == budget { last.append(step) } else { steps.append(step) }
        }
        for path in plan.created {
            guard let parent = urls[path.parent], let name = path.name else {
                throw refusal(.destinationMissing, .editBudget)
            }
            steps.append(.create(FolderWriter.child(of: parent, named: name)))
        }
        _ = try await runOrRefuse(
            .editBudget(
                .init(budget: budget, result: plan.budget, steps: steps + last, renames: plan.renames)))
    }

    /// 今あるフォルダの場所。見つからなければ `nil`
    func place(_ path: FolderPath) -> Place? { urls[path].map { Place(url: $0, path: path) } }

    /// 取引を、ある予算の、ある列の段階へ移す
    func move(_ item: FolderPath, to column: StageName?, inBudget budget: FolderPath? = nil) async {
        await move([item], to: column, inBudget: budget)
    }

    /// 取引をまとめて移す。移せないものがあっても、ほかは移す
    ///
    /// - Parameters:
    ///   - column: `nil` なら、それぞれの今と同じ段階
    ///   - budget: `nil` なら、それぞれの今と同じ予算
    func move(_ items: [FolderPath], to column: StageName?, inBudget budget: FolderPath? = nil) async {
        guard let ledger else { return }
        var changes: [FolderChange] = []
        var failures: [ChangeFailure] = []
        let stages = Dictionary(
            ledger.cards.map { ($0.id, $0.item.stage) }, uniquingKeysWith: { first, _ in first })
        for item in items {
            do throws(MoveProblem) {
                guard let column = column ?? stages[item].map(StageName.init) else { throw .notFound }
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
        guard let source = place(move.item), let stage = urls[move.stage] else { return nil }
        // 画面の名前ではなく、ディスク上の名前をそのまま使う
        let url = stage.appending(component: source.url.lastPathComponent, directoryHint: .isDirectory)
        return .move(.init(source: source, destination: Place(url: url, path: move.result)))
    }

    /// 管理の対象から外す・対象に戻す
    func setExcluded(_ isExcluded: Bool, _ item: FolderPath) async {
        guard let name = item.marked(asExcluded: isExcluded)?.name else { return }
        guard let source = place(item) else {
            problem = FolderWriteError.sourceMissing.message(for: isExcluded ? .exclude : .include)
            return
        }
        let relocation = FolderChange.Relocation(source: source, destination: source.renamed(to: name))
        await run(isExcluded ? .exclude(relocation) : .include(relocation))
    }

    /// 変更を行い、できたら取り消せるようにする。できなければ `problem` に理由を残す
    @discardableResult
    private func run(_ change: FolderChange) async -> Bool {
        let (done, failures) = await run([change])
        report(failures, of: 1)
        reportLeftBehind(in: done)
        return failures.isEmpty
    }

    /// 変更を行い、できたら取り消せるようにする。シートから使うので、結果は帯に出さずに返す
    ///
    /// - Returns: 実際に行った変更
    private func runOrRefuse(_ change: FolderChange) async throws(ChangeRefusal) -> FolderChange {
        let (done, failures) = await run([change])
        if let failure = failures.first { throw ChangeRefusal(message: failure.reason) }
        return done.first ?? change
    }

    /// 変更をまとめて行い、できた分を 1 回で取り消せるようにする
    func run(_ changes: [FolderChange]) async -> (done: [FolderChange], failures: [ChangeFailure]) {
        let (done, failures) = await finish(changes)
        if !done.isEmpty { registerUndo(of: done) }
        return (done, failures)
    }

    private func finish(_ changes: [FolderChange]) async -> (done: [FolderChange], failures: [ChangeFailure])
    {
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

    /// 取引に入れても、元の場所に残った書類を知らせる。できなかった理由があれば、その後に続ける
    func reportLeftBehind(in changes: [FolderChange]) {
        tell([SourceDocument.leftBehindMessage(for: changes.flatMap(\.addedDocuments))].compactMap(\.self))
    }

    /// 帯に、すでにある知らせの後に続けて出す
    func tell(_ messages: [String]) {
        guard !messages.isEmpty else { return }
        problem = ([problem].compactMap(\.self) + messages).joined(separator: "\n")
    }

    /// 次の操作を始めるので、前の操作の知らせを帯から消す
    func clearNotices() {
        problem = nil
        notice = nil
    }

    /// - Returns: 実際に行った変更か、できなかった理由を返すもの
    private func enqueue(_ change: FolderChange) -> Task<Result<FolderChange, ChangeFailure>, Never> {
        let moveFolder = moveFolder
        let trash = trash
        do {
            return try queue.add(in: format) {
                try change.perform(move: moveFolder, trash: trash)
            } finish: { [self] result in
                // 取得を待って長く止まることがあるので、読み直しの終わりは待たない
                defer { Task { await refresh() } }
                return follow(result, of: change)
            }
        } catch {
            return Task { .failure(ChangeFailure(item: nil, reason: error.message)) }
        }
    }

    /// 行った変更を、次の読み直しで画面に出すまで覚える
    private func follow(
        _ result: Result<FolderChange, any Error>, of change: FolderChange
    ) -> Result<FolderChange, ChangeFailure> {
        switch result {
        case .success(let change):
            unshownChanges.append(change)
            if case .create(let creation) = change { createdCase = creation.folder.path }
            if case .discardDocument(let addition) = change, let edit,
                edit.card.id == addition.item.path
            {
                updateEdit(edit.id) { $0.forgetReading(addition.document.name) }
            }
            return .success(change)
        case .failure(let error):
            recentFailures.remember(.init(change.operation.reportName, error))
            let reason =
                (error as? FolderWriteError)?.message(for: change.operation) ?? error.localizedDescription
            return .failure(ChangeFailure(item: change.subject, reason: reason))
        }
    }

    @discardableResult
    private func registerUndo(of changes: [FolderChange]) -> UndoHistory.Entry {
        undoHistory.add(named: changes.first?.operation.undoName ?? "", undoing(changes))
    }

    private func undoing(_ changes: [FolderChange]) -> @MainActor () -> Void {
        { [weak self] in self?.undo(changes) }
    }

    /// 取り消しとやり直しの両方で呼ばれる
    private func undo(_ changes: [FolderChange]) {
        let reversed = changes.reversed().compactMap(\.reversed)
        // 逆向きの記録は、呼ばれているうちに登録しないと「やり直す」にならない
        let entry = registerUndo(of: reversed)
        Task {
            let (done, failures) = await finish(reversed)
            report(failures, of: reversed.count)
            reportLeftBehind(in: done)
            if done.isEmpty {
                undoHistory.remove(entry)
            } else {
                // うまくいかなかったものは、記録から外す
                entry.undo = undoing(done)
            }
        }
    }
}
