import AppKit
import BudgetBridgeCore
import SwiftUI

/// 左で選んだもの。予算ならカンバンを、すべてならサマリーを出す
enum BudgetSelection: Hashable {
    case all
    case budget(FolderPath)

    var budget: FolderPath? {
        if case .budget(let path) = self { path } else { nil }
    }
}

struct ContentView: View {
    @Environment(LedgerStore.self) private var store
    @Binding var isChoosingRoot: Bool
    @Binding var isChoosingDocuments: Bool
    /// 作ろうとしている案件。あればシートを出す
    @Binding var newCase: CaseEntry?
    /// 作ろうとしている予算。あればシートを出す
    @Binding var newBudget: NewBudget?
    /// 変えようとしている予算かまとまり。あればシートを出す
    @Binding var folderEdit: FolderEdit?
    /// 見せている診断情報。あればシートを出す
    @Binding var problemReport: ProblemReport?
    /// メニューから検索を頼まれた回数。増えたら検索欄へ移る
    let searchRequests: Int
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isResultsFocused: Bool
    @State private var columns = NavigationSplitViewVisibility.automatic
    /// 詳細の欄が開いているか。開いているべきかは `LedgerStore.shownEdit` が決める
    @State private var isDetailOpen = false
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            if store.root == nil {
                VStack(spacing: 0) {
                    UpdateBar()
                    ContentUnavailableView {
                        Label("管理するフォルダを選んでください", systemImage: "folder")
                    } description: {
                        Text(
                            "予算と段階のフォルダが入っている、いちばん上のフォルダを選びます。まだ無ければ、空のフォルダを選んで予算を作れます。中のものが変わるのは、予算や案件を作るか動かすか、書類を足すか、予算や案件の内容、対象外にするもの、残額から引く段階を変えたとき、予算を削除したときだけです。"
                        )
                    } actions: {
                        Button("フォルダを選ぶ…") { isChoosingRoot = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxHeight: .infinity)
                }
            } else {
                main
            }
        }
        .fileImporter(isPresented: $isChoosingRoot, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result,
                store.mayDiscardInput({ DiscardAlert.run(folderName: $0, discard: "入力を捨てて選び直す") })
            else { return }
            Task { await store.choose(url) }
        }
        // フォルダを選べないときも報告できるよう、ほかのシートより外側に付ける
        .sheet(item: $problemReport) { ProblemReportView(report: $0) }
        // 閉じた後に終了を止めても画面は戻らないので、閉じる前に確かめる
        .dismissalConfirmationDialog(
            DiscardAlert.title, shouldPresent: store.edit?.hasUnsavedInput == true
        ) {
            // 続く終了で、もう一度聞かない
            Button("入力を捨てて閉じる", role: .destructive) { store.discardInput() }
            Button("編集を続ける", role: .cancel) {}
        } message: {
            Text(DiscardAlert.message(folderName: store.edit?.card.folderName ?? ""))
        }
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            Task { await store.refresh() }
        }
        .task(id: store.root) { await store.followFolder { NSApp.isActive } }
        .task {
            // 手元に取得していないフォルダの中の変更は知らされないので、前面にいる間は一定間隔でも読む
            await refreshInBackground()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if NSApp.isActive { await refreshInBackground() }
            }
        }
    }

    /// 取得が止まっても、次の読み直しまで止めない
    private func refreshInBackground() async {
        Task { await store.refresh() }
    }

    private var main: some View {
        @Bindable var store = store
        return NavigationSplitView(columnVisibility: $columns) {
            SidebarView(
                selection: $store.sidebarSelection, createBudget: createBudget,
                importDocuments: { importDocuments($0, budget: $1) },
                editFolder: { folderEdit = $0 }
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            VStack(spacing: 0) {
                UpdateBar()
                if let ledger = store.ledger {
                    if !store.isSearching, let budget = store.selectedBudget {
                        BudgetHeader(
                            balance: ledger.balance(of: budget), schedule: ledger.schedule(of: budget),
                            today: .today, yearText: budget.fiscalYear?.remainingText(on: .today))
                    }
                    NoticeBar(ledger: ledger, scope: scope)
                    if !store.isSearching, let budget = store.selectedBudget {
                        LabelFilterBar(filter: $store.labelFilter, budgets: [budget])
                    }
                    if store.isSearching {
                        SearchResultsView(
                            results: store.searchResults, ledger: ledger,
                            selectedCase: $store.selectedCase, showOnBoard: store.show
                        )
                        .focused($isResultsFocused)
                    } else if let budget = store.selectedBudget {
                        BoardView(
                            board: Board(budget: budget, filter: store.labelFilter),
                            selectedCase: $store.selectedCase,
                            create: {
                                newCase = CaseEntry(new: NewCase(in: ledger, budget: budget.path, column: $0))
                            },
                            importDocuments: { importDocuments($0, budget: budget.path, column: $1) })
                    } else if ledger.budgets.isEmpty {
                        EmptyBoardView(hasUnread: !ledger.unread.isEmpty, createBudget: createBudget)
                    } else {
                        SummaryView(
                            ledger: ledger, today: .today,
                            openBudget: { store.budgetSelection = .budget($0.path) }, openCase: store.show)
                    }
                    // 上に出すとカードがずれ、続けて選ぼうとしたものと違うカードを押してしまう
                    if !store.selection.isEmpty { SelectionBar() }
                } else if case .newer = store.format, let message = store.format.message {
                    ContentUnavailableView(
                        "アプリの更新が必要です", systemImage: "arrow.down.app", description: Text(message))
                } else if let failure = store.failure {
                    ContentUnavailableView {
                        Label("フォルダを読めません", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("フォルダを選び直す…") { isChoosingRoot = true }
                    }
                } else {
                    ProgressView("読み込み中").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                if !store.isSearching, let budget = store.selectedBudget {
                    LabelFilterMenu(filter: $store.labelFilter, budget: budget)
                }
                Button("新しい案件", systemImage: "plus") {
                    if let ledger = store.ledger {
                        newCase = CaseEntry(new: NewCase(in: ledger, budget: selection?.budget))
                    }
                }
                .disabled(!store.canCreateCase)
                .help("新しい案件を作る (⌘N)")
            }
        }
        // ツールバーに置くと、詳細を開いたときにそのボタンの場所を取り、ボタンを隠してしまう
        .searchable(text: $store.searchText, placement: .sidebar, prompt: "すべての予算から探す")
        .searchFocused($isSearchFocused)
        // 何もしないと、左の一覧の先頭が選ばれて検索が終わる
        .onKeyPress(.downArrow) {
            guard isSearchFocused, store.isSearching, !isComposing else { return .ignored }
            moveToResults()
            return .handled
        }
        .onSubmit(of: .search, moveToResults)
        .onChange(of: searchRequests) {
            // 左の一覧を隠していると、検索欄も見えない
            columns = .all
            Task { isSearchFocused = true }
        }
        .inspector(isPresented: $isDetailOpen) {
            if let shownEdit = store.shownEdit {
                CaseDetailView(edit: shownEdit) { store.selectedCase = nil }
                    .id(shownEdit.id)
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
            }
        }
        .onChange(of: store.shownEdit != nil, initial: true) { isDetailOpen = store.shownEdit != nil }
        // 端のドラッグで開け閉めされた分は、値を一度受け取ってから戻す。
        // 受け取らずに断ると、値が変わらないので SwiftUI が欄を戻さず、空の欄が開いたままになる
        .onChange(of: isDetailOpen) { isDetailOpen = store.settleDetail(isOpen: isDetailOpen) }
        .fileImporter(
            isPresented: $isChoosingDocuments, allowedContentTypes: [.data], allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { importDocuments(urls, budget: selection?.budget) }
        }
        .sheet(item: $newCase) { entry in
            NewCaseView(new: entry.new, documents: entry.documents) { budget in
                // 見ている予算の外に作ったら、作ったものが見えるようにする
                if selection?.budget != budget { store.budgetSelection = .budget(budget) }
            }
        }
        .sheet(item: $newBudget) { new in
            NewBudgetView(new: new) { store.budgetSelection = .budget($0) }
        }
        .sheet(item: $folderEdit) { edit in
            switch edit {
            case .budget(let edit): EditBudgetView(edit: edit)
            case .period(let period): RenamePeriodView(period: period)
            }
        }
        .confirmationDialog(
            DiscardAlert.title, isPresented: isHoldingSelection, presenting: store.heldSelection
        ) { _ in
            Button("入力を捨てる", role: .destructive) { store.discardAndSelect() }
            Button("編集を続ける", role: .cancel) { store.keepEditing() }
        } message: { _ in
            Text(DiscardAlert.message(folderName: store.edit?.card.folderName ?? ""))
        }
    }

    /// 書類を見ながら新しい案件を作る画面を開く。ほかの入力の途中なら、何もしない
    private func importDocuments(_ urls: [URL], budget: FolderPath?, column: Board.Column.ID? = nil) {
        guard let ledger = store.ledger, newCase == nil, newBudget == nil, folderEdit == nil,
            problemReport == nil, store.heldSelection == nil, !urls.isEmpty
        else { return }
        // Finder から落とした後、そのまま打てるようにする
        NSApp.activate()
        newCase = CaseEntry(
            new: NewCase(in: ledger, budget: budget, column: column), documents: DocumentImport(urls))
    }

    /// 日本語入力の変換中か。↓ は候補を選ぶのに使う
    private var isComposing: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    /// 検索欄から、結果の一覧へ移る
    private func moveToResults() {
        guard store.selectFirstResult() else { return }
        isResultsFocused = true
    }

    private func createBudget() {
        guard let ledger = store.ledger else { return }
        newBudget = NewBudget(in: ledger, like: selection?.budget, today: .today)
    }

    private var selection: BudgetSelection? { store.budgetSelection }

    /// 知らせを出す範囲。検索は、すべての予算から探す
    private var scope: FolderPath {
        store.isSearching ? FolderPath() : store.selectedBudget?.path ?? FolderPath()
    }

    private var isHoldingSelection: Binding<Bool> {
        Binding(get: { store.heldSelection != nil }, set: { if !$0 { store.keepEditing() } })
    }

    private var title: String {
        store.isSearching ? "検索" : store.selectedBudget?.name ?? "すべての予算"
    }

    /// 年度の違う同じ名前の予算を見分けられるように、まとまりを添える
    private var subtitle: String {
        let period = store.isSearching ? nil : store.selectedBudget?.path.parent.name
        return [period, status].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var status: String {
        if store.isFetching { return "取得しています…" }
        guard let lastRead = store.lastRead else { return "" }
        return "\(lastRead.formatted(date: .omitted, time: .shortened)) に読み込み"
    }
}
