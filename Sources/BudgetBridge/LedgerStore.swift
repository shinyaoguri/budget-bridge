import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Observation

/// 読み取った結果と、読み直しの管理。
@MainActor @Observable
final class LedgerStore {
    typealias Scan = @Sendable (_ root: URL, _ fetching: Bool) throws -> FolderScan
    typealias MoveFolder = @Sendable (_ source: URL, _ destination: URL) throws -> Void

    private(set) var root: URL?
    /// 一度も読めていなければ `nil`。読み直せなくなっても、前の結果を残す
    private(set) var ledger: Ledger?
    private(set) var urls: [FolderPath: URL] = [:]
    private(set) var isFetching = false
    /// ルートを読めないときの理由
    private(set) var failure: String?
    private(set) var lastRead: Date?
    /// 直前の操作ができなかった理由。次の操作ができるか、人が閉じるまで残す
    var problem: String?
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
    @ObservationIgnored private var undoTargets: [UndoTarget] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scan: Scan
    @ObservationIgnored private let moveFolder: MoveFolder

    private static let rootKey = "rootPath"

    init(
        defaults: UserDefaults = .standard,
        scan: @escaping Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping MoveFolder = { try FolderWriter.move($0, to: $1) }
    ) {
        self.defaults = defaults
        self.scan = scan
        self.moveFolder = moveFolder
        root = defaults.string(forKey: Self.rootKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    func choose(_ url: URL) async {
        defaults.set(url.path, forKey: Self.rootKey)
        generation += 1
        root = url
        ledger = nil
        urls = [:]
        failure = nil
        lastRead = nil
        problem = nil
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
            let ledger = Ledger.read(root: found.root)
            // 前に見えていた場所が一瞬「未取得」に戻らないよう、取得を待てるときは待つ
            let known = Set(self.ledger?.unread ?? [])
            if self.ledger == nil || isFetching || !unshownChanges.isEmpty
                || known.isSuperset(of: ledger.unread)
            {
                show(ledger, of: found)
            }
            if ledger.unread.isEmpty { return }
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
                show(Ledger.read(root: found.root), of: found)
            } else {
                // 待っている間に新しい状態を読んでいるので、古い結果で上書きしない
                await refresh()
            }
        case .failure(let error):
            failure = error.localizedDescription
        }
    }

    private func show(_ ledger: Ledger, of scan: FolderScan) {
        failure = nil
        lastRead = .now
        followEdit(in: ledger, identifiers: scan.identifiers)
        unshownChanges = []
        identifiers = scan.identifiers
        if self.ledger != ledger { self.ledger = ledger }
        if urls != scan.urls { urls = scan.urls }
        // 別の案件に入力の途中なら、そのまま続けてもらう
        if let createdCase, edit?.isDirty != true { open(createdCase) }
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

    /// 取得で長く止まることがあるので、Swift の並行処理が使うスレッドを塞がない
    private func run(_ root: URL, fetching: Bool) async -> Result<FolderScan, any Error> {
        let scan = scan
        return await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(returning: Result { try scan(root, fetching) })
            }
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
            if edit?.isDirty == true { heldSelection = HeldSelection(item: newValue) } else { open(newValue) }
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

        var reversed: Operation {
            switch self {
            case .move, .rename: self
            case .create: .removeEmpty
            case .removeEmpty: .create
            }
        }

        /// 「取り消す」と「やり直す」のメニューに出す名前
        var undoName: String {
            switch self {
            case .move: "案件の移動"
            case .rename: "案件の名前の変更"
            case .create, .removeEmpty: "案件の作成"
            }
        }
    }

    let operation: Operation
    let source: URL
    let destination: URL
    let from: FolderPath
    let to: FolderPath

    var reversed: FolderChange {
        FolderChange(
            operation: operation.reversed, source: destination, destination: source, from: to, to: from)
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
        return await run(
            FolderChange(operation: .create, source: folder, destination: folder, from: path, to: path))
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
        let result: Result<Void, any Error> = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(
                    returning: Result {
                        switch change.operation {
                        case .move, .rename: try moveFolder(change.source, change.destination)
                        case .create: try FolderWriter.create(change.destination)
                        case .removeEmpty: try FolderWriter.removeEmpty(change.source)
                        }
                    })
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
