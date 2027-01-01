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

/// 詳細の欄の中身。`ContentView` が入力を直接読むと、1 文字打つたびに画面全体を作り直すので、分けておく
private struct ShownDetail: View {
    @Environment(LedgerStore.self) private var store

    var body: some View {
        if let edit = store.shownEdit {
            CaseDetailView(edit: edit) { store.selectedCase = nil }.id(edit.id)
        }
    }
}

struct ContentView: View {
    @Environment(OpenedRoot.self) private var opened
    @Environment(LedgerStore.self) private var store
    @Environment(SheetPresenter.self) private var sheets
    @Environment(AmountPrivacy.self) private var privacy
    /// メニューから検索を頼まれた回数。増えたら検索欄へ移る
    let searchRequests: Int
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isResultsFocused: Bool
    @State private var columns = NavigationSplitViewVisibility.automatic
    /// 詳細の欄が開いているか。開いているべきかは `LedgerStore.shownEdit` が決める
    @State private var isDetailOpen = false
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var sheets = sheets
        return Group {
            if store.root == nil {
                VStack(spacing: 0) {
                    UpdateBar()
                    ContentUnavailableView {
                        Label("管理するフォルダを選んでください", systemImage: "folder")
                    } description: {
                        Text(
                            "予算と段階のフォルダが入っている、いちばん上のフォルダを選びます。まだ無ければ、空のフォルダを選んで予算を作れます。中のものが変わるのは、予算や取引を作るか動かすか、取引をまとめるか、書類を足すか、予算や取引の内容、対象外にするものを変えたとき、予算や取引を削除したときだけです。"
                        )
                    } actions: {
                        Button("フォルダを選ぶ…") { sheets.open(.root) }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxHeight: .infinity)
                }
            } else {
                main.modifier(CaseDeletionAlert())
            }
        }
        .fileImporter(isPresented: sheets.isChoosing(.root), allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result,
                store.mayDiscardInput({
                    DiscardAlert.run(
                        folderName: privacy.amounts.hiding(in: $0), discard: "入力を捨てて選び直す")
                })
            else { return }
            Task { await opened.choose(url) }
        }
        // フォルダを選んでいないときも報告できるよう、いちばん外側に付ける
        .sheet(item: $sheets.sheet, content: sheet)
        // 閉じた後に終了を止めても画面は戻らないので、閉じる前に確かめる
        .dismissalConfirmationDialog(
            DiscardAlert.title, shouldPresent: store.openedCase?.hasUnsavedInput == true
        ) {
            // 続く終了で、もう一度聞かない
            Button("入力を捨てて閉じる", role: .destructive) { store.discardInput() }
            Button("編集を続ける", role: .cancel) {}
        } message: {
            Text(DiscardAlert.message(folderName: openedName))
        }
        // シートの中でも使うので、シートより外側に付ける
        .environment(\.amounts, privacy.amounts)
        .environment(\.budgetColors, store.ledger?.budgetColors ?? [:])
        .environment(\.kindColors, store.ledger?.kindColors ?? KindColors())
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            Task { await store.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) {
            _ in
            privacy.leaveApp()
        }
        .task { await refreshInBackground() }
        // 続けて使う `store` が前のフォルダのもののままにならないよう、差し替わったら始め直す
        .task(id: ObjectIdentifier(store)) { await store.followFolder { NSApp.isActive } }
        .task(id: ObjectIdentifier(store)) {
            // 手元に取得していないフォルダの中の変更は知らされないので、前面にいる間は一定間隔でも読む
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
            SidebarView(selection: $store.sidebarSelection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            VStack(spacing: 0) {
                UpdateBar()
                if let ledger = store.ledger {
                    if !store.isSearching, let budget = store.selectedBudget {
                        BudgetHeader(
                            balance: ledger.balance(of: budget), kinds: ledger.kindSpending(of: budget),
                            schedule: ledger.schedule(of: budget),
                            today: .today, yearText: budget.fiscalYear?.remainingText(on: .today)
                        )
                        .budgetTint(budget.path)
                    }
                    NoticeBar(ledger: ledger, scope: scope)
                    if !store.isSearching, let budget = store.selectedBudget {
                        LabelFilterBar(filter: $store.labelFilter, budget: budget)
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
                            create: { sheets.createCase(in: budget.path, column: $0) },
                            importDocuments: { sheets.importDocuments($0, to: budget.path, column: $1) },
                            dropOnCard: sheets.drop
                        )
                        .modifier(OverlapAlert())
                    } else if ledger.budgets.isEmpty {
                        EmptyBoardView(
                            hasUnread: !ledger.unread.isEmpty, stages: ledger.startingStages,
                            createBudget: sheets.createBudget)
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
                        Text(privacy.amounts.hiding(in: failure))
                    } actions: {
                        Button("フォルダを選び直す…") { sheets.open(.root) }
                    }
                } else {
                    ProgressView("読み込み中").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                AmountToggle()
                if !store.isSearching, let budget = store.selectedBudget {
                    LabelFilterMenu(filter: $store.labelFilter, budget: budget)
                }
                Button("新しい取引", systemImage: "plus") { sheets.createCase() }
                    .disabled(!sheets.canCreateCase)
                    .help("新しい取引を作る (⌘N)")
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
            ShownDetail().inspectorColumnWidth(min: 280, ideal: 340, max: 520)
        }
        .onChange(of: store.isShowingEdit, initial: true) { isDetailOpen = store.isShowingEdit }
        // 端のドラッグで開け閉めされた分は、値を一度受け取ってから戻す。
        // 受け取らずに断ると、値が変わらないので SwiftUI が欄を戻さず、空の欄が開いたままになる
        .onChange(of: isDetailOpen) { isDetailOpen = store.settleDetail(isOpen: isDetailOpen) }
        .fileImporter(
            isPresented: sheets.isChoosing(.documents), allowedContentTypes: [.data],
            allowsMultipleSelection: true
        ) { result in
            // 閉じたことが届く前に、選んだものが届くことがある
            sheets.close(.documents)
            if case .success(let urls) = result { sheets.importDocuments(urls) }
        }
        .confirmationDialog(
            DiscardAlert.title, isPresented: isHoldingSelection, presenting: store.heldSelection
        ) { _ in
            Button("入力を捨てる", role: .destructive) { store.discardAndSelect() }
            Button("編集を続ける", role: .cancel) { store.keepEditing() }
        } message: { _ in
            Text(DiscardAlert.message(folderName: openedName))
        }
    }

    @ViewBuilder private func sheet(_ sheet: OpenSheet) -> some View {
        switch sheet {
        case .newCase(let entry):
            NewCaseView(new: entry.new, documents: entry.documents) { budget in
                // 見ている予算の外に作ったら、作ったものが見えるようにする
                if selection?.budget != budget { store.budgetSelection = .budget(budget) }
            }
        case .newBudget(let new): NewBudgetView(new: new) { store.budgetSelection = .budget($0) }
        case .mergeCase(let merge): MergeCaseView(merge: merge)
        case .folderEdit(.budget(let edit)): EditBudgetView(edit: edit)
        case .folderEdit(.period(let period)): RenamePeriodView(period: period)
        case .budgetColor(let edit): BudgetColorView(edit: edit)
        case .problemReport(let report): ProblemReportView(report: report)
        }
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

    private var selection: BudgetSelection? { store.budgetSelection }

    /// 知らせを出す範囲。検索は、すべての予算から探す
    private var scope: FolderPath {
        store.isSearching ? FolderPath() : store.selectedBudget?.path ?? FolderPath()
    }

    /// 入力を捨てるかを確かめるときに出す、開いている取引の名前
    private var openedName: String {
        privacy.amounts.hiding(in: store.openedCase?.card.folderName ?? "")
    }

    private var isHoldingSelection: Binding<Bool> {
        Binding(get: { store.heldSelection != nil }, set: { if !$0 { store.keepEditing() } })
    }

    private var title: String {
        store.isSearching
            ? "検索" : store.selectedBudget.map { privacy.amounts.hiding(in: $0.name) } ?? "すべての予算"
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
