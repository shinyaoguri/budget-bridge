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

    private(set) var root: URL?
    /// 一度も読めていなければ `nil`。読み直せなくなっても、前の結果を残す
    private(set) var ledger: Ledger?
    private(set) var urls: [FolderPath: URL] = [:]
    /// 管理の対象にしないフォルダ。一度も読めていなければ `nil`
    private(set) var exclusions: [FolderPath]?
    private(set) var isFetching = false
    /// ルートを読めないときの理由
    private(set) var failure: String?
    private(set) var lastRead: Date?
    /// 直前の操作ができなかった理由。次の操作ができるか、人が閉じるまで残す
    var problem: String?
    /// 新しい案件に入れるメモ
    private(set) var template = MemoTemplate.loading
    /// 詳細を開いている案件と、保存していない入力。移動や改名をしても追い続ける
    private(set) var edit: CaseEdit?
    /// 保存していない入力があるので、まだ応じていない選択
    private(set) var heldSelection: HeldSelection?
    /// 作成・移動・改名を取り消すための記録先。ウィンドウが持つものを使う
    @ObservationIgnored weak var undoManager: UndoManager?

    @ObservationIgnored private var identifiers: [FolderPath: UInt64] = [:]
    @ObservationIgnored private var isReadingLocal = false
    /// ルートを選び直したら増やし、前のルートの読み取り結果を捨てる
    @ObservationIgnored private var generation = 0
    /// 取得を待っている間に、手元の分を読み直した回数
    @ObservationIgnored private var localReads = 0
    /// 変更を始めた回数。変更より前に始めた読み取りの結果を捨てるために使う
    @ObservationIgnored private var changes = 0
    /// まだ終わっていない変更の数
    @ObservationIgnored private var pendingChanges = 0
    @ObservationIgnored private var lastChange: Task<Bool, Never>?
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

    private static let rootKey = "rootPath"

    init(
        defaults: UserDefaults = .standard,
        scan: @escaping Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping MoveFolder = { try FolderWriter.move($0, to: $1) },
        readMemo: @escaping ReadMemo = { try FolderScanner.memo(in: $0) }
    ) {
        self.defaults = defaults
        self.scan = scan
        self.moveFolder = moveFolder
        readMemoFile = readMemo
        root = defaults.string(forKey: Self.rootKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    func choose(_ url: URL) async {
        defaults.set(url.path, forKey: Self.rootKey)
        generation += 1
        root = url
        ledger = nil
        urls = [:]
        exclusions = nil
        failure = nil
        lastRead = nil
        problem = nil
        template = .loading
        edit = nil
        heldSelection = nil
        identifiers = [:]
        unshownChanges = []
        createdCase = nil
        for target in undoTargets { undoManager?.removeAllActions(withTarget: target) }
        undoTargets = []
        isReadingLocal = false
        isFetching = false
        await refresh()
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
        // 読んでいる間に変更した。古い結果を見せると、動かしたカードが元の列へ戻って見える
        guard changesBefore == changes else { return await refresh() }
        localReads += 1

        if case .success(let found) = local {
            let ledger = read(found)
            // 前に見えていた場所が一瞬「未取得」に戻らないよう、取得を待てるときは待つ
            let known = Set(self.ledger?.unread ?? [])
            if self.ledger == nil || isFetching || !unshownChanges.isEmpty
                || known.isSuperset(of: ledger.unread)
            {
                show(ledger, of: found)
            }
            if ledger.unread.isEmpty, found.exclusions != nil { return }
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
                show(read(found), of: found)
            } else {
                // 待っている間に新しい状態を読んでいるので、古い結果で上書きしない
                await refresh()
            }
        case .failure(let error):
            failure = error.localizedDescription
        }
    }

    private func read(_ scan: FolderScan) -> Ledger {
        // 読めなければ前の一覧を使う。それも無ければ、対象外のはずのものが混ざっているかもしれないと知らせる
        let excluded = scan.exclusions ?? exclusions
        var ledger = Ledger.read(root: scan.root, excluded: Set(excluded ?? []))
        if excluded == nil { ledger.unread.append(FolderPath([ExclusionList.fileName])) }
        return ledger
    }

    private func show(_ ledger: Ledger, of scan: FolderScan) {
        failure = nil
        lastRead = .now
        followEdit(in: ledger, identifiers: scan.identifiers)
        unshownChanges = []
        identifiers = scan.identifiers
        if self.ledger != ledger { self.ledger = ledger }
        if urls != scan.urls { urls = scan.urls }
        if let found = scan.exclusions, exclusions != found { exclusions = found }
        // 別の案件に入力の途中なら、そのまま続けてもらう
        if let createdCase, edit?.hasUnsavedInput != true { open(createdCase) }
        createdCase = nil
    }

    private func followEdit(in ledger: Ledger, identifiers: [FolderPath: UInt64]) {
        guard let edit else { return }
        var path = edit.card.id
        for change in unshownChanges where path == change.from { path = change.to }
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
private func onOwnThread<Value: Sendable>(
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
    /// 読めないので、メモなしで作る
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
        updateEdit(edit.id) { $0.memo.edit?.isSaving = true }
        memoChanges += 1
        // 移動や改名の途中で保存しないよう、同じ順番待ちに並ぶ
        let previous = lastChange
        let task = Task {
            _ = await previous?.value
            return await onOwnThread { try FolderWriter.saveMemo(text, in: folder, replacing: memo.base) }
        }
        lastChange = Task { (try? await task.value.get()) != nil }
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
        case .failure(MemoWriteError.failed(let reason)):
            problem = reason.memoMessage
        case .failure(let error):
            problem = error.localizedDescription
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
        updateEdit(edit.id) { $0.isSaving = true }
        let isDone = await run(
            FolderChange(
                operation: .rename, source: source, destination: FolderWriter.renamed(source, to: name),
                from: path, to: FolderPath(path.parent.components + [name])))
        // うまくいったときは、読み直した結果が届くまで待つ
        if !isDone { updateEdit(edit.id) { $0.isSaving = false } }
    }
}

/// フォルダを 1 つ変えた記録。取り消すときは逆向きに使う
struct FolderChange: Sendable {
    enum Operation {
        case move, rename
        /// 空のフォルダを作る。元と先は同じ場所にする
        case create
        /// 作ったフォルダを、空のときだけ取り除く。元と先は同じ場所にする
        case removeEmpty
        /// 管理の対象にしないフォルダの一覧に足す・一覧から外す。元と先はルートにする
        case exclude, include

        var reversed: Operation {
            switch self {
            case .move, .rename: self
            case .create: .removeEmpty
            case .removeEmpty: .create
            case .exclude: .include
            case .include: .exclude
            }
        }

        /// 「取り消す」と「やり直す」のメニューに出す名前
        var undoName: String {
            switch self {
            case .move: "案件の移動"
            case .rename: "案件の名前の変更"
            case .create, .removeEmpty: "案件の作成"
            case .exclude, .include: "対象外の変更"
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

    var reversed: FolderChange {
        FolderChange(
            operation: operation.reversed, source: destination, destination: source, from: to, to: from,
            memo: memo)
    }
}

/// 取り消しの記録 1 つ分の目印。うまくいかなかったものだけを、後から外せるようにする
private final class UndoTarget {}

extension LedgerStore {
    /// 案件のフォルダを作り、詳細を開く
    ///
    /// - Returns: 作れたか。作れなければ `problem` に理由が残る
    func create(_ new: NewCase) async -> Bool {
        guard let ledger else { return false }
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
        let memo: Data? = if case .ready(let data) = template { data } else { nil }
        return await run(
            FolderChange(
                operation: .create, source: folder, destination: folder, from: path, to: path, memo: memo))
    }

    /// 案件を、ある予算の、ある列の段階へ移す
    ///
    /// - Parameter budget: `nil` なら、今と同じ予算
    func move(_ item: FolderPath, to column: Board.Column.ID, inBudget budget: FolderPath? = nil) async {
        guard let ledger else { return }
        do {
            guard let move = try ledger.move(item, to: column, inBudget: budget) else { return }
            await apply(move)
        } catch {
            problem = error.message
        }
    }

    func apply(_ move: Move) async {
        guard let source = urls[move.item], let stage = urls[move.stage] else {
            problem = MoveProblem.notFound.message
            return
        }
        // 画面の名前ではなく、ディスク上の名前をそのまま使う
        await run(
            FolderChange(
                operation: .move, source: source,
                destination: stage.appending(
                    component: source.lastPathComponent, directoryHint: .isDirectory),
                from: move.item, to: move.result))
    }

    /// 管理の対象から外す・対象に戻す。フォルダには触れず、ルートの一覧だけを書き換える
    func setExcluded(_ isExcluded: Bool, _ item: FolderPath) async {
        guard let root else { return }
        await run(
            FolderChange(
                operation: isExcluded ? .exclude : .include, source: root, destination: root, from: item,
                to: item))
    }

    /// 変更を行い、できたら取り消せるようにする
    @discardableResult
    private func run(_ change: FolderChange) async -> Bool {
        let current = generation
        let isDone = await enqueue(change).value
        if isDone, current == generation { registerUndo(of: change) }
        return isDone
    }

    /// 変更は 1 つずつ、頼まれた順に行う
    private func enqueue(_ change: FolderChange) -> Task<Bool, Never> {
        changes += 1
        pendingChanges += 1
        let previous = lastChange
        let task = Task {
            _ = await previous?.value
            return await perform(change)
        }
        lastChange = task
        return task
    }

    private func perform(_ change: FolderChange) async -> Bool {
        let current = generation
        let moveFolder = moveFolder
        let result = await onOwnThread {
            switch change.operation {
            case .move, .rename: try moveFolder(change.source, change.destination)
            case .create: try FolderWriter.create(change.destination, memo: change.memo)
            case .removeEmpty: try FolderWriter.removeEmpty(change.source, memo: change.memo)
            case .exclude: try FolderWriter.setExcluded(true, change.from, in: change.source)
            case .include: try FolderWriter.setExcluded(false, change.from, in: change.source)
            }
        }
        pendingChanges -= 1
        // 取得を待って長く止まることがあるので、読み直しの終わりは待たない
        defer { Task { await refresh() } }
        switch result {
        case .success:
            if current == generation {
                problem = nil
                unshownChanges.append(change)
                if change.operation == .create { createdCase = change.to }
            }
            return true
        case .failure(let error):
            problem =
                (error as? FolderWriteError)?.message(for: change.operation) ?? error.localizedDescription
            return false
        }
    }

    @discardableResult
    private func registerUndo(of change: FolderChange) -> UndoTarget {
        let target = UndoTarget()
        undoTargets.append(target)
        undoManager?.registerUndo(withTarget: target) { [weak self] _ in
            MainActor.assumeIsolated { self?.undo(change) }
        }
        undoManager?.setActionName(change.operation.undoName)
        return target
    }

    /// 取り消しとやり直しの両方で呼ばれる
    private func undo(_ change: FolderChange) {
        // 逆向きの記録は、呼ばれているうちに登録しないと「やり直す」にならない
        let target = registerUndo(of: change.reversed)
        let task = enqueue(change.reversed)
        Task {
            if await !task.value { undoManager?.removeAllActions(withTarget: target) }
        }
    }
}
