import AppKit
import BudgetBridgeCore
import SwiftUI

/// 左で選んだ、カンバンに出す範囲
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
                            "予算と段階のフォルダが入っている、いちばん上のフォルダを選びます。まだ無ければ、空のフォルダを選んで予算を作れます。中のものが変わるのは、予算や案件を作るか動かすか、書類を足すか、予算や案件の内容、対象外の一覧、残額から引く段階を保存したときだけです。"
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
        .task {
            // 別の Mac での変更は通知されるとは限らないので、前面にいる間は一定間隔でも読む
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
        return NavigationSplitView {
            SidebarView(
                selection: $store.budgetSelection, createBudget: createBudget,
                importDocuments: { importDocuments($0, budget: $1) },
                editFolder: { folderEdit = $0 }
            )
            .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            VStack(spacing: 0) {
                UpdateBar()
                if let ledger = store.ledger {
                    NoticeBar(ledger: ledger, scope: scope)
                    LabelFilterBar(filter: $store.labelFilter, budgets: budgets(in: ledger))
                    Divider()
                    BoardView(
                        board: Board(budgets: budgets(in: ledger), filter: store.labelFilter),
                        hasUnread: !ledger.unread.isEmpty,
                        selectedCase: $store.selectedCase,
                        create: {
                            newCase = CaseEntry(
                                new: NewCase(in: ledger, budget: selection?.budget, column: $0))
                        },
                        createBudget: createBudget,
                        importDocuments: {
                            importDocuments($0, budget: selection?.budget, column: $1)
                        })
                    // 上に出すとカードがずれ、続けて選ぼうとしたものと違うカードを押してしまう
                    if !store.selection.isEmpty { SelectionBar() }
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
            .navigationSubtitle(status)
        }
        .inspector(isPresented: .constant(shownEdit != nil)) {
            if let shownEdit {
                CaseDetailView(edit: shownEdit) { store.selectedCase = nil }
                    .id(shownEdit.id)
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
            }
        }
        .fileImporter(
            isPresented: $isChoosingDocuments, allowedContentTypes: [.data], allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { importDocuments(urls, budget: selection?.budget) }
        }
        .sheet(item: $newCase) { entry in
            NewCaseView(new: entry.new, documents: entry.documents) { budget in
                // 見ている予算の外に作ったら、作ったものが見えるようにする
                if selection != .all, selection?.budget != budget { store.budgetSelection = .budget(budget) }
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
            store.heldSelection == nil, !urls.isEmpty
        else { return }
        // Finder から落とした後、そのまま打てるようにする
        NSApp.activate()
        newCase = CaseEntry(
            new: NewCase(in: ledger, budget: budget, column: column), documents: DocumentImport(urls))
    }

    private func createBudget() {
        guard let ledger = store.ledger else { return }
        newBudget = NewBudget(in: ledger, like: selection?.budget, today: .today)
    }

    private var selection: BudgetSelection? { store.budgetSelection }

    /// 選んだ予算。フォルダが改名されて見つからなければ、すべてを出す
    private var selectedBudget: Budget? {
        guard let path = selection?.budget else { return nil }
        return store.ledger?.budgets.first { $0.path == path }
    }

    private var scope: FolderPath { selectedBudget?.path ?? FolderPath() }

    private func budgets(in ledger: Ledger) -> [Budget] { selectedBudget.map { [$0] } ?? ledger.budgets }

    /// 詳細に出す案件。保存していない入力があれば、選んだ予算の外へ動いても、見つからなくなっても出し続ける
    private var shownEdit: CaseEdit? {
        guard let edit = store.edit else { return nil }
        let isInScope = selectedBudget.map { $0.path == edit.card.budgetPath } ?? true
        return edit.hasUnsavedInput || (isInScope && !edit.isMissing) ? edit : nil
    }

    private var isHoldingSelection: Binding<Bool> {
        Binding(get: { store.heldSelection != nil }, set: { if !$0 { store.keepEditing() } })
    }

    private var title: String { selectedBudget?.name ?? "すべての予算" }

    private var status: String {
        if store.isFetching { return "取得しています…" }
        guard let lastRead = store.lastRead else { return "" }
        return "\(lastRead.formatted(date: .omitted, time: .shortened)) に読み込み"
    }
}
